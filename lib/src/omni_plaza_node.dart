// Idle-Plaza's link to the Omni Plaza node on this phone (Slice 1:
// connect, probe, status, offline fallback).
//
// The node is an enhancement, never a requirement: everything in Idle-Plaza
// (Spades LAN tables, Plaza screens, Arcade, Brawler launch) keeps working
// with no node present, and a missing node is a quiet status, not a blocker.
//
// Built on the shared pure-Dart core clients from omni_core v0.3.0, behind
// the scenes — no user-facing setup, no manual addresses. The probe is
// OmniHubClient.connection(): GET 127.0.0.1:9100/api/v1/telemetry/node-health,
// with the saved node token sent as "Authorization: Bearer <token>" on every
// probe (the daemon accepts Bearer on loopback; the Android node app requires
// it). The token is never logged and never put in an event.
//
// Three states are told apart honestly, and a 401 is never called "dead":
//   connected    — the node answered; its version is shown
//   wrongKey     — the node is running but refused/missing the token (401)
//   notAnswering — nothing answered (no node / node app not running)
import 'package:flutter/foundation.dart';
import 'package:omni_core/omni_core.dart'
    show HubConnection, HubConnectionState, OmniHubClient;
import 'package:omni_core/omni_signal_client.dart'
    show OmniSignalClient, SignalHub, SignalSignFn;

/// Where the Omni Plaza node token is kept between runs.
abstract class NodeTokenStore {
  Future<String?> read();
  Future<void> write(String value);
}

/// Token kept in memory only (tests, and a fallback if secure storage fails).
class MemoryNodeTokenStore implements NodeTokenStore {
  String? _value;
  MemoryNodeTokenStore([this._value]);

  @override
  Future<String?> read() async => _value;

  @override
  Future<void> write(String value) async => _value = value;
}

enum OmniPlazaNodeState {
  /// No probe has finished yet.
  checking,

  /// The node answered node-health; [OmniPlazaNodeStatus.version] is its.
  connected,

  /// The node is running but the token is wrong or missing (HTTP 401).
  wrongKey,

  /// The node answered but refused this app (HTTP 403).
  refused,

  /// Nothing answered: no node, or the node app is not running.
  notAnswering,

  /// The node answered something unexpected.
  error,
}

class OmniPlazaNodeStatus {
  final OmniPlazaNodeState state;

  /// The node's version, when it answered with one.
  final String? version;

  /// Peers the node reported, when connected.
  final int? peers;

  /// Plain-words detail for the tap-through sheet (never the token).
  final String? detail;

  const OmniPlazaNodeStatus(this.state, {this.version, this.peers, this.detail});

  bool get isConnected => state == OmniPlazaNodeState.connected;

  /// One honest line for the status chip.
  String get words {
    switch (state) {
      case OmniPlazaNodeState.checking:
        return 'Checking Omni Plaza node…';
      case OmniPlazaNodeState.connected:
        return version == null
            ? 'Omni Plaza node connected'
            : 'Omni Plaza node connected · v$version';
      case OmniPlazaNodeState.wrongKey:
        return 'Omni Plaza node running, wrong key';
      case OmniPlazaNodeState.refused:
        return 'Omni Plaza node refused this app';
      case OmniPlazaNodeState.notAnswering:
        return 'Omni Plaza node not answering';
      case OmniPlazaNodeState.error:
        return 'Omni Plaza node problem';
    }
  }

  /// What the state means, for the detail sheet. Offline is normal here.
  String get explanation {
    switch (state) {
      case OmniPlazaNodeState.checking:
        return 'Asking the node on this phone whether it is there.';
      case OmniPlazaNodeState.connected:
        final p = peers == null ? '' : ' It reports $peers peer${peers == 1 ? '' : 's'}.';
        return 'The node on this phone answered.$p Plaza events and identity '
            'over the node come in the next slice; for now this proves the link.';
      case OmniPlazaNodeState.wrongKey:
        return 'The node is running on this phone, but it refused the key this '
            'app sent (or none was sent). Paste the token from the node app '
            '(Connect apps) below. Everything in Idle-Plaza keeps working '
            'without it.';
      case OmniPlazaNodeState.refused:
        return 'The node answered but refused this app (HTTP 403). '
            'Everything in Idle-Plaza keeps working without it.';
      case OmniPlazaNodeState.notAnswering:
        return 'No node answered on this phone. That is fine: Spades tables, '
            'the Arcade and the Plaza screens all work on their own. Start '
            'the Omni Node app and check again to connect.';
      case OmniPlazaNodeState.error:
        return 'The node answered something unexpected'
            '${detail == null ? '' : ' ($detail)'}. Everything in Idle-Plaza '
            'keeps working without it.';
    }
  }
}

