/// The host side of a Spades table: host-authoritative.
///
/// One phone hosts. It owns the only real [SpadesSession] (the deal, every
/// hand, the move log). Guests send intents (bid n, play a card); the host
/// checks each with the engine and, after every change, sends every seat its
/// own [SpadesTableState] (public facts plus that seat's hand only). The deal
/// seed and the move log stay on the host until the game is over.
///
/// Seats 0-3, partners 0 & 2 vs 1 & 3. Up to three guests join; when the
/// host starts, every open seat gets a [HeuristicBot], so 1 human + 3 bots,
/// 1v1, 2v2 or four humans all work. In the lobby the host can move anyone
/// to an open seat ([moveSeat]) and guests can ask to move ([SpadesMsg.seat])
/// which is how partners are chosen.
///
/// A guest that drops mid-game keeps its seat for [rejoinGrace]; then a bot
/// stands in. Rejoining with the same key (any time before the game ends)
/// gives the seat back. If the host goes, the game ends for everyone with
/// [spadesHostLeftText] (no host migration in v1).
///
/// Table talk: seats and spectators send chat lines and emoji reactions;
/// the host cleans them, rate-limits each sender and relays the same line to
/// every seat AND every spectator (no private path, by design).
///
/// Spectators ([SpadesMsg.watch]) watch from a Plaza screen: they take no
/// seat, can't join the game from there, and only ever get the public
/// projection ([SpadesTableState.forSpectator]): never a hand, and not the
/// deal record after game over either.
///
/// The deal seed is a fresh secure random number per table. Guests trust
/// the host's shuffle during play; the seed and the full move log are sent
/// only after game over so anyone can replay and check the whole game.
library spades_net_host;

import 'dart:async';
import 'dart:math' as math;

import '../bot.dart';
import '../cards.dart';
import '../game.dart';
import '../rules.dart';
import '../session.dart';
import 'client.dart';
import 'identity.dart';
import 'lobby.dart';
import 'protocol.dart';
import 'table_state.dart';
import 'table_talk.dart';
import 'transport.dart';

class SpadesTableHost {
  SpadesTableHost({
    required this.identity,
    required this.transport,
    this.rules = SpadesRules.standard,
    int hostSeat = 0,
    this.codeRequired = false,
    this.rejoinGrace = const Duration(seconds: 30),
    this.joinTimeout = const Duration(seconds: 15),
    this.botDelay = const Duration(milliseconds: 600),
    this.trickPause = const Duration(milliseconds: 1200),
    this.handPause = const Duration(seconds: 4),
    this.turnTimeout,
    this.seed,
    this.firstDealer,
    SpadesBot? bot,
    this.maxSpectators = spadesMaxSpectators,
    SpadesRateLimiter? chatLimit,
    SpadesRateLimiter? reactLimit,
    int Function()? clock,
  }) : bot = bot ?? const HeuristicBot(),
       _now = clock ?? (() => DateTime.now().millisecondsSinceEpoch),
       chatLimit =
           chatLimit ??
           SpadesRateLimiter(
             burst: spadesChatBurst,
             refill: spadesChatRefill,
             now: clock,
           ),
       reactLimit =
           reactLimit ??
           SpadesRateLimiter(
             burst: spadesReactBurst,
             refill: spadesReactRefill,
             now: clock,
           ),
       tableId = randomSpadesHex(16) {
    _seats = [
      for (var i = 0; i < 4; i++)
        i == hostSeat
            ? SpadesSeat(
                index: i,
                kind: SpadesSeatKind.human,
                key: identity.pubkeyHex,
                name: identity.name,
                connected: true,
                isHost: true,
              )
            : SpadesSeat.openSeat(i),
    ];
    _local = _HostSeatClient(this);
  }

  final SpadesIdentity identity;
  final SpadesTransport transport;
  final SpadesRules rules;

  /// A private table: guests must type the code. An open table (the
  /// default) lets anyone who sees the listing join; a code typed wrong is
  /// still refused.
  final bool codeRequired;
  final Duration rejoinGrace;
  final Duration joinTimeout;
  final Duration botDelay;
  final Duration trickPause;
  final Duration handPause;

  /// Optional turn timer, off by default: a connected human who doesn't act
  /// in time gets one move made by the bot.
  final Duration? turnTimeout;

  /// Fixed deal for tests; null = a fresh secure random seed.
  final int? seed;
  final int? firstDealer;
  final SpadesBot bot;

  /// Most spectators at once.
  final int maxSpectators;

