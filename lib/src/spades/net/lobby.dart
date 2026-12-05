/// The seat / lobby model of a hosted Spades table, the signed
/// [TableListing] a discovery source shows, and the QR pairing payload.
library spades_net_lobby;

import 'dart:convert';

import '../rules.dart';
import 'identity.dart';
import 'protocol.dart';
import 'transport.dart';

/// Who sits in a seat.
enum SpadesSeatKind { open, human, bot }

/// One of the four seats. Seats 0 & 2 are partners, 1 & 3 are partners.
class SpadesSeat {
  const SpadesSeat({
    required this.index,
    this.kind = SpadesSeatKind.open,
    this.key,
    this.name = '',
    this.connected = false,
    this.botStandIn = false,
    this.isHost = false,
  });

  final int index;
  final SpadesSeatKind kind;

  /// The player's Ed25519 key (humans only). Kept while a bot stands in, so
  /// the same key can take the seat back.
  final String? key;
  final String name;

  /// A human whose link is up (the host's own seat is always connected).
  final bool connected;

  /// A human seat whose player dropped: the bot is playing it until they
  /// rejoin.
  final bool botStandIn;
  final bool isHost;

  bool get isOpen => kind == SpadesSeatKind.open;
  bool get isHuman => kind == SpadesSeatKind.human;

  /// Whether the host's bot makes this seat's moves.
  bool get botControlled => kind == SpadesSeatKind.bot || botStandIn;

  /// Plain words for the seat list.
  String get label => switch (kind) {
    SpadesSeatKind.open => 'Open seat',
    SpadesSeatKind.bot => 'Bot',
    SpadesSeatKind.human =>
      botStandIn
          ? '$name (bot playing)'
          : connected
          ? name
          : '$name (reconnecting…)',
  };

  SpadesSeat copyWith({
    SpadesSeatKind? kind,
    String? key,
    String? name,
    bool? connected,
    bool? botStandIn,
    bool? isHost,
  }) => SpadesSeat(
    index: index,
    kind: kind ?? this.kind,
    key: key ?? this.key,
    name: name ?? this.name,
    connected: connected ?? this.connected,
    botStandIn: botStandIn ?? this.botStandIn,
    isHost: isHost ?? this.isHost,
  );

  static SpadesSeat openSeat(int index) => SpadesSeat(index: index);

  Map<String, Object?> toJson() => {
    'i': index,
    'k': kind.name,
    if (key != null) 'key': key,
    'name': name,
    'on': connected,
    'bot': botStandIn,
    'host': isHost,
  };

  static SpadesSeat fromJson(Map<String, dynamic> m) => SpadesSeat(
    index: m['i'] as int,
    kind: SpadesSeatKind.values.byName(m['k'] as String),
    key: m['key'] as String?,
    name: (m['name'] as String?) ?? '',
    connected: m['on'] == true,
    botStandIn: m['bot'] == true,
    isHost: m['host'] == true,
  );
}

/// The table as everyone at it sees it before and during play.
class SpadesLobby {
  const SpadesLobby({
    required this.tableId,
    required this.hostKey,
    required this.hostName,
    required this.seats,
    required this.started,
    required this.rulesSummary,
    this.codeRequired = false,
  });

  final String tableId;
  final String hostKey;
  final String hostName;
  final List<SpadesSeat> seats;
  final bool started;
  final String rulesSummary;

  /// A private table: joining needs the 6-digit code.
  final bool codeRequired;

  int get openSeats => seats.where((s) => s.isOpen).length;
  int get humans => seats.where((s) => s.isHuman).length;

  /// The seat [key] holds, or null.
  int? seatOf(String key) {
    for (final s in seats) {
      if (s.key == key) return s.index;
    }
    return null;
  }

  Map<String, Object?> toJson() => {
    'table': tableId,
    'host_key': hostKey,
    'host_name': hostName,
    'seats': [for (final s in seats) s.toJson()],
    'started': started,
    'rules': rulesSummary,
    'code_required': codeRequired,
  };

  static SpadesLobby? fromJson(Object? raw) {
    try {
      final m = raw as Map<String, dynamic>;
      final seats = [
        for (final s in m['seats'] as List)
          SpadesSeat.fromJson(s as Map<String, dynamic>),
      ];
      if (seats.length != 4) return null;
      return SpadesLobby(
        tableId: m['table'] as String,
        hostKey: m['host_key'] as String,
        hostName: m['host_name'] as String,
        seats: seats,
        started: m['started'] == true,
        rulesSummary: (m['rules'] as String?) ?? '',
        codeRequired: m['code_required'] == true,
      );
    } catch (_) {
      return null;
    }
  }
}

/// One line about the rules for a listing, e.g. "To 500 · nil on · 10 bags
/// -100".
String spadesRulesSummary(SpadesRules r) =>
    'To ${r.winningScore} · nil ${r.allowNil ? 'on' : 'off'} · '
    '${r.bagLimit} bags -${r.bagPenalty}';

/// A table as a discovery source lists it, signed by the host's key so a
/// listing can't be forged or have its address swapped.
///
/// Signed bytes: `"spades-listing|" + jsonEncode(unsigned)` where
/// `unsigned` is [toJson] without `sig`, keys in the fixed order written
/// below. A receiver rebuilds the same map from the parsed fields and
/// checks the signature with [verify].
class TableListing {
  const TableListing({
    required this.tableId,
    required this.hostKey,
    required this.hostName,
    required this.seats,
    required this.started,
    required this.rulesSummary,
    required this.codeRequired,
    required this.endpoint,
    required this.timestampMs,
    this.protocolVersion = spadesProtocolVersion,
    this.signature = '',
  });