/// Maps one core probe result to the status the Plaza shows. Pure, so the
/// three honest states are unit-tested without a node.
OmniPlazaNodeStatus statusFromConnection(HubConnection c) {
  switch (c.state) {
    case HubConnectionState.connected:
      return OmniPlazaNodeStatus(
        OmniPlazaNodeState.connected,
        version: c.status.version,
        peers: c.status.peers,
      );
    case HubConnectionState.unauthorized:
      return const OmniPlazaNodeStatus(OmniPlazaNodeState.wrongKey);
    case HubConnectionState.forbidden:
      return const OmniPlazaNodeStatus(OmniPlazaNodeState.refused);
    case HubConnectionState.unreachable:
      return const OmniPlazaNodeStatus(OmniPlazaNodeState.notAnswering);
    case HubConnectionState.error:
      return OmniPlazaNodeStatus(OmniPlazaNodeState.error, detail: c.detail);
  }
}

/// Probes the local node. Injectable so tests never touch the network.
typedef NodeProbe = Future<HubConnection> Function(String? token);

Future<HubConnection> _localProbe(String? token) => OmniHubClient(
      host: OmniPlazaNode.host,
      telemetryPort: OmniPlazaNode.telemetryPort,
      ipcPort: OmniPlazaNode.ipcPort,
      token: token,
    ).connection();

class OmniPlazaNode {
  /// The Omni Plaza node on this phone. Local first, always: cleartext HTTP
  /// is only allowed to loopback (network_security_config), and no address
  /// is ever typed by hand.
  static const String host = '127.0.0.1';
  static const int telemetryPort = 9100;
  static const int ipcPort = 5000;

  final NodeTokenStore _tokenStore;
  final NodeProbe _probe;

  String _token = '';
  bool _tokenLoaded = false;

  /// The latest status; the chip listens to this.
  final ValueNotifier<OmniPlazaNodeStatus> status =
      ValueNotifier(const OmniPlazaNodeStatus(OmniPlazaNodeState.checking));

  OmniPlazaNode({required NodeTokenStore tokenStore, NodeProbe? probe})
      : _tokenStore = tokenStore,
        _probe = probe ?? _localProbe;

  /// Whether a token is saved (the value itself is never shown).
  bool get hasToken => _token.isNotEmpty;

  /// The hub client for this phone's node, token attached. Slice 2 reads
  /// (events, OmniMind, identity) go through here.
  OmniHubClient get hub => OmniHubClient(
        host: host,
        telemetryPort: telemetryPort,
        ipcPort: ipcPort,
        token: _token.isEmpty ? null : _token,
      );

  /// The signaling client for this phone's node, once an identity exists to
  /// sign with. Wired here so Slice 2 does not invent its own route; nothing
  /// calls it yet, and it sends nothing on construction.
  OmniSignalClient signalClient({
    required String pubkeyHex,
    required SignalSignFn sign,
  }) =>
      OmniSignalClient(
        hub: SignalHub(
          host: host,
          ipcPort: ipcPort,
          token: _token.isEmpty ? null : _token,
        ),
        pubkeyHex: pubkeyHex,
        sign: sign,
      );

  Future<void> _loadToken() async {
    if (_tokenLoaded) return;
    _tokenLoaded = true;
    try {
      _token = (await _tokenStore.read())?.trim() ?? '';
    } catch (_) {
      _token = '';
    }
  }

  /// Probes the node and publishes the honest state. Never throws, never
  /// blocks the app: a missing node is just [OmniPlazaNodeState.notAnswering].
  Future<OmniPlazaNodeStatus> refresh() async {
    await _loadToken();
    HubConnection result;
    try {
      result = await _probe(_token.isEmpty ? null : _token);
    } catch (_) {
      result = const HubConnection(HubConnectionState.unreachable);
    }
    final next = statusFromConnection(result);
    status.value = next;
    return next;
  }

  /// Saves a token pasted from the node app's Connect apps screen, then
  /// re-probes so the chip tells the truth right away. An empty value
  /// clears the saved token.
  Future<OmniPlazaNodeStatus> saveToken(String value) async {
    _token = value.trim();
    _tokenLoaded = true;
    try {
      await _tokenStore.write(_token);
    } catch (_) {}
    return refresh();
  }
}