  /// Per-sender limits for chat lines and for reactions.
  final SpadesRateLimiter chatLimit;
  final SpadesRateLimiter reactLimit;
  final int Function() _now;

  final String tableId;
  String get code => spadesTableCode(tableId);

  late List<SpadesSeat> _seats;
  late final _HostSeatClient _local;
  SpadesListener? _listener;
  SpadesSession? _session;
  final Map<String, SpadesLink> _links = {}; // seated key -> link
  final Map<String, Timer> _graceTimers = {};
  final Map<String, _Watcher> _watchers = {}; // spectator key -> link
  final List<SpadesTalkLine> _talk = [];
  final _talkOut = StreamController<SpadesTalkLine>.broadcast();
  int _talkN = 0;
  final _changes = StreamController<void>.broadcast();
  Timer? _pump;
  Timer? _turnTimer;
  int _seq = 0;
  bool _closed = false;
  String? _endedReason;
  String? _localError;

  /// The host phone's own seat, for the table screen.
  SpadesTableClient get local => _local;

  SpadesEndpoint? get endpoint => _listener?.endpoint;
  bool get started => _session != null;
  bool get isClosed => _closed;

  /// The live game (host only; tests read it to check projections).
  SpadesSession? get session => _session;
  Stream<void> get changes => _changes.stream;

  /// Recent table talk, oldest first.
  List<SpadesTalkLine> get talk => List.unmodifiable(_talk);

  /// Each relayed line as it goes out.
  Stream<SpadesTalkLine> get talkLines => _talkOut.stream;

  /// How many phones are watching from a Plaza screen.
  int get spectatorCount => _watchers.length;

  SpadesLobby get lobby => SpadesLobby(
    tableId: tableId,
    hostKey: identity.pubkeyHex,
    hostName: identity.name,
    seats: List.unmodifiable(_seats),
    started: started,
    rulesSummary: spadesRulesSummary(rules),
    codeRequired: codeRequired,
  );

  SpadesPairing? get pairing => endpoint == null
      ? null
      : SpadesPairing(
          tableId: tableId,
          hostKey: identity.pubkeyHex,
          endpoint: endpoint!,
          code: code,
        );

  /// The signed listing for discovery (null until [open]).
  Future<TableListing?> listing() async => endpoint == null
      ? null
      : TableListing.sign(host: identity, lobby: lobby, endpoint: endpoint!);

  /// Starts accepting guests.
  Future<void> open() async {
    final l = await transport.listen();
    _listener = l;
    l.events.listen(_onEvent);
    _changed();
  }

  // ---- Lobby ---------------------------------------------------------------

  /// Moves whoever sits at [from] to the open seat [to] (lobby only).
  bool moveSeat(int from, int to) {
    if (started || _closed || from == to) return false;
    if (from < 0 || from > 3 || to < 0 || to > 3) return false;
    if (!_seats[to].isOpen || _seats[from].isOpen) return false;
    final s = _seats[from];
    _seats[to] = SpadesSeat(
      index: to,
      kind: s.kind,
      key: s.key,
      name: s.name,
      connected: s.connected,
      isHost: s.isHost,
    );
    _seats[from] = SpadesSeat.openSeat(from);
    _broadcastLobby();
    return true;
  }

  /// Starts the game: open seats get bots.
  void start() {
    if (started || _closed) return;
    for (var i = 0; i < 4; i++) {
      if (_seats[i].isOpen) {
        _seats[i] = SpadesSeat(index: i, kind: SpadesSeatKind.bot, name: 'Bot');
      }
    }
    final r = math.Random.secure();
    _session = SpadesSession(
      seed: seed ?? r.nextInt(1 << 32),
      firstDealer: firstDealer ?? r.nextInt(4),
      rules: rules,
      bots: List.filled(4, bot),
    );
    _broadcastLobby();
    _afterMove();
  }

  // ---- Connections -----------------------------------------------------

  void _onEvent(SpadesConnectionEvent e) {
    switch (e) {
      case SpadesPeerConnected(:final link):
        _onLink(link);
      case SpadesPeerDisconnected(:final link):
        _onDrop(link);
    }
  }

