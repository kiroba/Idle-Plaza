/// Spades tables over a network: host-authoritative, hidden hands, a
/// transport seam ([SpadesTransport]) and the first transport, same-Wi-Fi
/// WebSocket ([LanSpadesTransport]). Plain Dart, no Flutter.
///
/// v1 LAN frames are plaintext and the 6-digit join code is not a secret;
/// see lan_transport.dart and protocol.dart.
library spades_net;

export 'client.dart';
export 'guest.dart';
export 'host.dart';
export 'identity.dart';
export 'lan_discovery.dart';
export 'lan_transport.dart';
export 'lobby.dart';
export 'protocol.dart';
export 'table_state.dart';
export 'table_talk.dart';
export 'transport.dart';
export 'watcher.dart';
