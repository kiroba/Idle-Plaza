/// The first [SpadesTransport]: phones on the same Wi-Fi, over a plain
/// dart:io WebSocket. Ported from Plaza-Brawler's lib/net/pvp_session.dart
/// (same idea: LAN WebSocket plus a signed Ed25519 hello/challenge/ready),
/// trimmed to the transport job only. Seats, codes and the game live in the
/// table protocol above it.
///
/// Handshake (one JSON object per frame, field `hs`):
///   guest -> host  {hs:hello, v, pub, nonce}
///   host  -> guest {hs:challenge, pub, nonce, sig}  sig = host signs
///                  "spades-lan-challenge|v|hostNonce|guestNonce|guestPub"
///   guest -> host  {hs:ready, sig}                   sig = guest signs
///                  "spades-lan-ready|v|hostNonce|guestNonce|hostPub"
///   host  -> guest {hs:ok}
/// Both sides sign fresh nonces from the other side, so each proves it
/// holds its key right now. With a pinned key (from a signed listing or a
/// QR) the guest also checks the host key is the one it expected.
///
/// SECURITY: v1 frames are plaintext. Anyone on the same network who
/// captures packets can read them (including a player's own hand on its way
/// to them). v1 LAN play is not private and not encrypted. Flag for
/// security review before any public or party use.
library spades_net_lan_transport;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'identity.dart';
import 'transport.dart';

/// Transport handshake version (separate from the table protocol version).
const int spadesLanVersion = 1;

/// First port the host tries. Plaza-Brawler PvP uses 5077, so both apps can
/// host at once. Clear of the daemon ports (5000, 5005, 9100).
const int spadesLanDefaultPort = 5078;

/// How many TCP ports the host tries in all: 5078 plus 9 fallbacks
/// (5078-5087). The LAN table listing uses UDP 5079, which does not clash
/// with a TCP listener on the same number.
const int spadesLanPortFallbacks = 10;

const Duration spadesConnectTimeout = Duration(seconds: 10);
const Duration spadesHandshakeTimeout = Duration(seconds: 20);

/// WebSocket ping interval: a peer that stops answering pings is treated as
/// gone, which is how a dropped phone is noticed.
const Duration spadesPingInterval = Duration(seconds: 5);

List<int> _challengeBytes(
  String hostNonce,
  String guestNonce,
  String guestPub,
) => utf8.encode(
  'spades-lan-challenge|$spadesLanVersion|$hostNonce|$guestNonce|$guestPub',
);

List<int> _readyBytes(String hostNonce, String guestNonce, String hostPub) =>
    utf8.encode(
      'spades-lan-ready|$spadesLanVersion|$hostNonce|$guestNonce|$hostPub',
    );

/// Picks the address other phones on the Wi-Fi can reach from the phone's
/// network interfaces, as (interface name, IPv4 address) pairs. Android lists
/// the mobile-data interface (rmnet*, ccmni*, ...) beside Wi-Fi (wlan0), and
/// the first one found used to win, which advertised an address nobody on
/// the Wi-Fi can reach. Wi-Fi / Ethernet names win, then private ranges;
/// mobile, VPN and tunnel interfaces come last. Null when none is usable.
String? pickLanAddress(List<(String, String)> nics) {
  int? score((String, String) n) {
    final name = n.$1.toLowerCase();
    final ip = n.$2;
    if (ip.startsWith('127.') || ip.startsWith('169.254.')) return null;
    var sc = 0;
    final mobileOrTunnel = RegExp(
      r'^(rmnet|ccmni|pdp|ppp|tun|tap|ipsec|wg|v4-|dummy|clat|p2p|lo)',
    );
    if (mobileOrTunnel.hasMatch(name)) {
      sc -= 100;
    } else if (RegExp(r'^(wlan|wl|eth|en|ap|swlan|softap)').hasMatch(name)) {
      sc += 100;
    }
    final p = ip.split('.');
    final a = p.length == 4 ? int.tryParse(p[0]) ?? 0 : 0;
    final b = p.length == 4 ? int.tryParse(p[1]) ?? 0 : 0;
    final private =
        a == 10 || (a == 192 && b == 168) || (a == 172 && b >= 16 && b <= 31);
    if (private) sc += 10;
    // Carrier-grade NAT range (mobile data), never the local Wi-Fi.
    if (a == 100 && b >= 64 && b <= 127) sc -= 50;
    return sc;
  }

  String? best;
  var bestScore = -1 << 30;
  for (final n in nics) {
    final sc = score(n);
    if (sc == null) continue;
    if (sc > bestScore) {
      bestScore = sc;
      best = n.$2;
    }
  }
  return best;
}

/// The phone's Wi-Fi / LAN IPv4 address (the one other phones can reach),
/// or null when there is none (Wi-Fi off).
Future<InternetAddress?> spadesLanIpv4() async {
  try {
    final nics = await NetworkInterface.list(type: InternetAddressType.IPv4);
    final pairs = <(String, String)>[
      for (final nic in nics)
        for (final a in nic.addresses)
          if (!a.isLoopback) (nic.name, a.address),
    ];
    final pick = pickLanAddress(pairs);
    if (pick != null) return InternetAddress(pick);
  } catch (_) {}
  return null;
}

