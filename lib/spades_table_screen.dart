import 'dart:async';

import 'package:flutter/material.dart';

import 'src/idle_store.dart';
import 'src/spades/spades.dart' as sp;

/// ============================================================================
/// SPADES LOUNGE — the table screen (Arcade cabinet 04)
/// ============================================================================
/// Partnership Spades against bots, played right here in the Plaza. You sit
/// at the bottom (seat 0), your bot partner at the top, the two bot
/// opponents left (West) and right (East). Rules and scoring are the pure
/// Dart engine in lib/src/spades/ (see docs/SPADES.md); this screen only
/// draws it and takes your taps.
///
/// Like every Idle Plaza screen it has no MaterialApp of its own: the Arcade
/// pushes it as a route. The game in progress is saved on this phone after
/// every move (seed + move list, replayed on open), so closing the app does
/// not lose it.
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

  const SpadesTableScreen({
    super.key,
    this.saveSlot,
    this.seed,
    this.firstDealer = 0,
    this.botDelay = const Duration(milliseconds: 600),
    this.trickPause = const Duration(milliseconds: 1100),
  });

  @override
  State<SpadesTableScreen> createState() => _SpadesTableScreenState();
}

const Color _felt = Color(0xFF113528);
const Color _feltEdge = Color(0xFF1E5A43);
const Color _panel = Color(0xFF16162A);
const Color _accent = Color(0xFFBB86FC);
const Color _teal = Color(0xFF03DAC6);
const Color _turnColor = Color(0xFFFFD54F);

class _SpadesTableScreenState extends State<SpadesTableScreen> {
  late final sp.SpadesSaveSlot _slot = widget.saveSlot ?? IdleStoreSpadesSlot();

  sp.SpadesSession? _s;
  bool _resumed = false;

