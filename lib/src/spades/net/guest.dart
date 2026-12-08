/// The guest side of a Spades table: one seat at someone else's table.
///
/// A guest never runs the engine. It sends intents (bid, play, move seat,
/// leave) and draws whatever the host says: the lobby, and a
/// [SpadesTableState] that holds only public facts plus this seat's own
/// hand. The deal seed and the move log arrive only after game over, in the
/// `end` frame ([record]), so the result can be replayed and checked.
///
/// If the link to the host breaks, the guest tries to reconnect a few times
/// with the same key (the host keeps the seat for its grace period and then
/// lets a bot stand in until the player is back). If the host can't be
/// reached, the table ends with [spadesHostLeftText]; [rejoin] can still try
/// again by hand while the game is not over.
library spades_net_guest;

import 'dart:async';

import '../cards.dart';
import '../rules.dart';
import '../session.dart';
import 'client.dart';
import 'identity.dart';
import 'lobby.dart';
import 'protocol.dart';
import 'table_state.dart';
import 'table_talk.dart';
import 'transport.dart';

/// The guest's link to the host, for the connection dot.
enum SpadesLinkStatus { connecting, connected, reconnecting, offline }

/// Plain words for a [SpadesLinkStatus] (the dot always has words).
String spadesLinkWords(SpadesLinkStatus s) => switch (s) {
  SpadesLinkStatus.connecting => 'Connecting…',
  SpadesLinkStatus.connected => 'Connected',
  SpadesLinkStatus.reconnecting => 'Reconnecting…',
  SpadesLinkStatus.offline => 'Not connected',
};

class SpadesTableGuest implements SpadesTableClient {
  SpadesTableGuest({
    required this.identity,
    required this.transport,
    required this.endpoint,
    this.expectHostKey,
    this.tableId,
    this.code,
    this.preferredSeat,
    this.reconnectAttempts = 3,
    this.reconnectDelay = const Duration(seconds: 2),
    this.welcomeTimeout = const Duration(seconds: 15),
  });

  final SpadesIdentity identity;
  final SpadesTransport transport;
  final SpadesEndpoint endpoint;

  /// The host key to insist on (from a QR code or a signed LAN listing).
  /// Null for a code + IP join: then the code is all the guest checks, and
  /// that code is NOT a secret (see [spadesTableCode]).
  final String? expectHostKey;
  final String? tableId;

  /// The 6-digit code, when the player typed it or the QR carried it.
  final String? code;
  final int? preferredSeat;

  /// Automatic reconnect tries after the link breaks (0 = none).
  final int reconnectAttempts;
  final Duration reconnectDelay;
  final Duration welcomeTimeout;

  SpadesLink? _link;
  int _seat = -1;
  SpadesLobby? _lobby;
  SpadesTableState? _state;
  SpadesTableStatus _status = SpadesTableStatus.lobby;
  SpadesLinkStatus _linkStatus = SpadesLinkStatus.connecting;
  String? _endedReason;
  String? _lastError;
  String? _record;
  SpadesRules? _recordRules;
  bool _gameOver = false;
  bool _left = false;
  int _nextId = 1;
  Completer<void>? _welcome;
  final _changes = StreamController<void>.broadcast();
  final List<SpadesTalkLine> _talk = [];
  final _talkOut = StreamController<SpadesTalkLine>.broadcast();

  @override
  bool get isHost => false;

  @override
  int get seat => _seat;

  @override
  SpadesLobby get lobby =>
      _lobby ??
      SpadesLobby(
        tableId: tableId ?? '',
        hostKey: expectHostKey ?? '',
        hostName: '',
        seats: [for (var i = 0; i < 4; i++) SpadesSeat.openSeat(i)],
        started: false,
        rulesSummary: '',
      );

  @override
  SpadesTableState? get state => _state;

  @override
  SpadesTableStatus get status => _status;

  SpadesLinkStatus get linkStatus => _linkStatus;

