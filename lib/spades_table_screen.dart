import 'dart:async';

import 'package:flutter/material.dart';

import 'spades_table_talk_ui.dart';
import 'src/idle_store.dart';
import 'src/multicast_lock.dart';
import 'src/spades/net/client.dart';
import 'src/spades/net/guest.dart';
import 'src/spades/net/lan_discovery.dart';
import 'src/spades/net/lobby.dart';
import 'src/spades/net/table_state.dart';
import 'src/spades/net/table_talk.dart';
import 'src/spades/net/watcher.dart';
import 'src/spades/spades.dart' as sp;

/// ============================================================================
/// SPADES LOUNGE — the table screen (Arcade cabinet 04)
/// ============================================================================
/// Partnership Spades. Two ways in, one screen:
///
/// * Against bots (the default): you sit at the bottom (seat 0), your bot
///   partner at the top, the two bot opponents left (West) and right
///   (East). This screen runs the pure Dart engine in lib/src/spades/ (see
///   docs/SPADES.md) and saves the game on this phone after every move
///   (seed + move list, replayed on open).
/// * At an online table on the same Wi-Fi ([SpadesTableScreen.online]):
///   the host phone runs the game; this screen only draws the state the
///   host sends for this seat and sends taps back as intents. You are
///   always drawn at the bottom and your partner at the top. Nothing is
///   saved; a connection dot with words says how the link is.
/// * Watching from a Plaza screen ([SpadesTableScreen.watch]): read-only.
///   Seat 1 is drawn at the bottom, no hand is ever shown (the host never
///   sends one to a screen), and there is no way to sit down from here.
///
/// Approved layout (Dec 7, 2026 sketch): the score bar on top (Us vs Them,
/// bags, hand number, race to 500, Cabinet 04), West / Partner / East
/// around the trick in the middle, your hand below it, and the chat box
/// under the table ("Chat — visible to players + spectators") with the
/// Emoji button (full picker; a tapped emoji lands as a reaction at the
/// table) and Send.
///
/// Like every Idle Plaza screen it has no MaterialApp of its own: the Arcade
/// pushes it as a route.
/// ============================================================================

/// Idle Plaza's key-value store as the Spades save slot.
class IdleStoreSpadesSlot implements sp.SpadesSaveSlot {
  IdleStoreSpadesSlot([IdleStore? store]) : _store = store ?? IdleStore();

  static const String key = 'spades.game';

  final IdleStore _store;
  Future<void>? _opening;

  bool get isPersistent => _store.isPersistent;

  Future<void> _open() => _opening ??= _store.open();

  @override
  Future<String?> read() async {
    await _open();
    return _store.read(key);
  }

  @override
  Future<void> write(String value) async {
    await _open();
    await _store.write(key, value);
  }

  @override
  Future<void> clear() => write('');
}

class SpadesTableScreen extends StatefulWidget {
  /// Where the game in progress is kept. Defaults to Idle Plaza's store on
  /// this phone; tests pass a [sp.MemorySpadesSaveSlot].
  final sp.SpadesSaveSlot? saveSlot;

  /// Start a new game with this deal instead of resuming the saved one
  /// (tests). Normal play leaves it null: a fresh random seed every game.
  final int? seed;

  /// First dealer when [seed] is set. 3 makes you bid and lead first.
  final int firstDealer;

  /// How long each bot takes to act, so play is readable.
  final Duration botDelay;

  /// How long a finished trick stays on the table before it is cleared.
  final Duration trickPause;

  /// An online table seat (host or guest). Null for a game against bots.
  final SpadesTableClient? online;

  /// Watching from a Plaza screen (read-only). Null otherwise.
  final SpadesTableWatcher? watcher;

  /// The host phone's LAN listing, kept announcing during play so Plaza
  /// screens on the same Wi-Fi can find the live game. Stopped when this
  /// screen closes.
  final SpadesLanAnnouncer? announcer;

  const SpadesTableScreen({
    super.key,
    this.saveSlot,
    this.seed,
    this.firstDealer = 0,
    this.botDelay = const Duration(milliseconds: 600),
    this.trickPause = const Duration(milliseconds: 1100),
  }) : online = null,
       watcher = null,
       announcer = null;

  /// The table for one seat at an online game.
  const SpadesTableScreen.online({
    super.key,
    required SpadesTableClient this.online,
    this.announcer,
    this.trickPause = const Duration(milliseconds: 1100),
  }) : saveSlot = null,
       watcher = null,
       seed = null,
       firstDealer = 0,
       botDelay = const Duration(milliseconds: 600);

  /// Watching a live table from a Plaza screen: read-only, no hands.
  const SpadesTableScreen.watch({
    super.key,
    required SpadesTableWatcher this.watcher,
    this.trickPause = const Duration(milliseconds: 1100),
  }) : saveSlot = null,
       online = null,
       announcer = null,
       seed = null,
       firstDealer = 0,
       botDelay = const Duration(milliseconds: 600);

  @override
  State<SpadesTableScreen> createState() => _SpadesTableScreenState();
}

const Color _felt = Color(0xFF113528);
const Color _feltEdge = Color(0xFF1E5A43);
const Color _panel = Color(0xFF16162A);
const Color _accent = Color(0xFFBB86FC);
const Color _teal = Color(0xFF03DAC6);
const Color _turnColor = Color(0xFFFFD54F);