  void _onLink(SpadesLink link) {
    var joined = false;
    var watching = false;
    final timer = Timer(joinTimeout, () {
      if (!joined) link.close();
    });
    link.frames.listen((raw) {
      final m = SpadesMsg.tryDecode(raw);
      if (m == null || _closed) return;
      if (!joined) {
        if (m.type == SpadesMsg.join) {
          joined = _admit(link, m);
        } else if (m.type == SpadesMsg.watch) {
          joined = watching = _admitWatcher(link, m);
        } else {
          return;
        }
        timer.cancel();
        return;
      }
      if (watching) {
        _onWatcherIntent(link, m);
      } else {
        _onIntent(link, m);
      }
    });
  }

  /// A phone walks up to watch from a Plaza screen: no seat, public view
  /// only, table talk both ways.
  bool _admitWatcher(SpadesLink link, SpadesMsg m) {
    final key = link.peerKey;
    final d = m.data;
    final code = d['code'];
    if (d['table'] != null && d['table'] != tableId) {
      _reject(link, 'That table is no longer open.');
      return false;
    }
    if (code is String && code.isNotEmpty && code != this.code) {
      _reject(link, 'Wrong table code.');
      return false;
    }
    if (codeRequired && (code is! String || code.isEmpty)) {
      _reject(link, 'This table needs its 6-digit code.');
      return false;
    }
    if (key == identity.pubkeyHex) {
      _reject(link, 'That is the host phone.');
      return false;
    }
    if (lobby.seatOf(key) != null) {
      _reject(link, 'You have a seat at this table.');
      return false;
    }
    final old = _watchers[key];
    if (old == null && _watchers.length >= maxSpectators) {
      _reject(link, 'This table has as many watchers as it takes.');
      return false;
    }
    if (old != null && old.link != link) unawaited(old.link.close());
    final rawName = d['name'];
    final name =
        (rawName is String ? spadesCleanName(rawName) : null) ??
        'Halo ${shortKey(key)}';
    _watchers[key] = _Watcher(link, name);
    link.send(
      SpadesMsg(SpadesMsg.watching, {
        'lobby': lobby.toJson(),
        'history': [for (final l in _talk) l.toJson()],
        'feat': spadesFeatures,
      }).encode(),
    );
    final s = _session;
    if (s != null) {
      link.send(
        SpadesMsg(SpadesMsg.view, {
          'state': SpadesTableState.forSpectator(s.game, seq: _seq).toJson(),
        }).encode(),
      );
    }
    _changed();
    return true;
  }

  void _onWatcherIntent(SpadesLink link, SpadesMsg m) {
    final key = link.peerKey;
    final w = _watchers[key];
    if (w == null || w.link != link) return;
    switch (m.type) {
      case SpadesMsg.chat:
      case SpadesMsg.react:
        final err = _relay(
          key,
          null,
          w.name,
          m.type == SpadesMsg.chat ? SpadesTalkKind.chat : SpadesTalkKind.react,
          m.data[m.type == SpadesMsg.chat ? 'text' : 'emoji'],
        );
        if (err != null) _nack(link, err, m);
      case SpadesMsg.leave:
        _watchers.remove(key);
        _changed();
        unawaited(link.close());
      default:
        // Watching is read-only: no bids, plays or seats from a screen.
        _nack(link, 'Spectators can watch and chat, not play.', m);
    }
  }

  /// Cleans, rate-limits and relays one line of table talk to every seat
  /// and every spectator. Null on success, else the reason it was refused.
  String? _relay(
    String key,
    int? seat,
    String name,
    SpadesTalkKind kind,
    Object? raw,
  ) {
    if (_closed) return 'The table is closed.';
    final text = raw is! String
        ? null
        : kind == SpadesTalkKind.chat
        ? spadesCleanChat(raw)
        : spadesCleanEmoji(raw);
    if (text == null) {
      return kind == SpadesTalkKind.chat
          ? 'Nothing to send.'
          : 'That is not an emoji.';
    }
    final limit = kind == SpadesTalkKind.chat ? chatLimit : reactLimit;
    if (!limit.allow(key)) return 'Slow down a little.';
    final line = SpadesTalkLine(
      n: ++_talkN,
      kind: kind,
      seat: seat,
      name: name,
      text: text,
      atMs: _now(),
    );
    spadesAddTalk(_talk, line);
    _sendAll(
      SpadesMsg(SpadesMsg.talk, {'line': line.toJson()}),
      spectators: true,
    );
    if (!_talkOut.isClosed) _talkOut.add(line);
    _changed();
    return null;
  }

  void _reject(SpadesLink link, String reason) {
    link.send(SpadesMsg(SpadesMsg.reject, {'reason': reason}).encode());
    Timer(const Duration(milliseconds: 200), link.close);
  }