  @override
  String? get endedReason => _endedReason;

  @override
  String? get lastError => _lastError;

  @override
  Stream<void> get changes => _changes.stream;

  @override
  List<SpadesTalkLine> get talk => List.unmodifiable(_talk);

  @override
  Stream<SpadesTalkLine> get talkLines => _talkOut.stream;

  /// The finished game as `SpadesSession.encode()` text (deal seed + every
  /// move). Only ever set after game over.
  String? get record => _record;

  /// Whether the game reached game over.
  bool get gameOver => _gameOver;

  /// Whether [rejoin] can be tried (the table ended without a game over and
  /// the player did not leave on purpose).
  bool get canRejoin => !_gameOver && !_left && _link == null;

  /// Rebuilds the finished game from [record] by replay, so anyone can
  /// check the deal and every move. Null before game over or if the record
  /// does not replay cleanly.
  SpadesSession? replayRecord() => _record == null
      ? null
      : SpadesSession.decode(
          _record,
          rules: _recordRules ?? SpadesRules.standard,
        );

  /// Connects, asks for a seat and waits for the host's welcome. Throws a
  /// [SpadesNetError] with the host's reason when not admitted.
  Future<void> join() async {
    _linkStatus = SpadesLinkStatus.connecting;
    _changed();
    await _connectOnce();
  }

  /// Tries to take this player's seat back after the table ended without a
  /// game over (the host keeps the seat for this key until game over).
  Future<void> rejoin() async {
    if (!canRejoin) return;
    _linkStatus = SpadesLinkStatus.reconnecting;
    _changed();
    await _connectOnce();
    _endedReason = null;
    _status = _state == null
        ? SpadesTableStatus.lobby
        : SpadesTableStatus.playing;
    _changed();
  }

  Future<void> _connectOnce() async {
    final link = await transport.connect(
      endpoint,
      expectHostKey: expectHostKey,
    );
    final welcome = Completer<void>();
    _welcome = welcome;
    _link = link;
    link.frames.listen(_onFrame, onDone: () => _onClosed(link));
    link.send(
      SpadesMsg(SpadesMsg.join, {
        if (tableId != null) 'table': tableId,
        'name': identity.name,
        if (code != null && code!.isNotEmpty) 'code': code,
        if (preferredSeat != null) 'seat': preferredSeat,
      }).encode(),
    );
    try {
      await welcome.future.timeout(welcomeTimeout);
    } on TimeoutException {
      _link = null;
      await link.close();
      throw const SpadesNetError('The host did not seat us in time.');
    }
    _linkStatus = SpadesLinkStatus.connected;
    _changed();
  }

  void _onFrame(String raw) {
    final m = SpadesMsg.tryDecode(raw);
    if (m == null) return;
    switch (m.type) {
      case SpadesMsg.welcome:
        final s = m.data['seat'];
        final l = SpadesLobby.fromJson(m.data['lobby']);
        if (s is int && l != null) {
          _seat = s;
          _lobby = l;
          _takeHistory(m.data['history']);
          if (l.started && _status == SpadesTableStatus.lobby) {
            _status = SpadesTableStatus.playing;
          }
          final w = _welcome;
          if (w != null && !w.isCompleted) w.complete();
          _changed();
        }
      case SpadesMsg.reject:
        final w = _welcome;
        final reason = '${m.data['reason'] ?? 'The host turned us away.'}';
        if (w != null && !w.isCompleted)
          w.completeError(SpadesNetError(reason));
      case SpadesMsg.lobby:
        final l = SpadesLobby.fromJson(m.data['lobby']);
        if (l != null) {
          _lobby = l;
          final mine = l.seatOf(identity.pubkeyHex);
          if (mine != null) _seat = mine;
          if (l.started && _status == SpadesTableStatus.lobby) {
            _status = SpadesTableStatus.playing;
          }
          _changed();
        }
      case SpadesMsg.state:
        final st = SpadesTableState.fromJson(m.data['state']);
        if (st != null && (_state == null || st.seq >= _state!.seq)) {
          _state = st;
          _seat = st.seat;
          _lastError = null;
          if (_status == SpadesTableStatus.lobby) {
            _status = SpadesTableStatus.playing;
          }
          _changed();
        }
      case SpadesMsg.talk:
        final line = SpadesTalkLine.fromJson(m.data['line']);
        if (line != null) {
          final dup = _talk.any((l) => l.n == line.n);
          spadesAddTalk(_talk, line);
          if (!dup && !_talkOut.isClosed) _talkOut.add(line);
          _changed();
        }
      case SpadesMsg.nack:
        _lastError = '${m.data['reason'] ?? 'That move was refused.'}';
        _changed();
      case SpadesMsg.end:
        final over = m.data['over'] == true;
        _endedReason = '${m.data['reason'] ?? spadesHostLeftText}';
        _status = SpadesTableStatus.ended;
        if (over) {
          _gameOver = true;
          final rec = m.data['record'];
          if (rec is String) _record = rec;
          final r = m.data['rules'];
          if (r is Map<String, dynamic>) {
            try {
              _recordRules = rulesFromJson(r);
            } catch (_) {}
          }
        }
        _changed();
    }
  }