class LanSpadesTransport implements SpadesTransport {
  LanSpadesTransport(
    this.identity, {
    this.bindAddress,
    this.port = spadesLanDefaultPort,
    this.handshakeTimeout = spadesHandshakeTimeout,
    this.pingInterval = spadesPingInterval,
  });

  final SpadesIdentity identity;

  /// Tests bind loopback; the app leaves it null (the Wi-Fi address).
  final InternetAddress? bindAddress;
  final int port;
  final Duration handshakeTimeout;
  final Duration? pingInterval;

  @override
  Future<SpadesListener> listen() async {
    final ip = bindAddress ?? await spadesLanIpv4();
    if (ip == null) {
      throw const SpadesNetError(
        'No Wi-Fi address found. Connect to Wi-Fi to host a table.',
      );
    }
    HttpServer? server;
    for (var p = port; p < port + spadesLanPortFallbacks; p++) {
      try {
        server = await HttpServer.bind(ip, p);
        break;
      } on SocketException {
        continue;
      }
    }
    if (server == null) {
      throw const SpadesNetError('Could not open a table port on this phone.');
    }
    return _LanListener(
      this,
      server,
      SpadesEndpoint.lan(ip.address, server.port),
    );
  }

  @override
  Future<SpadesLink> connect(SpadesEndpoint to, {String? expectHostKey}) async {
    if (to.kind != 'lan') {
      throw SpadesNetError('This phone cannot reach a "${to.kind}" table yet.');
    }
    final ip = to.address['ip'];
    final port = to.address['port'];
    if (ip is! String || port is! int) {
      throw const SpadesNetError('That table address is incomplete.');
    }
    WebSocket socket;
    try {
      socket = await WebSocket.connect('ws://$ip:$port')
          .timeout(spadesConnectTimeout);
    } on TimeoutException {
      throw const SpadesNetError('Could not reach the host in time.');
    } catch (_) {
      throw const SpadesNetError(
        'Could not reach the host. Same Wi-Fi, and the address as shown?',
      );
    }
    socket.pingInterval = pingInterval;
    final link = _WsLink(socket);
    try {
      final guestNonce = randomSpadesHex(8);
      link.sendRaw({
        'hs': 'hello',
        'v': spadesLanVersion,
        'pub': identity.pubkeyHex,
        'nonce': guestNonce,
      });
      final ch = await link.nextHandshake(handshakeTimeout);
      final hostPub = ch['pub'];
      final hostNonce = ch['nonce'];
      final sig = ch['sig'];
      if (ch['hs'] == 'refuse') {
        throw SpadesNetError(
          'The host turned us away (${ch['reason'] ?? 'no reason'}).',
        );
      }
      if (ch['hs'] != 'challenge' ||
          !isSpadesHex(hostPub, 64) ||
          !isSpadesHex(hostNonce, 16) ||
          sig is! String) {
        throw const SpadesNetError('The host answered wrong.');
      }
      if (expectHostKey != null && hostPub != expectHostKey) {
        throw const SpadesNetError(
          "The host's key did not match the table listing. Not joining.",
        );
      }
      if (!await spadesVerify(
        _challengeBytes(hostNonce as String, guestNonce, identity.pubkeyHex),
        sig,
        hostPub as String,
      )) {
        throw const SpadesNetError("The host's signature did not check out.");
      }
      link.sendRaw({
        'hs': 'ready',
        'sig': await identity.sign(_readyBytes(hostNonce, guestNonce, hostPub)),
      });
      final ok = await link.nextHandshake(handshakeTimeout);
      if (ok['hs'] != 'ok') {
        throw const SpadesNetError('The host never confirmed the connection.');
      }
      link.open(hostPub);
      return link;
    } on SpadesNetError {
      await link.close();
      rethrow;
    } on TimeoutException {
      await link.close();
      throw const SpadesNetError(
        'The host stopped answering while connecting.',
      );
    } catch (_) {
      await link.close();
      throw const SpadesNetError('The connection broke while connecting.');
    }
  }
}

class _LanListener implements SpadesListener {
  _LanListener(this._t, this._server, this.endpoint) {
    _server.listen(_onRequest, onError: (Object _) {}, cancelOnError: false);
  }

  final LanSpadesTransport _t;
  final HttpServer _server;
  @override
  final SpadesEndpoint endpoint;
  final _events = StreamController<SpadesConnectionEvent>.broadcast();
  final Set<_WsLink> _links = {};
  bool _closed = false;

  @override
  Stream<SpadesConnectionEvent> get events => _events.stream;