  bool _admit(SpadesLink link, SpadesMsg m) {
    final key = link.peerKey;
    final d = m.data;
    final code = d['code'];
    if (d['table'] != null && d['table'] != tableId) {
      _reject(link, 'That table is no longer open.');
      return false;
    }
    if (code is String && code.isNotEmpty && code != this.code) {
      _reject(link, 'Wrong table code.');
      return false;
    }
    if (codeRequired && (code is! String || code.isEmpty)) {
      _reject(link, 'This table needs its 6-digit code.');
      return false;
    }
    if (key == identity.pubkeyHex) {
      _reject(link, 'That is the host phone.');
      return false;
    }
    // Taking a seat ends watching from a screen on any other link.
    final watched = _watchers.remove(key);
    if (watched != null && watched.link != link) {
      unawaited(watched.link.close());
    }
    final rawName = d['name'];
    final name = rawName is String && rawName.trim().isNotEmpty
        ? rawName.trim().substring(0, math.min(rawName.trim().length, 24))
        : 'Player ${shortKey(key)}';

    var seat = lobby.seatOf(key);
    if (seat != null) {
      // Same key: a rejoin (mid-game) or a reconnect (lobby).
      _graceTimers.remove(key)?.cancel();
      final old = _links[key];
      if (old != null && old != link) unawaited(old.close());
      _seats[seat] = _seats[seat].copyWith(connected: true, botStandIn: false);
    } else {
      if (started) {
        _reject(link, 'That game has already started.');
        return false;
      }
      final want = d['seat'];
      if (want is int && want >= 0 && want < 4 && _seats[want].isOpen) {
        seat = want;
      } else {
        final open = _seats.where((s) => s.isOpen);
        if (open.isEmpty) {
          _reject(link, 'The table is full.');
          return false;
        }
        seat = open.first.index;
      }
      _seats[seat] = SpadesSeat(
        index: seat,
        kind: SpadesSeatKind.human,
        key: key,
        name: name,
        connected: true,
      );
    }
    _links[key] = link;
    link.send(
      SpadesMsg(SpadesMsg.welcome, {
        'seat': seat,
        'lobby': lobby.toJson(),
        'history': [for (final l in _talk) l.toJson()],
        'feat': spadesFeatures,
      }).encode(),
    );
    _broadcastLobby();
    if (started) _afterMove();
    return true;
  }

  void _onDrop(SpadesLink link) {
    final key = link.peerKey;
    if (_watchers[key]?.link == link) {
      _watchers.remove(key);
      _changed();
      return;
    }
    if (_links[key] != link || _closed) return;
    _links.remove(key);
    final seat = lobby.seatOf(key);
    if (seat == null) return;
    if (!started) {
      _seats[seat] = SpadesSeat.openSeat(seat);
      _broadcastLobby();
      return;
    }
    if (_session!.phase == SpadesPhase.gameOver) return;
    _seats[seat] = _seats[seat].copyWith(connected: false);
    _graceTimers[key]?.cancel();
    _graceTimers[key] = Timer(rejoinGrace, () => _standIn(key));
    _broadcastLobby();
  }

  void _standIn(String key) {
    _graceTimers.remove(key);
    final seat = lobby.seatOf(key);
    if (seat == null || _closed || _seats[seat].connected) return;
    _seats[seat] = _seats[seat].copyWith(botStandIn: true);
    _broadcastLobby();
    _afterMove();
  }

  void _onIntent(SpadesLink link, SpadesMsg m) {
    final key = link.peerKey;
    if (_links[key] != link) return;
    final seat = lobby.seatOf(key);
    if (seat == null) return;
    switch (m.type) {
      case SpadesMsg.seat:
        final to = m.data['seat'];
        if (to is! int || !moveSeat(seat, to)) {
          _nack(link, 'That seat is not open.', m);
        }
      case SpadesMsg.bid:
        final n = m.data['n'];
        final err = n is int ? _tryBid(seat, n) : 'Bad bid.';
        if (err != null) _nack(link, err, m);
      case SpadesMsg.play:
        final raw = m.data['card'];
        Card? card;
        try {
          card = raw is String ? Card.parse(raw) : null;
        } catch (_) {}
        final err = card == null ? 'Bad card.' : _tryPlay(seat, card);
        if (err != null) _nack(link, err, m);
      case SpadesMsg.leave:
        if (!started) {
          _links.remove(key);
          _seats[seat] = SpadesSeat.openSeat(seat);
          _broadcastLobby();
        } else {
          _links.remove(key);
          _seats[seat] = _seats[seat].copyWith(
            connected: false,
            botStandIn: true,
          );
          _broadcastLobby();
          _afterMove();
        }
        unawaited(link.close());
      case SpadesMsg.chat:
      case SpadesMsg.react:
        final chat = m.type == SpadesMsg.chat;
        final err = _relay(
          key,
          seat,
          _seats[seat].name.isEmpty ? 'Seat ${seat + 1}' : _seats[seat].name,
          chat ? SpadesTalkKind.chat : SpadesTalkKind.react,
          m.data[chat ? 'text' : 'emoji'],
        );
        if (err != null) _nack(link, err, m);
    }
  }