  void _takeHistory(Object? raw) {
    if (raw is! List) return;
    for (final r in raw) {
      final line = SpadesTalkLine.fromJson(r);
      if (line != null) spadesAddTalk(_talk, line);
    }
  }

  Future<void> _onClosed(SpadesLink link) async {
    if (_link != link) return;
    _link = null;
    final w = _welcome;
    if (w != null && !w.isCompleted) {
      w.completeError(const SpadesNetError('The host closed the connection.'));
      return;
    }
    if (_left || _gameOver || _status == SpadesTableStatus.ended) {
      _linkStatus = SpadesLinkStatus.offline;
      _changed();
      return;
    }
    _linkStatus = SpadesLinkStatus.reconnecting;
    _changed();
    for (var i = 0; i < reconnectAttempts; i++) {
      await Future<void>.delayed(reconnectDelay);
      if (_left || _changes.isClosed) return;
      try {
        await _connectOnce();
        return;
      } catch (_) {
        _link = null;
      }
    }
    _linkStatus = SpadesLinkStatus.offline;
    if (!_gameOver) {
      _endedReason = spadesHostLeftText;
      _status = SpadesTableStatus.ended;
    }
    _changed();
  }

  void _send(String type, Map<String, dynamic> data) {
    final link = _link;
    if (link == null) {
      _lastError = 'Not connected to the host.';
      _changed();
      return;
    }
    link.send(SpadesMsg(type, {...data, 'id': _nextId++}).encode());
  }

  @override
  void bid(int n) => _send(SpadesMsg.bid, {'n': n});

  @override
  void play(Card card) => _send(SpadesMsg.play, {'card': card.code});

  @override
  void requestSeat(int seat) => _send(SpadesMsg.seat, {'seat': seat});

  @override
  void say(String text) {
    final t = spadesCleanChat(text);
    if (t != null) _send(SpadesMsg.chat, {'text': t});
  }

  @override
  void react(String emoji) {
    final e = spadesCleanEmoji(emoji);
    if (e != null) _send(SpadesMsg.react, {'emoji': e});
  }

  @override
  Future<void> leave() async {
    if (_left) return;
    _left = true;
    final link = _link;
    _link = null;
    if (link != null) {
      link.send(const SpadesMsg(SpadesMsg.leave).encode());
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await link.close();
    }
    if (_status != SpadesTableStatus.ended) {
      _endedReason = 'You left the table.';
      _status = SpadesTableStatus.ended;
    }
    _linkStatus = SpadesLinkStatus.offline;
    _changed();
  }

  /// Leaves and releases everything (the screen closing).
  Future<void> dispose() async {
    await leave();
    await _changes.close();
    await _talkOut.close();
  }

  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }
}