/// Everything the table draws, whichever way the game is run. Seats are the
/// engine's seats (0-3); [mySeat] is the one drawn at the bottom.
abstract class _TableModel {
  int get mySeat;
  sp.SpadesRules get rules;
  sp.SpadesPhase get phase;
  int get handNumber;
  int get dealer;
  int? get turn;
  List<int?> get bids;
  List<int> get tricks;
  bool get spadesBroken;
  List<int> get scores;
  List<int> get bags;
  sp.HandResult? get lastHand;
  int? get winningTeam;
  SpadesTrickView? get trick;
  List<sp.Card> get hand;
  List<sp.Card> get legal;
  int get hint;
  String nameOf(int seat);

  /// A spectator's view: nothing to play, no hand, no "you".
  bool get readOnly => false;

  int get myTeam => sp.SpadesGame.teamOf(mySeat);
  bool get myTurn => !readOnly && turn == mySeat;

  /// "Us" / "Them" for a player; "Team A" / "Team B" for a spectator.
  String teamLabel(int team) => readOnly
      ? (team == 0 ? 'Team A' : 'Team B')
      : (team == myTeam ? 'Us' : 'Them');

  /// Who is on [team], in the score bar's words.
  String teamWho(int team) {
    if (readOnly) return '${nameOf(team)} + ${nameOf(team + 2)}';
    return team == myTeam ? 'You + Partner' : 'East + West';
  }
}

/// A spectator's view of an online table, as the host sent it to a screen.
class _WatchModel extends _OnlineModel {
  _WatchModel(super.st, super.lobby);

  @override
  bool get readOnly => true;
  @override
  int get mySeat => 0;
  @override
  int get hint => 1;
  @override
  String nameOf(int seat) {
    final s = lobby.seats[seat];
    return switch (s.kind) {
      SpadesSeatKind.human =>
        s.botStandIn
            ? '${s.name} (bot)'
            : s.connected
            ? s.name
            : '${s.name} (away)',
      SpadesSeatKind.bot => 'Bot ${seat + 1}',
      SpadesSeatKind.open => 'Seat ${seat + 1}',
    };
  }
}

/// A game against bots on this phone.
class _LocalModel extends _TableModel {
  _LocalModel(this.s);
  final sp.SpadesSession s;
  sp.SpadesGame get g => s.game;

  @override
  int get mySeat => sp.SpadesSession.humanSeat;
  @override
  sp.SpadesRules get rules => g.rules;
  @override
  sp.SpadesPhase get phase => g.phase;
  @override
  int get handNumber => g.handNumber;
  @override
  int get dealer => g.dealer;
  @override
  int? get turn => g.currentTurn;
  @override
  List<int?> get bids => g.bids;
  @override
  List<int> get tricks => g.tricksTaken;
  @override
  bool get spadesBroken => g.isSpadesBroken;
  @override
  List<int> get scores => g.scores;
  @override
  List<int> get bags => g.bags;
  @override
  sp.HandResult? get lastHand => g.lastHandResult;
  @override
  int? get winningTeam => g.winningTeam;
  @override
  SpadesTrickView? get trick =>
      g.currentTrick == null ? null : SpadesTrickView.of(g.currentTrick!);
  @override
  List<sp.Card> get hand => g.hand(mySeat);
  @override
  List<sp.Card> get legal => g.legalPlays(mySeat);
  @override
  int get hint => s.suggestedBid();
  @override
  String nameOf(int seat) => sp.seatName(seat);
}

/// One seat's view of an online table, as the host sent it.
class _OnlineModel extends _TableModel {
  _OnlineModel(this.st, this.lobby);
  final SpadesTableState st;
  final SpadesLobby lobby;

  @override
  int get mySeat => st.seat;
  @override
  sp.SpadesRules get rules => st.rules;
  @override
  sp.SpadesPhase get phase => st.phase;
  @override
  int get handNumber => st.handNumber;
  @override
  int get dealer => st.dealer;
  @override
  int? get turn => st.turn;
  @override
  List<int?> get bids => st.bids;
  @override
  List<int> get tricks => st.tricksTaken;
  @override
  bool get spadesBroken => st.spadesBroken;
  @override
  List<int> get scores => st.scores;
  @override
  List<int> get bags => st.bags;
  @override
  sp.HandResult? get lastHand => st.lastHand;
  @override
  int? get winningTeam => st.winningTeam;
  @override
  SpadesTrickView? get trick => st.trick;
  @override
  List<sp.Card> get hand => st.hand;
  @override
  List<sp.Card> get legal => st.legal;
  @override
  int get hint => st.hint ?? 1;
  @override
  String nameOf(int seat) {
    if (seat == mySeat) return 'You';
    final s = lobby.seats[seat];
    return switch (s.kind) {
      SpadesSeatKind.human =>
        s.botStandIn
            ? '${s.name} (bot)'
            : s.connected
            ? s.name
            : '${s.name} (away)',
      SpadesSeatKind.bot => 'Bot ${seat + 1}',
      SpadesSeatKind.open => 'Seat ${seat + 1}',
    };
  }
}

class _SpadesTableScreenState extends State<SpadesTableScreen> {
  late final sp.SpadesSaveSlot _slot = widget.saveSlot ?? IdleStoreSpadesSlot();

  sp.SpadesSession? _s;
  bool _resumed = false;

  /// A finished trick held on the table for [SpadesTableScreen.trickPause].
  SpadesTrickView? _shownTrick;
  Timer? _timer;

