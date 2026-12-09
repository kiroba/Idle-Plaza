/// The simple LAN table broadcast: a hosting phone announces a signed
/// [TableListing] on the local network over UDP, and the Spades Lounge
/// lists the tables it hears. Local network only; nothing is relayed or
/// stored beyond a few seconds.
///
/// * [SpadesLanAnnouncer] sends the host's listing every [interval] to the
///   broadcast address on UDP [spadesLanListingPort] (5079).
/// * [SpadesLanBrowser] listens on that port, keeps listings whose host
///   signature checks out, and forgets a table [life] after it last heard
///   it.
///
/// A listing is signed by the host's player key, and the guest pins that
/// key when it joins from the list, so a listing can't be forged or have
/// its address swapped. Listings are NOT private: anyone on the network can
/// read them, including the table id (and so the join code, which is not a
/// secret; see [spadesTableCode]).
///
/// Android may filter broadcast packets on some phones or Wi-Fi networks
/// (guest Wi-Fi, AP isolation). The QR and the code + IP join still work
/// there.
library spades_net_lan_discovery;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'lan_transport.dart';
import 'lobby.dart';
import 'protocol.dart';

/// UDP port for LAN table listings (TCP 5078 is the table itself).
const int spadesLanListingPort = 5079;

/// How often a host re-announces, and how long a browser keeps a table it
/// has stopped hearing.
const Duration spadesListingInterval = Duration(seconds: 2);
const Duration spadesListingLife = Duration(seconds: 8);

/// Datagrams bigger than this are ignored (a listing is well under 1 KB).
const int spadesListingMaxBytes = 4096;

/// At most this many tables are kept at once.
const int spadesListingMaxTables = 32;

class SpadesLanAnnouncer {
  SpadesLanAnnouncer(
    this.listing, {
    this.port = spadesLanListingPort,
    this.interval = spadesListingInterval,
    this.broadcast = true,
    this.targets = const [],
    this.bindAddress,
  });

  /// Local address to send from (null: the Wi-Fi address).
  final InternetAddress? bindAddress;

  /// The current signed listing (null to skip a beat, e.g. not open yet).
  final Future<TableListing?> Function() listing;
  final int port;
  final Duration interval;

  /// Send to the broadcast addresses. Tests turn it off and use [targets].
  final bool broadcast;

  /// Extra unicast addresses to send to (tests: loopback).
  final List<InternetAddress> targets;

  RawDatagramSocket? _socket;
  Timer? _timer;
  bool _sending = false;

  bool get isRunning => _socket != null;

  Future<void> start() async {
    if (_socket != null) return;
    // Send from the Wi-Fi address. Bound to "any", Android routes the
    // 255.255.255.255 broadcast out of the default network, which is mobile
    // data when it is on, so nobody on the Wi-Fi heard the table.
    RawDatagramSocket s;
    final wifi = bindAddress ?? (broadcast ? await spadesLanIpv4() : null);
    try {
      s = await RawDatagramSocket.bind(wifi ?? InternetAddress.anyIPv4, 0);
    } catch (_) {
      s = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    }
    s.broadcastEnabled = true;
    _socket = s;
    await announceNow();
    _timer = Timer.periodic(interval, (_) => announceNow());
  }

  /// Sends the listing once, now (also called when the seats change).
  Future<void> announceNow() async {
    final s = _socket;
    if (s == null || _sending) return;
    _sending = true;
    try {
      final l = await listing();
      if (l == null || _socket == null) return;
      final bytes = utf8.encode(l.encode());
      final to = <InternetAddress>[...targets];
      if (broadcast) {
        to.add(InternetAddress('255.255.255.255'));
        final ip = l.endpoint.address['ip'];
        // Also the subnet's directed broadcast (x.y.z.255), which some
        // phones send out when they drop the limited broadcast.
        if (ip is String) {
          final parts = ip.split('.');
          if (parts.length == 4 && ip != '127.0.0.1') {
            to.add(InternetAddress('${parts[0]}.${parts[1]}.${parts[2]}.255'));
          }
        }
      }
      for (final a in to) {
        try {
          s.send(bytes, a, port);
        } catch (_) {}
      }
    } catch (_) {
      // A missed beat is fine; the next one goes out in [interval].
    } finally {
      _sending = false;
    }
  }

  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
    _socket?.close();
    _socket = null;
  }
}

class SpadesLanBrowser {
  SpadesLanBrowser({
    this.port = spadesLanListingPort,
    this.bindAddress,
    this.life = spadesListingLife,
  });

  final int port;

  /// Tests bind loopback; the app listens on every interface.
  final InternetAddress? bindAddress;
  final Duration life;

  RawDatagramSocket? _socket;
  Timer? _prune;
  final Map<String, _Heard> _tables = {};
  final _out = StreamController<List<TableListing>>.broadcast();

  /// The port actually bound (useful when [port] is 0 in tests).
  int? get boundPort => _socket?.port;

  /// Every change to the list of tables heard (verified, newest info).
  Stream<List<TableListing>> get tables => _out.stream;

  /// Tables heard within [life], newest first.
  List<TableListing> get current {
    final list = _tables.values.toList()
      ..sort((a, b) => b.heard.compareTo(a.heard));
    return [for (final h in list) h.listing];
  }

  /// Starts listening. Throws a [SocketException] if the port can't be
  /// opened (the screen then offers the code + IP join instead).
  Future<void> start() async {
    if (_socket != null) return;
    final s = await RawDatagramSocket.bind(
      bindAddress ?? InternetAddress.anyIPv4,
      port,
      reuseAddress: true,
    );
    _socket = s;
    s.listen((event) {
      if (event != RawSocketEvent.read) return;
      final d = s.receive();
      if (d != null) unawaited(_onDatagram(d));
    });
    _prune = Timer.periodic(const Duration(seconds: 1), (_) => _expire());
  }

  Future<void> _onDatagram(Datagram d) async {
    if (d.data.length > spadesListingMaxBytes) return;
    String text;
    try {
      text = utf8.decode(d.data);
    } catch (_) {
      return;
    }
    final l = TableListing.tryParse(text);
    if (l == null || l.protocolVersion != spadesProtocolVersion) return;
    if (l.endpoint.kind != 'lan') return;
    final id = '${l.hostKey}/${l.tableId}';
    final known = _tables[id];
    // An older copy (a replay, or packets out of order) never replaces a
    // newer one.
    if (known != null && l.timestampMs < known.listing.timestampMs) return;
    if (known == null && _tables.length >= spadesListingMaxTables) return;
    if (!await l.verify()) return;
    _tables[id] = _Heard(l, DateTime.now());
    _emit();
  }

  void _expire() {
    final cutoff = DateTime.now().subtract(life);
    final before = _tables.length;
    _tables.removeWhere((_, h) => h.heard.isBefore(cutoff));
    if (_tables.length != before) _emit();
  }

  void _emit() {
    if (!_out.isClosed) _out.add(current);
  }

  Future<void> stop() async {
    _prune?.cancel();
    _prune = null;
    _socket?.close();
    _socket = null;
    _tables.clear();
    if (!_out.isClosed) await _out.close();
  }
}

class _Heard {
  _Heard(this.listing, this.heard);
  final TableListing listing;
  final DateTime heard;
}

/// The endpoint a LAN host advertises (for screens that show it).
String spadesLanLabel(TableListing l) =>
    '${l.endpoint.address['ip']}:${l.endpoint.address['port'] ?? spadesLanDefaultPort}';
