/// The transport seam for Spades tables: how framed messages get between a
/// host and its guests, whatever carries them.
///
/// The table protocol (host.dart / guest.dart) only ever sees a
/// [SpadesLink]: an authenticated pipe to one peer, whose identity is an
/// Ed25519 public key the transport has already proved. The first
/// implementation is the same-Wi-Fi WebSocket in lan_transport.dart. A
/// later transport implements these same interfaces and nothing above them
/// changes.
library spades_net_transport;

import 'dart:async';

/// Where a host can be reached. [kind] names the transport (`lan` today);
/// [address] is whatever that transport needs (`{ip, port}` for LAN).
class SpadesEndpoint {
  const SpadesEndpoint(this.kind, this.address);

  /// A same-Wi-Fi WebSocket endpoint.
  factory SpadesEndpoint.lan(String ip, int port) =>
      SpadesEndpoint('lan', {'ip': ip, 'port': port});

  final String kind;
  final Map<String, Object?> address;

  /// `ip:port` for LAN, otherwise the raw address.
  String get label =>
      kind == 'lan' ? '${address['ip']}:${address['port']}' : '$kind $address';

  Map<String, Object?> toJson() => {'kind': kind, ...address};

  static SpadesEndpoint? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kind = raw['kind'];
    if (kind is! String || kind.isEmpty) return null;
    final address = Map<String, Object?>.from(raw)..remove('kind');
    return SpadesEndpoint(kind, address);
  }
}

/// One authenticated, ordered connection to a peer. Frames are opaque text
/// to the transport (the table protocol puts JSON in them).
abstract class SpadesLink {
  /// The peer's Ed25519 public key (64 hex), proved by the transport's
  /// handshake: the peer signed a fresh challenge with it.
  String get peerKey;

  /// Frames from the peer, in order. Single-subscription and buffered until
  /// someone listens (so nothing is lost after the handshake); it closes
  /// when the link does.
  Stream<String> get frames;

  /// Queues one frame. Never throws; a frame on a closed link is dropped.
  void send(String frame);

  /// Completes when the link closes for any reason (either side closed it,
  /// or the network dropped).
  Future<void> get done;

  bool get isClosed;

  /// Closes the link (queued frames go out first where the transport can).
  Future<void> close();
}

/// Something that happened to a host's listener.
sealed class SpadesConnectionEvent {
  const SpadesConnectionEvent(this.link);
  final SpadesLink link;
}

/// A guest finished the transport handshake.
class SpadesPeerConnected extends SpadesConnectionEvent {
  const SpadesPeerConnected(super.link);
}

/// A connected guest's link closed.
class SpadesPeerDisconnected extends SpadesConnectionEvent {
  const SpadesPeerDisconnected(super.link);
}

/// A host's open listener: where guests reach it, and who connects.
abstract class SpadesListener {
  SpadesEndpoint get endpoint;

  /// Connect / disconnect events, one per guest link (broadcast).
  Stream<SpadesConnectionEvent> get events;

  /// Stops accepting guests and closes every link it handed out.
  Future<void> close();
}

/// A way to host and join tables.
abstract class SpadesTransport {
  /// Starts accepting guests (host side).
  Future<SpadesListener> listen();

  /// Connects to a host (guest side). With [expectHostKey] the host must
  /// prove that exact key (a pinned key, e.g. from a signed table listing or
  /// a QR code); otherwise any key the host proves is accepted and the
  /// table's join code is what the guest relies on.
  Future<SpadesLink> connect(SpadesEndpoint to, {String? expectHostKey});
}

/// A transport failure, in plain words for the lobby screen.
class SpadesNetError implements Exception {
  const SpadesNetError(this.message);
  final String message;
  @override
  String toString() => 'SpadesNetError: $message';
}