  void _nack(SpadesLink link, String reason, SpadesMsg m) => link.send(
    SpadesMsg(SpadesMsg.nack, {
      'reason': reason,
      if (m.data['id'] != null) 'id': m.data['id'],
    }).encode(),
  );

  // ---- Moves -----------------------------------------------------------

  /// Null on success, else the reason (an illegal or out-of-turn move).
  String? _tryBid(int seat, int n) {
    final s = _session;
    if (s == null) return 'The game has not started.';
    if (_seats[seat].botControlled) return 'A bot is playing that seat.';
    try {
      s.bid(seat, n);
    } on SpadesIllegalMove catch (e) {
      return e.message;
    }
    _afterMove();
    return null;
  }

  String? _tryPlay(int seat, Card card) {
    final s = _session;
    if (s == null) return 'The game has not started.';
    if (_seats[seat].botControlled) return 'A bot is playing that seat.';
    Trick? done;
    try {
      done = s.play(seat, card);
    } on SpadesIllegalMove catch (e) {
      return e.message;
    }
    _afterMove(trickDone: done != null);
    return null;
  }

  void _botMove(int seat) {
    final s = _session!;
    final view = SpadesBotView.of(s.game, seat);
    if (s.phase == SpadesPhase.bidding) {
      s.bid(seat, bot.chooseBid(view));
      _afterMove();
    } else {
      final done = s.play(seat, bot.choosePlay(view));
      _afterMove(trickDone: done != null);
    }
  }

  /// After any change: tell everyone, then schedule whatever comes next
  /// (a bot move, the next hand, or the end).
  void _afterMove({bool trickDone = false}) {
    if (_closed) return;
    _localError = null;
    _seq++;
    _broadcastState();
    _pump?.cancel();
    _turnTimer?.cancel();
    final s = _session;
    if (s == null) return;
    switch (s.phase) {
      case SpadesPhase.gameOver:
        _finish();
      case SpadesPhase.handOver:
        _pump = Timer(handPause, () {
          if (_closed || s.phase != SpadesPhase.handOver) return;
          s.nextHand();
          _afterMove();
        });
      case SpadesPhase.bidding:
      case SpadesPhase.playing:
        final turn = s.game.currentTurn!;
        final seat = _seats[turn];
        if (seat.botControlled) {
          final wait = trickDone && trickPause > botDelay
              ? trickPause
              : botDelay;
          _pump = Timer(wait, () {
            if (_closed ||
                s.game.currentTurn != turn ||
                !_seats[turn].botControlled)
              return;
            _botMove(turn);
          });
        } else if (turnTimeout != null && seat.connected) {
          final seq = _seq;
          _turnTimer = Timer(turnTimeout!, () {
            if (_closed || _seq != seq || s.game.currentTurn != turn) return;
            _botMove(turn);
          });
        }
    }
  }

  void _finish() {
    final s = _session!;
    final winners = s.game.winningTeam == 0 ? 'Seats 1 & 3' : 'Seats 2 & 4';
    _endedReason =
        'Game over: $winners win, ${s.game.scores[0]} to ${s.game.scores[1]}.';
    // Only now does the seed + move log leave the host, so anyone can
    // replay and check the whole game.
    _sendAll(
      SpadesMsg(SpadesMsg.end, {
        'reason': _endedReason,
        'over': true,
        'record': s.encode(),
        'rules': rulesToJson(s.rules),
      }),
    );
    // Spectators get the result but never the deal record (it would show
    // every hand that was dealt).
    _sendSpectators(
      SpadesMsg(SpadesMsg.end, {'reason': _endedReason, 'over': true}),
    );
    for (final t in _graceTimers.values) {
      t.cancel();
    }
    _graceTimers.clear();
    _changed();
  }

  // ---- Broadcasting ------------------------------------------------------