  /// A finished trick held on the table for [SpadesTableScreen.trickPause].
  sp.Trick? _shownTrick;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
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
    super.dispose();
  }

  void _save() {
    final s = _s;
    if (s == null) return;
    // Fire and forget: a failed write only means this move isn't saved.
    unawaited(_slot.write(s.encode()).catchError((Object _) {}));
  }

  bool get _paused => _shownTrick != null;

  /// Runs the next timed step: clear a finished trick, or let a bot act.
  void _schedule() {
    _timer?.cancel();
    _timer = null;
    final s = _s;
    if (s == null || !mounted) return;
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
        setState(() => _shownTrick = done);
        _save();
        _schedule();
      });
    }
  }

  void _onBid(int n) {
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
    final s = _s;
    if (s == null ||
        _paused ||
        s.phase != sp.SpadesPhase.playing ||
        !s.isHumanTurn ||
        !s.game.legalPlays(sp.SpadesSession.humanSeat).contains(card)) {
      return;
    }
    setState(() {
      _shownTrick = s.play(sp.SpadesSession.humanSeat, card);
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
    final slot = _slot;
    final saved = slot is! IdleStoreSpadesSlot || slot.isPersistent;
    final subtitle = _s == null
        ? 'Loading…'
        : _resumed
        ? 'Resumed your saved game'
        : saved
        ? 'Game saved on this phone'
        : 'Game not saved (storage unavailable)';
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: landscape ? 44 : null,
        backgroundColor: _panel,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Spades Lounge',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
            ),
            if (!landscape)
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: saved ? _teal : Colors.orangeAccent,
                  fontSize: 11,
                ),
              ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'New game',
            iconSize: 28,
            icon: const Icon(Icons.refresh),
            onPressed: _s == null ? null : _confirmNewGame,
          ),
        ],
      ),
      body: SafeArea(
        child: _s == null
            ? const Center(child: Text('Shuffling…'))
            : _buildTable(_s!, landscape),
      ),
    );
  }

  Widget _buildTable(sp.SpadesSession s, bool landscape) {
    final g = s.game;
    final showSummary =
        !_paused &&
        (g.phase == sp.SpadesPhase.handOver ||
            g.phase == sp.SpadesPhase.gameOver);
    final showBids =
        !_paused && g.phase == sp.SpadesPhase.bidding && s.isHumanTurn;
    return Stack(
      children: [
        Column(
          children: [
            _buildScoreStrip(g),
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(child: _buildFelt(s)),
                  if (showBids) Positioned.fill(child: _buildBidPanel(s)),
                ],
              ),
            ),
            _buildHand(s, landscape),
          ],
        ),
        if (showSummary) Positioned.fill(child: _buildSummary(s)),
      ],
    );
  }

  Widget _buildScoreStrip(sp.SpadesGame g) {
    Widget team(String label, int t, Color color) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        '$label ${g.scores[t]} · bags ${g.bags[t]}',
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.bold,
          color: color,
        ),
      ),
    );
    final broken = g.isSpadesBroken;
    return Container(
      color: _panel,
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.center,
        children: [
          team('Us', 0, _teal),
          team('Them', 1, Colors.orangeAccent),
          Container(
            key: const ValueKey('spades-broken'),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: broken
                  ? _accent.withValues(alpha: 0.25)
                  : Colors.white.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              broken ? '♠ broken' : '♠ not broken',
              style: TextStyle(
                fontSize: 13,
                color: broken ? Colors.white : Colors.grey,
                fontWeight: broken ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ),
          Text(
            'Hand ${g.handNumber} · to ${g.rules.winningScore}',
            style: const TextStyle(fontSize: 12, color: Colors.grey),
          ),
        ],
      ),
    );
  }

  /// The felt: four seat badges around the edge, the trick in the middle.
  Widget _buildFelt(sp.SpadesSession s) {
    final g = s.game;
    final trick = _shownTrick ?? g.currentTrick;
    final plays = {for (final p in trick?.plays ?? <sp.TrickPlay>[]) p.seat: p};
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
              Align(alignment: Alignment.topCenter, child: _seatBadge(s, 2)),
              Align(alignment: Alignment.centerLeft, child: _seatBadge(s, 1)),
              Align(alignment: Alignment.centerRight, child: _seatBadge(s, 3)),
              Align(alignment: Alignment.bottomCenter, child: _seatBadge(s, 0)),
              Center(
                child: SizedBox(
                  width: w * 3.2,
                  height: h * 2.3,
                  child: Stack(
                    children: [
                      for (final seat in plays.keys)
                        Align(
                          alignment: const [
                            Alignment.bottomCenter,
                            Alignment.centerLeft,
                            Alignment.topCenter,
                            Alignment.centerRight,
                          ][seat],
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

  Widget _seatBadge(sp.SpadesSession s, int seat) {
    final g = s.game;
    final onTurn = !_paused && g.currentTurn == seat;
    final bid = g.bids[seat];
    final bidText = bid == null
        ? (onTurn && g.phase == sp.SpadesPhase.bidding ? 'bidding…' : 'Bid –')
        : (g.rules.isNil(bid) ? 'Nil' : 'Bid $bid');
    final won = g.phase == sp.SpadesPhase.bidding
        ? ''
        : ' · Won ${g.tricksTaken[seat]}';
    final dealer = g.dealer == seat ? ' (D)' : '';
    String line2 = '$bidText$won';
    if (seat == sp.SpadesSession.humanSeat &&
        onTurn &&
        g.phase == sp.SpadesPhase.playing) {
      line2 = 'Your turn — tap a card';
    }
    final teamColor = sp.SpadesGame.teamOf(seat) == 0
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
            '${sp.seatName(seat)}$dealer',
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
  Widget _buildHand(sp.SpadesSession s, bool landscape) {
    final g = s.game;
    final cards = g.hand(sp.SpadesSession.humanSeat);
    final myPlay =
        !_paused && g.phase == sp.SpadesPhase.playing && s.isHumanTurn;
    final legal = myPlay
        ? g.legalPlays(sp.SpadesSession.humanSeat).toSet()
        : const <sp.Card>{};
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

  Widget _buildBidPanel(sp.SpadesSession s) {
    final g = s.game;
    final hint = s.suggestedBid();
    final others = [
      for (var seat = 1; seat < 4; seat++)
        if (g.bids[seat] != null)
          '${sp.seatName(seat)} ${g.rules.isNil(g.bids[seat]!) ? 'Nil' : g.bids[seat]}',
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
                    for (var n = g.rules.minBid; n <= g.rules.maxBid; n++)
                      if (g.rules.isLegalBid(n))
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
  Widget _buildSummary(sp.SpadesSession s) {
    final g = s.game;
    final r = g.lastHandResult;
    final over = g.phase == sp.SpadesPhase.gameOver;
    final weWon = g.winningTeam == 0;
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
                      weWon ? 'You and Partner win!' : 'West and East win',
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
                      'Final score: Us ${g.scores[0]} · Them ${g.scores[1]}',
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
                      _teamBlock(t, r, g.rules),
                      const SizedBox(height: 10),
                    ],
                    Text(
                      'Score: Us ${r.scoresAfter[0]} · Them ${r.scoresAfter[1]}',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  SizedBox(
                    height: 52,
                    child: FilledButton.icon(
                      onPressed: over ? _newGame : _onNextHand,
                      icon: Icon(over ? Icons.refresh : Icons.arrow_forward),
                      label: Text(
                        over ? 'New game' : 'Next hand',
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

  Widget _teamBlock(sp.TeamHandScore t, sp.HandResult r, sp.SpadesRules rules) {
    final a = t.team, b = t.team + 2;
    final color = t.team == 0 ? _teal : Colors.orangeAccent;
    String bidOf(int seat) =>
        rules.isNil(r.bids[seat]) ? 'Nil' : '${r.bids[seat]}';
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
            t.team == 0 ? 'You & Partner' : 'West & East',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: color,
              fontSize: 15,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${sp.seatName(a)} bid ${bidOf(a)}, won ${r.tricks[a]} · '
            '${sp.seatName(b)} bid ${bidOf(b)}, won ${r.tricks[b]}',
            style: const TextStyle(fontSize: 13, color: Colors.white70),
          ),
          const SizedBox(height: 4),
          for (final line in sp.describeTeamHand(t, r.bids, r.tricks, rules))
            Text(line, style: const TextStyle(fontSize: 14, height: 1.4)),
        ],
      ),
    );
  }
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