  final String tableId;
  final String hostKey;
  final String hostName;

  /// Per seat: `open`, `human` or `bot`.
  final List<String> seats;
  final bool started;
  final String rulesSummary;
  final bool codeRequired;
  final SpadesEndpoint endpoint;
  final int timestampMs;
  final int protocolVersion;

  /// Host's Ed25519 signature (128 hex) over [signingBytes].
  final String signature;

  int get openSeats => seats.where((s) => s == 'open').length;

  /// Whether this app can join it (same protocol, a seat open, not started).
  bool get joinable =>
      protocolVersion == spadesProtocolVersion && !started && openSeats > 0;

  Map<String, Object?> _unsigned() => {
    'proto': protocolVersion,
    'table': tableId,
    'host_key': hostKey,
    'host_name': hostName,
    'seats': seats,
    'started': started,
    'rules': rulesSummary,
    'code_required': codeRequired,
    'endpoint': endpoint.toJson(),
    'ts': timestampMs,
  };

  List<int> get signingBytes =>
      utf8.encode('spades-listing|${jsonEncode(_unsigned())}');

  Map<String, Object?> toJson() => {..._unsigned(), 'sig': signature};

  String encode() => jsonEncode(toJson());

  /// Builds and signs a listing for a hosted table.
  static Future<TableListing> sign({
    required SpadesIdentity host,
    required SpadesLobby lobby,
    required SpadesEndpoint endpoint,
    DateTime? now,
  }) async {
    final unsigned = TableListing(
      tableId: lobby.tableId,
      hostKey: host.pubkeyHex,
      hostName: lobby.hostName,
      seats: [for (final s in lobby.seats) s.kind.name],
      started: lobby.started,
      rulesSummary: lobby.rulesSummary,
      codeRequired: lobby.codeRequired,
      endpoint: endpoint,
      timestampMs: (now ?? DateTime.now()).millisecondsSinceEpoch,
    );
    return unsigned._withSig(await host.sign(unsigned.signingBytes));
  }

  TableListing _withSig(String sig) => TableListing(
    tableId: tableId,
    hostKey: hostKey,
    hostName: hostName,
    seats: seats,
    started: started,
    rulesSummary: rulesSummary,
    codeRequired: codeRequired,
    endpoint: endpoint,
    timestampMs: timestampMs,
    protocolVersion: protocolVersion,
    signature: sig,
  );

  /// True only when [signature] is the host key's signature over this
  /// exact listing.
  Future<bool> verify() => spadesVerify(signingBytes, signature, hostKey);

  /// Parses a listing; null when anything is missing or malformed. Does
  /// NOT check the signature (call [verify]).
  static TableListing? tryParse(Object? raw) {
    try {
      final m = (raw is String ? jsonDecode(raw) : raw) as Map<String, dynamic>;
      final seats = (m['seats'] as List).cast<String>();
      final endpoint = SpadesEndpoint.fromJson(m['endpoint']);
      if (!isSpadesHex(m['table'], 32) ||
          !isSpadesHex(m['host_key'], 64) ||
          !isSpadesHex(m['sig'], 128) ||
          seats.length != 4 ||
          seats.any((s) => !const {'open', 'human', 'bot'}.contains(s)) ||
          endpoint == null) {
        return null;
      }
      return TableListing(
        protocolVersion: m['proto'] as int,
        tableId: m['table'] as String,
        hostKey: m['host_key'] as String,
        hostName: m['host_name'] as String,
        seats: List.unmodifiable(seats),
        started: m['started'] as bool,
        rulesSummary: m['rules'] as String,
        codeRequired: m['code_required'] as bool,
        endpoint: endpoint,
        timestampMs: m['ts'] as int,
        signature: m['sig'] as String,
      );
    } catch (_) {
      return null;
    }
  }
}

/// What the host's QR code carries: enough to connect with the host key
/// pinned. `{v, proto, table, host_key, endpoint, code}`.
class SpadesPairing {
  const SpadesPairing({
    required this.tableId,
    required this.hostKey,
    required this.endpoint,
    required this.code,
    this.protocolVersion = spadesProtocolVersion,
  });

  static const int payloadVersion = 1;

  final String tableId;
  final String hostKey;
  final SpadesEndpoint endpoint;
  final String code;
  final int protocolVersion;

  String toQrString() => jsonEncode({
    'v': payloadVersion,
    'proto': protocolVersion,
    'table': tableId,
    'host_key': hostKey,
    'endpoint': endpoint.toJson(),
    'code': code,
  });

  static SpadesPairing? tryParse(String raw) {
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      final endpoint = SpadesEndpoint.fromJson(m['endpoint']);
      final code = m['code'];
      if (m['v'] != payloadVersion ||
          m['proto'] is! int ||
          !isSpadesHex(m['table'], 32) ||
          !isSpadesHex(m['host_key'], 64) ||
          endpoint == null ||
          code is! String ||
          code.length != 6) {
        return null;
      }
      return SpadesPairing(
        tableId: m['table'] as String,
        hostKey: m['host_key'] as String,
        endpoint: endpoint,
        code: code,
        protocolVersion: m['proto'] as int,
      );
    } catch (_) {
      return null;
    }
  }
}