  /// Sends [m] to every seated guest, and with [spectators] to every
  /// spectator too.
  void _sendAll(SpadesMsg m, {bool spectators = false}) {
    final frame = m.encode();
    for (final l in _links.values) {
      l.send(frame);
    }
    if (spectators) {
      for (final w in _watchers.values) {
        w.link.send(frame);
      }
    }
  }

  void _sendSpectators(SpadesMsg m) {
    if (_watchers.isEmpty) return;
    final frame = m.encode();
    for (final w in _watchers.values) {
      w.link.send(frame);
    }
  }

  void _broadcastLobby() {
    _sendAll(
      SpadesMsg(SpadesMsg.lobby, {'lobby': lobby.toJson()}),
      spectators: true,
    );
    _changed();
  }

  void _broadcastState() {
    final s = _session;
    if (s == null) return;
    for (final e in _links.entries) {
      final seat = lobby.seatOf(e.key);
      if (seat == null) continue;
      e.value.send(
        SpadesMsg(SpadesMsg.state, {
          'state': SpadesTableState.forSeat(
            s.game,
            seat,
            seq: _seq,
            hintBot: bot,
          ).toJson(),
        }).encode(),
      );
    }
    // Spectators: one public projection for all of them, never a hand.
    _sendSpectators(
      SpadesMsg(SpadesMsg.view, {
        'state': SpadesTableState.forSpectator(s.game, seq: _seq).toJson(),
      }),
    );
    _changed();
  }

  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }

  /// Closes the table. Guests get [reason] and the game ends for everyone
  /// (no host migration in v1).
  Future<void> close({String reason = spadesHostLeftText}) async {
    if (_closed) return;
    if (_endedReason == null || !(_session?.phase == SpadesPhase.gameOver)) {
      _endedReason = reason;
      _sendAll(
        SpadesMsg(SpadesMsg.end, {'reason': reason, 'over': false}),
        spectators: true,
      );
    }
    _closed = true;
    _pump?.cancel();
    _turnTimer?.cancel();
    for (final t in _graceTimers.values) {
      t.cancel();
    }
    _graceTimers.clear();
    final links = [..._links.values, for (final w in _watchers.values) w.link];
    _links.clear();
    _watchers.clear();
    for (final l in links) {
      await l.close();
    }
    await _listener?.close();
    _changed();
    await _changes.close();
    await _talkOut.close();
  }
}

class _Watcher {
  _Watcher(this.link, this.name);
  final SpadesLink link;
  final String name;
}

/// The host phone's own seat as a [SpadesTableClient].
class _HostSeatClient implements SpadesTableClient {
  _HostSeatClient(this.h);
  final SpadesTableHost h;

  @override
  bool get isHost => true;

  @override
  int get seat => h.lobby.seatOf(h.identity.pubkeyHex) ?? 0;

  @override
  SpadesLobby get lobby => h.lobby;

  @override
  SpadesTableState? get state {
    final s = h._session;
    return s == null
        ? null
        : SpadesTableState.forSeat(s.game, seat, seq: h._seq, hintBot: h.bot);
  }

  @override
  SpadesTableStatus get status =>
      h._closed || h._session?.phase == SpadesPhase.gameOver
      ? SpadesTableStatus.ended
      : h.started
      ? SpadesTableStatus.playing
      : SpadesTableStatus.lobby;

  @override
  String? get endedReason => h._endedReason;

  @override
  String? get lastError => h._localError;

  @override
  Stream<void> get changes => h.changes;

  @override
  void bid(int n) {
    final err = h._tryBid(seat, n);
    if (err != null) {
      h._localError = err;
      h._changed();
    }
  }

  @override
  void play(Card card) {
    final err = h._tryPlay(seat, card);
    if (err != null) {
      h._localError = err;
      h._changed();
    }
  }

  @override
  void requestSeat(int to) => h.moveSeat(seat, to);

  @override
  List<SpadesTalkLine> get talk => h.talk;

  @override
  Stream<SpadesTalkLine> get talkLines => h.talkLines;

  @override
  void say(String text) => _talk(SpadesTalkKind.chat, text);

  @override
  void react(String emoji) => _talk(SpadesTalkKind.react, emoji);

  void _talk(SpadesTalkKind kind, String raw) {
    final err = h._relay(
      h.identity.pubkeyHex,
      seat,
      h.identity.name,
      kind,
      raw,
    );
    if (err != null) {
      h._localError = err;
      h._changed();
    }
  }

  @override
  Future<void> leave() => h.close();
}