  // Online only.
  StreamSubscription<void>? _onlineSub;
  int? _lastTrickKey;
  int _sentSeq = -1;

  /// Talk for a game against bots (nobody else is at the table).
  LocalSpadesTalk? _localTalk;

  bool get _isOnline => widget.online != null;
  bool get _isWatch => widget.watcher != null;

  SpadesTalkSource get _talk =>
      widget.online ?? widget.watcher ?? (_localTalk ??= LocalSpadesTalk());

  SpadesTableState? get _netState =>
      widget.online?.state ?? widget.watcher?.state;

  @override
  void initState() {
    super.initState();
    final online = widget.online;
    if (online != null) {
      _onlineSub = online.changes.listen((_) => _onOnlineChange());
      _onOnlineChange();
      return;
    }
    final watcher = widget.watcher;
    if (watcher != null) {
      _onlineSub = watcher.changes.listen((_) => _onOnlineChange());
      _onOnlineChange();
      return;
    }
    if (widget.seed != null) {
      _s = sp.SpadesSession(
        seed: widget.seed!,
        firstDealer: widget.firstDealer,
      );
      _save();
      _schedule();
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    String? raw;
    try {
      raw = await _slot.read();
    } catch (_) {
      raw = null;
    }
    var s = sp.SpadesSession.decode(raw);
    final resumed = s != null && s.phase != sp.SpadesPhase.gameOver;
    if (!resumed) s = sp.SpadesSession.fresh();
    if (!mounted) return;
    setState(() {
      _s = s;
      _resumed = resumed;
    });
    _save();
    _schedule();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _onlineSub?.cancel();
    unawaited(_localTalk?.dispose());
    unawaited(widget.watcher?.dispose());
    if (widget.announcer != null) unawaited(MulticastLock.release());
    unawaited(widget.announcer?.stop());
    super.dispose();
  }

  _TableModel? get _model {
    final online = widget.online;
    if (online != null) {
      final st = online.state;
      return st == null ? null : _OnlineModel(st, online.lobby);
    }
    final watcher = widget.watcher;
    if (watcher != null) {
      final st = watcher.state;
      final lobby = watcher.lobby;
      return st == null || lobby == null ? null : _WatchModel(st, lobby);
    }
    final s = _s;
    return s == null ? null : _LocalModel(s);
  }

  // ---- Online ----------------------------------------------------------------

  /// A new state from the host: hold a just-finished trick on the felt for
  /// a moment so everyone sees who won it, then redraw.
  void _onOnlineChange() {
    final st = _netState;
    if (st != null) {
      final key =
          st.handNumber * 100 + st.tricksTaken.fold<int>(0, (a, b) => a + b);
      final last = st.lastTrick;
      if (_lastTrickKey != null &&
          key > _lastTrickKey! &&
          last != null &&
          last.winner != null) {
        _shownTrick = last;
        _timer?.cancel();
        _timer = Timer(widget.trickPause, () {
          if (!mounted) return;
          setState(() => _shownTrick = null);
        });
      }
      _lastTrickKey = key;
    }
    if (mounted) setState(() {});
  }

  Future<void> _confirmLeave() async {
    final online = widget.online!;
    final over =
        online.status == SpadesTableStatus.ended ||
        online.state?.phase == sp.SpadesPhase.gameOver;
    if (!over) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Leave the table?'),
          content: Text(
            online.isHost
                ? 'You are the host. Leaving ends the game for everyone.'
                : 'A bot will play your seat. You can rejoin until the game ends.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Stay'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Leave'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    await online.leave();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _rejoin() async {
    final g = widget.online;
    if (g is! SpadesTableGuest) return;
    try {
      await g.rejoin();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not rejoin: ${_plainError(e)}')),
      );
    }
  }

  // ---- Local game --------------------------------------------------------------

  void _save() {
    final s = _s;
    if (s == null || _isOnline) return;
    // Fire and forget: a failed write only means this move isn't saved.
    unawaited(_slot.write(s.encode()).catchError((Object _) {}));
  }

  bool get _paused => _shownTrick != null;

  /// Runs the next timed step: clear a finished trick, or let a bot act.
  void _schedule() {
    _timer?.cancel();
    _timer = null;
    final s = _s;
    if (s == null || !mounted || _isOnline) return;
    if (_shownTrick != null) {
      _timer = Timer(widget.trickPause, () {
        if (!mounted) return;
        setState(() => _shownTrick = null);
        _schedule();
      });
      return;
    }
    if (s.botToAct) {
      _timer = Timer(widget.botDelay, () {
        if (!mounted) return;
        final done = s.stepBot();
        setState(
          () => _shownTrick = done == null ? null : SpadesTrickView.of(done),
        );
        _save();
        _schedule();
      });
    }
  }

  void _onBid(int n) {
    final online = widget.online;
    if (online != null) {
      final st = online.state;
      if (st == null ||
          _paused ||
          st.phase != sp.SpadesPhase.bidding ||
          !st.myTurn ||
          _sentSeq == st.seq) {
        return;
      }
      _sentSeq = st.seq;
      online.bid(n);
      return;
    }
    final s = _s;
    if (s == null ||
        _paused ||
        s.phase != sp.SpadesPhase.bidding ||
        !s.isHumanTurn) {
      return;
    }
    setState(() {
      s.bid(sp.SpadesSession.humanSeat, n);
      _resumed = false;
    });
    _save();
    _schedule();
  }

  void _onPlay(sp.Card card) {
    final online = widget.online;
    if (online != null) {
      final st = online.state;
      if (st == null ||
          _paused ||
          st.phase != sp.SpadesPhase.playing ||
          !st.myTurn ||
          !st.legal.contains(card) ||
          _sentSeq == st.seq) {
        return;
      }
      _sentSeq = st.seq;
      online.play(card);
      return;
    }
    final s = _s;
    if (s == null ||
        _paused ||
        s.phase != sp.SpadesPhase.playing ||
        !s.isHumanTurn ||
        !s.game.legalPlays(sp.SpadesSession.humanSeat).contains(card)) {
      return;
    }
    setState(() {
      final done = s.play(sp.SpadesSession.humanSeat, card);
      _shownTrick = done == null ? null : SpadesTrickView.of(done);
      _resumed = false;
    });
    _save();
    _schedule();
  }

  void _onNextHand() {
    final s = _s;
    if (s == null || s.phase != sp.SpadesPhase.handOver) return;
    setState(() => s.nextHand());
    _save();
    _schedule();
  }

  void _newGame() {
    _timer?.cancel();
    setState(() {
      _s = sp.SpadesSession.fresh();
      _shownTrick = null;
      _resumed = false;
    });
    _save();
    _schedule();
  }

  Future<void> _confirmNewGame() async {
    final s = _s;
    if (s == null) return;
    if (s.phase == sp.SpadesPhase.gameOver) {
      _newGame();
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Start a new game?'),
        content: const Text('The game in progress will be lost.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep playing'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('New game'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) _newGame();
  }

  // ---- Build ---------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final landscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    final m = _model;
    final online = widget.online;
    final watcher = widget.watcher;
    final Widget subtitleWidget;
    if (online != null) {
      subtitleWidget = SpadesConnectionDot.forClient(online);
    } else if (watcher != null) {
      final ended = watcher.status == SpadesTableStatus.ended;
      subtitleWidget = SpadesConnectionDot(
        color: ended
            ? Colors.grey
            : watcher.connected
            ? Colors.greenAccent
            : Colors.amber,
        words: ended
            ? 'Not watching'
            : 'Watching from a Plaza screen · hands stay hidden',
      );
    } else {
      final slot = _slot;
      final saved = slot is! IdleStoreSpadesSlot || slot.isPersistent;
      final subtitle = _s == null
          ? 'Loading…'
          : _resumed
          ? 'Resumed your saved game'
          : saved
          ? 'Game saved on this phone'
          : 'Game not saved (storage unavailable)';
      subtitleWidget = Text(
        subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: saved ? _teal : Colors.orangeAccent,
          fontSize: 11,
        ),
      );
    }
    final scaffold = Scaffold(
      appBar: AppBar(
        toolbarHeight: landscape ? 44 : null,
        backgroundColor: _panel,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              watcher == null
                  ? 'Spades Lounge'
                  : (watcher.lobby?.hostName.isNotEmpty ?? false)
                  ? "Watching ${watcher.lobby!.hostName}'s table"
                  : 'Watching a Spades table',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
            ),
            if (!landscape || online != null || watcher != null) subtitleWidget,
          ],
        ),
        actions: [
          if (watcher != null)
            IconButton(
              tooltip: 'Walk away',
              iconSize: 28,
              icon: const Icon(Icons.directions_walk),
              onPressed: () => Navigator.of(context).pop(),
            )
          else if (online == null)
            IconButton(
              tooltip: 'New game',
              iconSize: 28,
              icon: const Icon(Icons.refresh),
              onPressed: _s == null ? null : _confirmNewGame,
            )
          else
            IconButton(
              tooltip: 'Leave table',
              iconSize: 28,
              icon: const Icon(Icons.logout),
              onPressed: _confirmLeave,
            ),
        ],
      ),
      body: SafeArea(
        child: m == null
            ? Center(
                child: Text(
                  watcher != null
                      ? (watcher.status == SpadesTableStatus.ended
                            ? (watcher.endedReason ?? 'The table closed.')
                            : 'Waiting for the deal…')
                      : online == null
                      ? 'Shuffling…'
                      : 'Waiting for the deal…',
                  textAlign: TextAlign.center,
                ),
              )
            : _buildTable(m, landscape),
      ),
    );
    if (online == null) return scaffold;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmLeave();
      },
      child: scaffold,
    );
  }

  Widget _buildTable(_TableModel m, bool landscape) {
    final online = widget.online;
    final watcher = widget.watcher;
    final showSummary =
        !_paused &&
        (m.phase == sp.SpadesPhase.handOver ||
            m.phase == sp.SpadesPhase.gameOver);
    final showBids =
        !m.readOnly &&
        !_paused &&
        m.phase == sp.SpadesPhase.bidding &&
        m.myTurn;
    final ended =
        online != null &&
        online.status == SpadesTableStatus.ended &&
        m.phase != sp.SpadesPhase.gameOver;
    final watchEnded =
        watcher != null &&
        watcher.status == SpadesTableStatus.ended &&
        m.phase != sp.SpadesPhase.gameOver;
    return Stack(
      children: [
        Column(
          children: [
            _buildScoreStrip(m),
            if (online != null) _buildOnlineStrip(online),
            if (watcher != null && watcher.lastError != null)
              _buildNote(watcher.lastError!, error: true),
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(child: _buildFelt(m)),
                  Positioned.fill(
                    child: SpadesReactionLayer(
                      source: _talk,
                      spotOf: (l) => _reactionSpot(m, l),
                    ),
                  ),
                  if (showBids) Positioned.fill(child: _buildBidPanel(m)),
                ],
              ),
            ),
            if (m.readOnly)
              _buildNote(
                'Spectating · hands stay hidden; cards show as they are played',
              )
            else
              _buildHand(m, landscape),
            SpadesChatBox(
              source: _talk,
              label: online != null || watcher != null
                  ? spadesChatLabel
                  : 'Chat — bot table: only you are here',
              whoOf: (l) => _whoOf(m, l),
              compact: landscape,
            ),
          ],
        ),
        if (showSummary && !ended && !watchEnded)
          Positioned.fill(child: _buildSummary(m)),
        if (ended) Positioned.fill(child: _buildEnded(online!)),
        if (watchEnded)
          Positioned.fill(
            child: _buildEndedCard(
              watcher!.endedReason ?? 'The table closed.',
              canRejoin: false,
              back: 'Back to the Arcade',
            ),
          ),
      ],
    );
  }

  /// Where a reaction lands: by the sender's seat, or the rail for a
  /// spectator.
  Alignment _reactionSpot(_TableModel m, SpadesTalkLine l) {
    final seat = l.seat;
    if (seat == null) return const Alignment(0.8, 0.8);
    return const [
      Alignment(0, 0.6),
      Alignment(-0.6, 0),
      Alignment(0, -0.6),
      Alignment(0.6, 0),
    ][_pos(m, seat)];
  }

  /// How a chat line's sender is shown in the chat box.
  String _whoOf(_TableModel m, SpadesTalkLine l) {
    final seat = l.seat;
    if (seat == null) return '${l.name} (watching)';
    if (!m.readOnly && seat == m.mySeat) return 'You';
    return l.name;
  }

  /// One line of plain words under the score bar or the felt.
  Widget _buildNote(String text, {bool error = false}) => Container(
    width: double.infinity,
    color: _panel,
    padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
    child: Text(
      text,
      textAlign: TextAlign.center,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 13,
        color: error ? Colors.redAccent : Colors.white70,
      ),
    ),
  );

  /// "Waiting for …" and the host's reason for a refused move.
  Widget _buildOnlineStrip(SpadesTableClient c) {
    final waiting = spadesWaitingFor(c);
    final err = c.lastError;
    if (waiting == null && err == null) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      color: _panel,
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
      child: Text(
        err ?? waiting!,
        key: const ValueKey('online-status'),
        textAlign: TextAlign.center,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 13,
          color: err != null ? Colors.redAccent : Colors.white70,
        ),
      ),
    );
  }

  Widget _buildEnded(SpadesTableClient c) => _buildEndedCard(
    c.endedReason ?? 'The table closed.',
    canRejoin: c is SpadesTableGuest && c.canRejoin,
    back: 'Back to the Lounge',
  );

  Widget _buildEndedCard(
    String reason, {
    required bool canRejoin,
    required String back,
  }) {
    return Container(
      color: Colors.black.withValues(alpha: 0.75),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Card(
          color: const Color(0xFF1A1A2E),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  reason,
                  key: const ValueKey('table-ended'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 16),
                if (canRejoin) ...[
                  SizedBox(
                    height: 52,
                    child: FilledButton.icon(
                      onPressed: _rejoin,
                      icon: const Icon(Icons.refresh),
                      label: const Text(
                        'Try to rejoin',
                        style: TextStyle(fontSize: 17),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                SizedBox(
                  height: 52,
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(back, style: const TextStyle(fontSize: 17)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The score bar from the approved sketch: Us (You + Partner) on the
  /// left, Them (East + West) on the right, each with score and bags; the
  /// hand number, Cabinet 04 and the race to 500 in the middle.
  Widget _buildScoreStrip(_TableModel m) {
    final left = m.readOnly ? 0 : m.myTeam;
    final right = 1 - left;
    Widget team(int t, Color color, CrossAxisAlignment align) => Column(
      key: ValueKey('score-team-$t'),
      crossAxisAlignment: align,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '${m.teamLabel(t)}  (${m.teamWho(t)})',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            color: color,
            fontWeight: FontWeight.bold,
          ),
        ),
        Text(
          '${m.scores[t]}',
          key: ValueKey('score-$t'),
          style: TextStyle(
            fontSize: 22,
            height: 1.1,
            fontWeight: FontWeight.bold,
            color: color,
          ),
        ),
        Text(
          'bags ${m.bags[t]}',
          key: ValueKey('bags-$t'),
          style: const TextStyle(fontSize: 12, color: Colors.white70),
        ),
      ],
    );
    final broken = m.spadesBroken;
    return Container(
      color: _panel,
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(child: team(left, _teal, CrossAxisAlignment.start)),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Hand ${m.handNumber} · Cabinet 04',
                key: const ValueKey('score-hand'),
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
              Text(
                'Race to ${m.rules.winningScore}',
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
              const SizedBox(height: 2),
              Container(
                key: const ValueKey('spades-broken'),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: broken
                      ? _accent.withValues(alpha: 0.25)
                      : Colors.white.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  broken ? '♠ broken' : '♠ not broken',
                  style: TextStyle(
                    fontSize: 11,
                    color: broken ? Colors.white : Colors.grey,
                    fontWeight: broken ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
              ),
            ],
          ),
          Expanded(
            child: team(right, Colors.orangeAccent, CrossAxisAlignment.end),
          ),
        ],
      ),
    );
  }

  /// Where a seat sits on screen: 0 bottom (you), 1 left, 2 top, 3 right.
  int _pos(_TableModel m, int seat) => (seat - m.mySeat + 4) % 4;

  /// The felt: four seat badges around the edge, the trick in the middle.
  Widget _buildFelt(_TableModel m) {
    final trick = _shownTrick ?? m.trick;
    final plays = {
      for (final p in trick?.plays ?? const <sp.TrickPlay>[]) p.seat: p,
    };
    const spots = [
      Alignment.bottomCenter,
      Alignment.centerLeft,
      Alignment.topCenter,
      Alignment.centerRight,
    ];
    int seatAt(int pos) => (m.mySeat + pos) % 4;
    return Container(
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 4),
      decoration: BoxDecoration(
        color: _felt,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _feltEdge, width: 2),
      ),
      child: LayoutBuilder(
        builder: (context, c) {
          // Trick cards: as big as the felt allows, between the badges.
          final byHeight = (c.maxHeight - 76) / (2.3 * 1.4);
          final byWidth = (c.maxWidth - 150) / 3.2;
          final cardW = byHeight < byWidth ? byHeight : byWidth;
          final w = cardW.clamp(32.0, 62.0).toDouble();
          final h = w * 1.4;
          return Stack(
            children: [
              for (var pos = 0; pos < 4; pos++)
                Align(alignment: spots[pos], child: _seatBadge(m, seatAt(pos))),
              Center(
                child: SizedBox(
                  width: w * 3.2,
                  height: h * 2.3,
                  child: Stack(
                    children: [
                      for (final seat in plays.keys)
                        Align(
                          alignment: spots[_pos(m, seat)],
                          child: _PlayingCard(
                            key: ValueKey('trick-$seat'),
                            card: plays[seat]!.card,
                            width: w,
                            height: h,
                            glow:
                                _shownTrick != null &&
                                _shownTrick!.winner == seat,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _seatBadge(_TableModel m, int seat) {
    final onTurn = !_paused && m.turn == seat;
    final bid = m.bids[seat];
    final bidText = bid == null
        ? (onTurn && m.phase == sp.SpadesPhase.bidding ? 'bidding…' : 'Bid –')
        : (m.rules.isNil(bid) ? 'Nil' : 'Bid $bid');
    final won = m.phase == sp.SpadesPhase.bidding
        ? ''
        : ' · Won ${m.tricks[seat]}';
    final dealer = m.dealer == seat ? ' (D)' : '';
    String line2 = '$bidText$won';
    // Online, name the spot too ("West · Ann"); the bot table's names
    // already are the spots.
    final pos = _pos(m, seat);
    final who = m is _OnlineModel && !m.readOnly && pos != 0
        ? '${const ['You', 'West', 'Partner', 'East'][pos]} · ${m.nameOf(seat)}'
        : m.nameOf(seat);
    if (!m.readOnly &&
        seat == m.mySeat &&
        onTurn &&
        m.phase == sp.SpadesPhase.playing) {
      line2 = 'Your turn — tap a card';
    }
    final teamColor = sp.SpadesGame.teamOf(seat) == m.myTeam
        ? _teal
        : Colors.orangeAccent;
    return Container(
      key: ValueKey('seat-$seat'),
      margin: const EdgeInsets.all(6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      constraints: const BoxConstraints(maxWidth: 150),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: onTurn ? _turnColor : teamColor.withValues(alpha: 0.4),
          width: onTurn ? 2 : 1,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$who$dealer',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: teamColor,
            ),
          ),
          Text(
            line2,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: onTurn ? _turnColor : Colors.white70,
            ),
          ),
        ],
      ),
    );
  }

  /// Your hand: big tap targets first, fan second. Cards never overlap, so
  /// each one is a full card to tap (at least ~46 x 64 logical pixels).
  Widget _buildHand(_TableModel m, bool landscape) {
    final cards = m.hand;
    final myPlay = !_paused && m.phase == sp.SpadesPhase.playing && m.myTurn;
    final legal = myPlay ? m.legal.toSet() : const <sp.Card>{};
    if (cards.isEmpty) return const SizedBox(height: 8);
    return LayoutBuilder(
      builder: (context, c) {
        final avail = c.maxWidth - 16;
        // Aim for 48 px per card. Never more than two rows, so the felt
        // keeps its room: on very narrow phones the slots shrink a little
        // (about 43 px at 320 wide) rather than adding a third row.
        const minSlot = 48.0;
        final fit = (avail / minSlot).floor().clamp(1, cards.length).toInt();
        var rows = (cards.length / fit).ceil();
        if (rows > 2) rows = 2;
        final perRow = (cards.length / rows).ceil();
        final maxSlot = landscape ? 60.0 : 72.0;
        final even = avail / perRow;
        final slot = even < maxSlot ? even : maxSlot;
        final cw = slot - 4;
        final ch = (cw * 1.4).clamp(58.0, landscape ? 76.0 : 90.0).toDouble();
        final rowWidgets = <Widget>[];
        for (var r = 0; r < rows; r++) {
          final row = cards.skip(r * perRow).take(perRow).toList();
          final mid = (row.length - 1) / 2;
          rowWidgets.add(
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < row.length; i++)
                    _handCard(row[i], cw, ch, i - mid, myPlay, legal),
                ],
              ),
            ),
          );
        }
        return Container(
          color: _panel,
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 10),
          child: Column(mainAxisSize: MainAxisSize.min, children: rowWidgets),
        );
      },
    );
  }

  Widget _handCard(
    sp.Card card,
    double w,
    double h,
    double offset,
    bool myPlay,
    Set<sp.Card> legal,
  ) {
    final isLegal = legal.contains(card);
    final dim = myPlay && !isLegal;
    // A gentle fan: a small tilt and an arc, lifted when playable.
    // Both stay inside the slot's padding, so the whole card is tappable.
    final lift = myPlay && isLegal ? -8.0 : 0.0;
    final arc = (offset * offset * 0.5).clamp(0.0, 6.0).toDouble();
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 8, 2, 6),
      child: Transform.translate(
        offset: Offset(0, arc + lift),
        child: Transform.rotate(
          angle: offset * 0.025,
          child: Semantics(
            button: true,
            enabled: isLegal,
            label: _spokenCard(card),
            child: GestureDetector(
              key: ValueKey('hand-${card.code}'),
              behavior: HitTestBehavior.opaque,
              onTap: isLegal ? () => _onPlay(card) : null,
              child: _PlayingCard(
                card: card,
                width: w,
                height: h,
                dimmed: dim,
                glow: isLegal,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBidPanel(_TableModel m) {
    final hint = m.hint;
    final others = [
      for (var seat = 0; seat < 4; seat++)
        if (seat != m.mySeat && m.bids[seat] != null)
          '${m.nameOf(seat)} ${m.rules.isNil(m.bids[seat]!) ? 'Nil' : m.bids[seat]}',
    ];
    return Container(
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Your bid',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                Text(
                  'How many tricks will you take? '
                  'Hint: the bot would bid ${hint == 0 ? 'Nil' : hint}.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, color: Colors.white70),
                ),
                if (others.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    'So far: ${others.join(' · ')}',
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 13, color: _teal),
                  ),
                ],
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    for (var n = m.rules.minBid; n <= m.rules.maxBid; n++)
                      if (m.rules.isLegalBid(n))
                        SizedBox(
                          width: 56,
                          height: 52,
                          child: n == hint
                              ? FilledButton(
                                  key: ValueKey('bid-$n'),
                                  style: FilledButton.styleFrom(
                                    padding: EdgeInsets.zero,
                                  ),
                                  onPressed: () => _onBid(n),
                                  child: Text(
                                    n == 0 ? 'Nil' : '$n',
                                    style: const TextStyle(fontSize: 18),
                                  ),
                                )
                              : OutlinedButton(
                                  key: ValueKey('bid-$n'),
                                  style: OutlinedButton.styleFrom(
                                    padding: EdgeInsets.zero,
                                  ),
                                  onPressed: () => _onBid(n),
                                  child: Text(
                                    n == 0 ? 'Nil' : '$n',
                                    style: const TextStyle(fontSize: 18),
                                  ),
                                ),
                        ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Hand-over breakdown, or the game-over screen.
  Widget _buildSummary(_TableModel m) {
    final r = m.lastHand;
    final over = m.phase == sp.SpadesPhase.gameOver;
    final weWon = m.winningTeam == m.myTeam;
    final me = m.mySeat;
    final partner = sp.SpadesGame.partnerOf(me);
    final left = sp.SpadesGame.leftOf(me);
    final right = sp.SpadesGame.partnerOf(left);
    final us = m.myTeam;
    final online = _isOnline || _isWatch;
    final backLabel = _isWatch ? 'Back to the Arcade' : 'Back to the Lounge';
    return Container(
      color: Colors.black.withValues(alpha: 0.75),
      alignment: Alignment.center,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Card(
            color: const Color(0xFF1A1A2E),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (over) ...[
                    Text(
                      m.readOnly
                          ? '${m.teamWho(m.winningTeam ?? 0)} win'
                          : weWon
                          ? 'You and ${m.nameOf(partner)} win!'
                          : '${m.nameOf(left)} and ${m.nameOf(right)} win',
                      key: const ValueKey('game-over'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: weWon ? _teal : Colors.orangeAccent,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Final score: ${m.teamLabel(us)} ${m.scores[us]} · '
                      '${m.teamLabel(1 - us)} ${m.scores[1 - us]}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 15),
                    ),
                    const SizedBox(height: 14),
                  ],
                  if (r != null) ...[
                    Text(
                      'Hand ${r.handNumber} result',
                      key: const ValueKey('hand-over'),
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 10),
                    for (final t in r.teams) ...[
                      _teamBlock(m, t, r),
                      const SizedBox(height: 10),
                    ],
                    Text(
                      'Score: ${m.teamLabel(us)} ${r.scoresAfter[us]} · '
                      '${m.teamLabel(1 - us)} ${r.scoresAfter[1 - us]}',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (online && !over)
                    const Text(
                      'The next hand is dealt in a moment…',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 14, color: Colors.white70),
                    )
                  else
                    SizedBox(
                      height: 52,
                      child: FilledButton.icon(
                        onPressed: online
                            ? () => Navigator.of(context).pop()
                            : over
                            ? _newGame
                            : _onNextHand,
                        icon: Icon(
                          online
                              ? Icons.arrow_back
                              : over
                              ? Icons.refresh
                              : Icons.arrow_forward,
                        ),
                        label: Text(
                          online
                              ? backLabel
                              : over
                              ? 'New game'
                              : 'Next hand',
                          style: const TextStyle(fontSize: 17),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _teamBlock(_TableModel m, sp.TeamHandScore t, sp.HandResult r) {
    final a = t.team, b = t.team + 2;
    final color = t.team == m.myTeam ? _teal : Colors.orangeAccent;
    final rules = m.rules;
    String bidOf(int seat) =>
        rules.isNil(r.bids[seat]) ? 'Nil' : '${r.bids[seat]}';
    // Your own seat first in your team's line ("You & Partner").
    final first = b == m.mySeat ? b : a;
    final second = first == a ? b : a;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${m.nameOf(first)} & ${m.nameOf(second)}',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: color,
              fontSize: 15,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${m.nameOf(a)} bid ${bidOf(a)}, won ${r.tricks[a]} · '
            '${m.nameOf(b)} bid ${bidOf(b)}, won ${r.tricks[b]}',
            style: const TextStyle(fontSize: 13, color: Colors.white70),
          ),
          const SizedBox(height: 4),
          for (final line in sp.describeTeamHand(
            t,
            r.bids,
            r.tricks,
            rules,
            nameOf: m.nameOf,
          ))
            Text(line, style: const TextStyle(fontSize: 14, height: 1.4)),
        ],
      ),
    );
  }
}

/// A connection dot with words (never bare text): green when connected,
/// amber while connecting, red when the link is down.
class SpadesConnectionDot extends StatelessWidget {
  const SpadesConnectionDot({
    super.key,
    required this.color,
    required this.words,
  });

  /// The dot for a table seat: the host phone, or a guest's link.
  factory SpadesConnectionDot.forClient(SpadesTableClient c, {Key? key}) {
    if (c.isHost) {
      final ended = c.status == SpadesTableStatus.ended;
      return SpadesConnectionDot(
        key: key,
        color: ended ? Colors.grey : Colors.greenAccent,
        words: ended ? 'Table closed' : 'Hosting on this Wi-Fi',
      );
    }
    final link = c is SpadesTableGuest
        ? c.linkStatus
        : SpadesLinkStatus.connected;
    return SpadesConnectionDot(
      key: key,
      color: switch (link) {
        SpadesLinkStatus.connected => Colors.greenAccent,
        SpadesLinkStatus.connecting ||
        SpadesLinkStatus.reconnecting => Colors.amber,
        SpadesLinkStatus.offline => Colors.redAccent,
      },
      words: spadesLinkWords(link),
    );
  }

  final Color color;
  final String words;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            words,
            key: const ValueKey('connection-words'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: color, fontSize: 12),
          ),
        ),
      ],
    );
  }
}

/// A plain-words message for an error a join or rejoin threw.
String _plainError(Object e) {
  final s = e.toString();
  const prefix = 'SpadesNetError: ';
  return s.startsWith(prefix) ? s.substring(prefix.length) : s;
}

String _rankLabel(int rank) =>
    const {11: 'J', 12: 'Q', 13: 'K', 14: 'A'}[rank] ?? '$rank';

String _suitGlyph(sp.Suit s) => const ['♣', '♦', '♥', '♠'][s.index];

String _spokenCard(sp.Card c) {
  const ranks = {11: 'Jack', 12: 'Queen', 13: 'King', 14: 'Ace'};
  const suits = ['clubs', 'diamonds', 'hearts', 'spades'];
  return '${ranks[c.rank] ?? '${c.rank}'} of ${suits[c.suit.index]}';
}

/// A card drawn with text: rank in the corner, suit glyph in the middle.
/// Hearts and diamonds are red, clubs and spades black. No image assets.
class _PlayingCard extends StatelessWidget {
  const _PlayingCard({
    super.key,
    required this.card,
    required this.width,
    required this.height,
    this.dimmed = false,
    this.glow = false,
  });

  final sp.Card card;
  final double width;
  final double height;
  final bool dimmed;
  final bool glow;

  @override
  Widget build(BuildContext context) {
    final red = card.suit == sp.Suit.hearts || card.suit == sp.Suit.diamonds;
    final ink = red ? const Color(0xFFD32F2F) : const Color(0xFF111111);
    final rank = _rankLabel(card.rank);
    final glyph = _suitGlyph(card.suit);
    return Opacity(
      opacity: dimmed ? 0.35 : 1,
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: dimmed ? const Color(0xFFB0B0B0) : Colors.white,
          borderRadius: BorderRadius.circular(7),
          border: Border.all(
            color: glow ? _turnColor : Colors.black26,
            width: glow ? 2 : 1,
          ),
          boxShadow: const [
            BoxShadow(
              color: Colors.black45,
              blurRadius: 3,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: Stack(
          children: [
            Positioned(
              left: 4,
              top: 2,
              child: Text(
                rank,
                style: TextStyle(
                  color: ink,
                  fontWeight: FontWeight.bold,
                  fontSize: width * 0.34,
                  height: 1.1,
                ),
              ),
            ),
            Align(
              alignment: const Alignment(0, 0.45),
              child: Text(
                glyph,
                style: TextStyle(
                  color: ink,
                  fontSize: width * 0.5,
                  height: 1.0,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