  Future<void> _onRequest(HttpRequest request) async {
    if (_closed || !WebSocketTransformer.isUpgradeRequest(request)) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close().catchError((Object _) {});
      return;
    }
    WebSocket socket;
    try {
      socket = await WebSocketTransformer.upgrade(request);
    } catch (_) {
      return;
    }
    socket.pingInterval = _t.pingInterval;
    final link = _WsLink(socket);
    try {
      final hello = await link.nextHandshake(_t.handshakeTimeout);
      final guestPub = hello['pub'];
      final guestNonce = hello['nonce'];
      if (hello['hs'] != 'hello' ||
          hello['v'] != spadesLanVersion ||
          !isSpadesHex(guestPub, 64) ||
          !isSpadesHex(guestNonce, 16)) {
        link.sendRaw({
          'hs': 'refuse',
          'reason': 'unsupported or malformed hello',
        });
        await link.close();
        return;
      }
      final hostNonce = randomSpadesHex(8);
      link.sendRaw({
        'hs': 'challenge',
        'pub': _t.identity.pubkeyHex,
        'nonce': hostNonce,
        'sig': await _t.identity.sign(
          _challengeBytes(hostNonce, guestNonce as String, guestPub as String),
        ),
      });
      final ready = await link.nextHandshake(_t.handshakeTimeout);
      final sig = ready['sig'];
      if (ready['hs'] != 'ready' ||
          sig is! String ||
          !await spadesVerify(
            _readyBytes(hostNonce, guestNonce, _t.identity.pubkeyHex),
            sig,
            guestPub,
          )) {
        link.sendRaw({'hs': 'refuse', 'reason': 'signature did not check out'});
        await link.close();
        return;
      }
      if (_closed) {
        await link.close();
        return;
      }
      link.sendRaw({'hs': 'ok'});
      link.open(guestPub);
      _links.add(link);
      _events.add(SpadesPeerConnected(link));
      unawaited(
        link.done.then((_) {
          _links.remove(link);
          if (!_events.isClosed) _events.add(SpadesPeerDisconnected(link));
        }),
      );
    } catch (_) {
      await link.close();
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _server.close(force: true);
    } catch (_) {}
    for (final l in [..._links]) {
      await l.close();
    }
    await _events.close();
  }
}

/// A WebSocket as a [SpadesLink]. One listener on the socket for its whole
/// life: handshake frames are read from a small queue, and once [open]
/// runs every later frame goes to [frames] (buffered until listened to, so
/// nothing that arrives between the handshake and the protocol is lost).
class _WsLink implements SpadesLink {
  _WsLink(this._socket) {
    _sub = _socket.listen(
      (event) {
        if (event is! String) return;
        if (_opened) {
          if (!_frames.isClosed) _frames.add(event);
        } else {
          _pending.add(event);
          _wake();
        }
      },
      onDone: _finish,
      onError: (Object _) => _finish(),
      cancelOnError: true,
    );
  }

  final WebSocket _socket;
  late final StreamSubscription<dynamic> _sub;
  final _frames = StreamController<String>();
  final Queue<String> _pending = Queue();
  Completer<void>? _waiter;
  final _done = Completer<void>();
  bool _opened = false;
  String _peerKey = '';

  @override
  String get peerKey => _peerKey;

  @override
  Stream<String> get frames => _frames.stream;

  @override
  Future<void> get done => _done.future;

  @override
  bool get isClosed => _done.isCompleted;

  void _wake() {
    final w = _waiter;
    _waiter = null;
    if (w != null && !w.isCompleted) w.complete();
  }

  void _finish() {
    if (!_done.isCompleted) _done.complete();
    _wake();
    if (!_frames.isClosed) _frames.close();
  }

  void sendRaw(Map<String, Object?> m) => send(jsonEncode(m));

  /// Next handshake frame as a JSON object. Throws [TimeoutException] or a
  /// [SpadesNetError] when the socket closes first.
  Future<Map<String, dynamic>> nextHandshake(Duration timeout) async {
    final deadline = DateTime.now().add(timeout);
    while (_pending.isEmpty) {
      if (isClosed) throw const SpadesNetError('The other phone hung up.');
      final left = deadline.difference(DateTime.now());
      if (left.isNegative) throw TimeoutException('handshake');
      _waiter = Completer<void>();
      await _waiter!.future.timeout(left);
    }
    final decoded = jsonDecode(_pending.removeFirst());
    if (decoded is! Map<String, dynamic>) {
      throw const SpadesNetError('Malformed handshake frame.');
    }
    return decoded;
  }

  /// Ends the handshake: [peerKey] is set and later frames go to [frames].
  void open(String peerKey) {
    _peerKey = peerKey;
    _opened = true;
    while (_pending.isNotEmpty) {
      _frames.add(_pending.removeFirst());
    }
    if (isClosed && !_frames.isClosed) _frames.close();
  }

  @override
  void send(String frame) {
    if (isClosed) return;
    try {
      _socket.add(frame);
    } catch (_) {}
  }

  @override
  Future<void> close() async {
    try {
      await _socket.close().timeout(const Duration(seconds: 2));
    } catch (_) {}
    await _sub.cancel().catchError((Object _) {});
    _finish();
  }
}
