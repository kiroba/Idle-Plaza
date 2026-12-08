/// Watching a Spades table from a Plaza screen: a spectator, not a seat.
///
/// Ruled design (Dec 7, 2026): spectating happens on the screens in the
/// Plaza. A spectator takes no seat and can't join the game from a screen.
/// The host only ever sends a spectator the public projection
/// ([SpadesTableState.forSpectator]): scores, bids, tricks and the cards
/// already on the table, never anyone's hand (and not the deal record after
/// game over). Table talk is visible both ways, for accountability: a
/// spectator reads the table chat and can post to it.
library spades_net_watcher;

import 'dart:async';

import 'client.dart';
import 'identity.dart';
import 'lobby.dart';
import 'protocol.dart';
import 'table_state.dart';
import 'table_talk.dart';
import 'transport.dart';

class SpadesTableWatcher implements SpadesTalkSource {
  SpadesTableWatcher({
    required this.identity,
    required this.transport,
    required this.endpoint,
    this.expectHostKey,
    this.tableId,
    this.code,
    this.welcomeTimeout = const Duration(seconds: 15),
  });

  final SpadesIdentity identity;
  final SpadesTransport transport;
  final SpadesEndpoint endpoint;

  /// The host key to insist on (from a signed LAN listing).
  final String? expectHostKey;
  final String? tableId;
  final String? code;
  final Duration welcomeTimeout;

  SpadesLink? _link;
  SpadesLobby? _lobby;
  SpadesTableState? _state;
  SpadesTableStatus _status = SpadesTableStatus.lobby;
  String? _endedReason;
  String? _lastError;
  bool _connected = false;
  bool _left = false;
  int _nextId = 1;
  Completer<void>? _welcome;
  final List<SpadesTalkLine> _talk = [];
  final _talkOut = StreamController<SpadesTalkLine>.broadcast();
  final _changes = StreamController<void>.broadcast();

  /// The seats and who sits in them (null until the host lets us watch).
  SpadesLobby? get lobby => _lobby;

  /// The public table (no hands); null until the game starts.
  SpadesTableState? get state => _state;
  SpadesTableStatus get status => _status;
  String? get endedReason => _endedReason;

  /// The host's reason for the last refused message.
  String? get lastError => _lastError;
  bool get connected => _connected;
  Stream<void> get changes => _changes.stream;

  @override
  List<SpadesTalkLine> get talk => List.unmodifiable(_talk);

  @override
  Stream<SpadesTalkLine> get talkLines => _talkOut.stream;

  /// Connects and asks to watch. Throws a [SpadesNetError] with the host's
  /// reason when refused (an older host that can't be watched times out).
  Future<void> watch() async {
    final link = await transport.connect(
      endpoint,
      expectHostKey: expectHostKey,
    );
    final welcome = Completer<void>();
    _welcome = welcome;
    _link = link;
    link.frames.listen(_onFrame, onDone: () => _onClosed(link));
    link.send(
      SpadesMsg(SpadesMsg.watch, {
        if (tableId != null) 'table': tableId,
        'name': identity.name,
        if (code != null && code!.isNotEmpty) 'code': code,
      }).encode(),
    );
    try {
      await welcome.future.timeout(welcomeTimeout);
    } on TimeoutException {
      _link = null;
      await link.close();
      throw const SpadesNetError(
        "That table can't be watched (its app may be older).",
      );
    }
    _connected = true;
    _changed();
  }

  void _onFrame(String raw) {
    final m = SpadesMsg.tryDecode(raw);
    if (m == null) return;
    switch (m.type) {
      case SpadesMsg.watching:
        final l = SpadesLobby.fromJson(m.data['lobby']);
        if (l == null) return;
        _lobby = l;
        if (l.started && _status == SpadesTableStatus.lobby) {
          _status = SpadesTableStatus.playing;
        }
        final h = m.data['history'];
        if (h is List) {
          for (final r in h) {
            final line = SpadesTalkLine.fromJson(r);
            if (line != null) spadesAddTalk(_talk, line);
          }
        }
        final w = _welcome;
        if (w != null && !w.isCompleted) w.complete();
        _changed();
      case SpadesMsg.reject:
        final w = _welcome;
        final reason = '${m.data['reason'] ?? 'The host turned us away.'}';
        if (w != null && !w.isCompleted) {
          w.completeError(SpadesNetError(reason));
        }
      case SpadesMsg.lobby:
        final l = SpadesLobby.fromJson(m.data['lobby']);
        if (l != null) {
          _lobby = l;
          if (l.started && _status == SpadesTableStatus.lobby) {
            _status = SpadesTableStatus.playing;
          }
          _changed();
        }
      case SpadesMsg.view:
        final st = SpadesTableState.fromJson(m.data['state']);
        // Belt and braces: only ever keep a hand-less spectator view.
        if (st != null &&
            st.isSpectatorView &&
            st.hand.isEmpty &&
            (_state == null || st.seq >= _state!.seq)) {
          _state = st;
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
        _lastError = '${m.data['reason'] ?? 'That was refused.'}';
        _changed();
      case SpadesMsg.end:
        _endedReason = '${m.data['reason'] ?? spadesHostLeftText}';
        _status = SpadesTableStatus.ended;
        _changed();
    }
  }

  void _onClosed(SpadesLink link) {
    if (_link != link) return;
    _link = null;
    _connected = false;
    final w = _welcome;
    if (w != null && !w.isCompleted) {
      w.completeError(const SpadesNetError('The host closed the connection.'));
      return;
    }
    if (_status != SpadesTableStatus.ended) {
      _endedReason = _left ? 'You walked away.' : spadesHostLeftText;
      _status = SpadesTableStatus.ended;
    }
    _changed();
  }

  void _send(String type, Map<String, dynamic> data) {
    final link = _link;
    if (link == null) {
      _lastError = 'Not connected to the table.';
      _changed();
      return;
    }
    link.send(SpadesMsg(type, {...data, 'id': _nextId++}).encode());
  }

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

  /// Walks away from the screen.
  Future<void> leave() async {
    if (_left) return;
    _left = true;
    final link = _link;
    _link = null;
    _connected = false;
    if (link != null) {
      link.send(const SpadesMsg(SpadesMsg.leave).encode());
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await link.close();
    }
    if (_status != SpadesTableStatus.ended) {
      _endedReason = 'You walked away.';
      _status = SpadesTableStatus.ended;
    }
    _changed();
  }

  Future<void> dispose() async {
    await leave();
    await _changes.close();
    await _talkOut.close();
  }

  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }
}
