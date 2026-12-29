import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import 'spades_online_screens.dart' show SpadesPlayerProfile;
import 'spades_table_screen.dart';
import 'src/plaza_data.dart' show arcadeAddressLabel;
import 'src/plaza_live_tables.dart';
import 'src/spades/cards.dart' as sp;
import 'src/spades/net/net.dart';

/// ============================================================================
/// PLAZA SCREENS — the big central screen and the Arcade screens
/// ============================================================================
/// Ruled design (Dec 7, 2026): spectating happens on the screens in the
/// Plaza, never as a seat at the table, and nobody joins a game from a
/// screen.
///
/// * [PlazaBigScreen] hangs in the Plaza scene and rotates Info / Live games
///   / Events.
/// * [ArcadeScreens] are the screens on the Arcade floor: each shows a game
///   playing uninterrupted, a live table on this Wi-Fi when there is one,
///   otherwise a bot demo (labelled "Demo"). Walking up to a table (tapping
///   its screen) opens the live game, read-only, with the table chat.
///
/// What is NOT here yet: the Plaza is not a walkable 3D world in this app
/// today (the Plaza Hub and the Arcade are scene renders with cards), so
/// "walking up" is a tap on the table's screen, not a Halo moving to it.
/// ============================================================================

/// Whether the screens run live (rotation, the demo, LAN listening). Off
/// under `flutter test` (which sets FLUTTER_TEST), so widget tests that
/// settle the Plaza views are not kept busy by timers and sockets.
final bool plazaScreensLive = !Platform.environment.containsKey('FLUTTER_TEST');

const Color _bezel = Color(0xFF0B0B16);
const Color _glass = Color(0xFF101828);
const Color _teal = Color(0xFF03DAC6);

String _ago(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inSeconds < 60) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  return '${d.inHours} h ago';
}

String _tableTitle(TableListing t) =>
    t.hostName.isEmpty ? 'A Spades table' : "${t.hostName}'s table";

/// Holds [PlazaLiveTables] while a screen is on, and rebuilds on change.
mixin _HoldsLiveTables<T extends StatefulWidget> on State<T> {
  final PlazaLiveTables live = PlazaLiveTables.instance;
  StreamSubscription<void>? _liveSub;

  void holdLiveTables() {
    if (!plazaScreensLive) return;
    unawaited(live.acquire());
    _liveSub = live.changes.listen((_) {
      if (mounted) setState(() {});
    });
  }

  void dropLiveTables() {
    if (!plazaScreensLive) return;
    _liveSub?.cancel();
    unawaited(live.release());
  }
}

/// The big central screen in the Plaza: Info, Live games, Events, one after
/// the other. A tap moves to the next panel now.
class PlazaBigScreen extends StatefulWidget {
  const PlazaBigScreen({super.key, this.onOpenArcade});

  /// Where "Live games" sends you when tapped (the Arcade).
  final VoidCallback? onOpenArcade;

  @override
  State<PlazaBigScreen> createState() => _PlazaBigScreenState();
}

class _PlazaBigScreenState extends State<PlazaBigScreen> with _HoldsLiveTables {
  PlazaBigScreenPanel _panel = PlazaBigScreenPanel.info;
  Timer? _rotate;

  @override
  void initState() {
    super.initState();
    holdLiveTables();
    if (plazaScreensLive) {
      _rotate = Timer.periodic(plazaBigScreenDwell, (_) => _next());
    }
  }

  @override
  void dispose() {
    _rotate?.cancel();
    dropLiveTables();
    super.dispose();
  }

  void _next() {
    if (!mounted) return;
    setState(() => _panel = plazaNextPanel(_panel));
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      key: const ValueKey('plaza-big-screen'),
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (_panel == PlazaBigScreenPanel.liveGames &&
            widget.onOpenArcade != null &&
            plazaScreenTables(live.tables).any((t) => t.started)) {
          widget.onOpenArcade!();
          return;
        }
        _rotate?.cancel();
        if (plazaScreensLive) {
          _rotate = Timer.periodic(plazaBigScreenDwell, (_) => _next());
        }
        _next();
      },
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: _bezel,
          borderRadius: BorderRadius.circular(8),
          boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 8)],
        ),
        child: Container(
          padding: const EdgeInsets.fromLTRB(8, 5, 8, 6),
          decoration: BoxDecoration(
            color: _glass.withValues(alpha: 0.94),
            borderRadius: BorderRadius.circular(5),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Scale the tab titles down rather than overflow on a
              // narrow phone (360 px wide overflowed by 23 px).
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final p in PlazaBigScreenPanel.values)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: Text(
                          plazaPanelTitle(p),
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: p == _panel
                                ? FontWeight.bold
                                : FontWeight.normal,
                            color: p == _panel ? _teal : Colors.white38,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 3),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 400),
                child: KeyedSubtree(
                  key: ValueKey('big-screen-${_panel.name}'),
                  child: _body(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _line(String text, {Color color = Colors.white, bool bold = false}) =>
      Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11,
          height: 1.3,
          color: color,
          fontWeight: bold ? FontWeight.bold : FontWeight.normal,
        ),
      );

  Widget _body() {
    switch (_panel) {
      case PlazaBigScreenPanel.info:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _line('Welcome to Halo Plaza', bold: true),
            _line(
              'The Arcade: $arcadeAddressLabel',
              color: Colors.white70,
            ),
            _line(
              'Spades plays at Cabinet 04 · skills earn while away',
              color: Colors.white70,
            ),
          ],
        );
      case PlazaBigScreenPanel.liveGames:
        final games = [
          for (final t in plazaScreenTables(live.tables))
            if (t.started) t,
        ];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (live.error != null)
              _line(live.error!, color: Colors.orangeAccent)
            else if (games.isEmpty)
              _line(
                'No live games on this Wi-Fi right now.',
                color: Colors.white70,
              )
            else ...[
              for (final t in games.take(2))
                _line(
                  '● LIVE  ${_tableTitle(t)} · Spades',
                  color: Colors.redAccent.shade100,
                ),
              _line('Tap to walk to the Arcade and watch', color: _teal),
            ],
          ],
        );
      case PlazaBigScreenPanel.events:
        final evs = live.events;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (evs.isEmpty)
              _line(
                'Nothing has happened on this Wi-Fi yet.',
                color: Colors.white70,
              )
            else
              for (final e in evs.take(3))
                _line('${e.text} · ${_ago(e.at)}', color: Colors.white70),
          ],
        );
    }
  }
}

/// The screens on the Arcade floor. Live tables on this Wi-Fi come first
/// (each screen follows its game move by move); with none, one screen runs
/// the bot demo so the Arcade is never dark.
class ArcadeScreens extends StatefulWidget {
  const ArcadeScreens({super.key, this.maxLive = 3});

  /// Most live tables shown at once (each one is a spectator link).
  final int maxLive;

  @override
  State<ArcadeScreens> createState() => _ArcadeScreensState();
}

class _ArcadeScreensState extends State<ArcadeScreens> with _HoldsLiveTables {
  @override
  void initState() {
    super.initState();
    holdLiveTables();
  }

  @override
  void dispose() {
    dropLiveTables();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final games = [
      for (final t in plazaScreenTables(live.tables))
        if (t.started) t,
    ].take(widget.maxLive).toList();
    return SizedBox(
      height: 172,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final t in games)
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: _LiveTableScreen(key: ValueKey(t.tableId), listing: t),
            ),
          if (games.isEmpty)
            const Padding(
              padding: EdgeInsets.only(right: 10),
              child: _DemoScreen(),
            ),
        ],
      ),
    );
  }
}

/// The glass and bezel every Arcade screen shares.
Widget _arcadeFrame({
  required Key key,
  required String badge,
  required Color badgeColor,
  required String title,
  required Widget body,
  required String footer,
  required VoidCallback onTap,
}) {
  return GestureDetector(
    key: key,
    onTap: onTap,
    child: Container(
      width: 232,
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: _bezel,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
        decoration: BoxDecoration(
          color: _glass,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  decoration: BoxDecoration(
                    color: badgeColor,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    badge,
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: Colors.black,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Expanded(child: body),
            Text(
              footer,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: _teal),
            ),
          ],
        ),
      ),
    ),
  );
}

/// A small picture of a table for a screen: both scores, the trick on the
/// felt, and who is on turn. Public facts only.
class _MiniTable extends StatelessWidget {
  const _MiniTable({required this.state, required this.nameOf});

  final SpadesTableState state;
  final String Function(int seat) nameOf;

  @override
  Widget build(BuildContext context) {
    final st = state;
    final plays = {for (final p in st.trick?.plays ?? const []) p.seat: p.card};
    String cardText(sp.Card c) {
      const ranks = {11: 'J', 12: 'Q', 13: 'K', 14: 'A'};
      return '${ranks[c.rank] ?? c.rank}${const ['♣', '♦', '♥', '♠'][c.suit.index]}';
    }

    Widget seatSpot(int seat) {
      final c = plays[seat];
      final onTurn = st.turn == seat;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            nameOf(seat),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 9,
              color: onTurn ? const Color(0xFFFFD54F) : Colors.white60,
            ),
          ),
          Container(
            width: 26,
            height: 18,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: c == null ? Colors.white10 : Colors.white,
              borderRadius: BorderRadius.circular(3),
            ),
            child: c == null
                ? null
                : Text(
                    cardText(c),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color:
                          c.suit == sp.Suit.hearts || c.suit == sp.Suit.diamonds
                          ? const Color(0xFFD32F2F)
                          : Colors.black,
                    ),
                  ),
          ),
        ],
      );
    }

    return Column(
      children: [
        Text(
          'A ${st.scores[0]} · B ${st.scores[1]}  ·  Hand ${st.handNumber}',
          style: const TextStyle(fontSize: 11, color: Colors.white70),
        ),
        const SizedBox(height: 2),
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF113528),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Stack(
              children: [
                Align(alignment: Alignment.topCenter, child: seatSpot(2)),
                Align(alignment: Alignment.centerLeft, child: seatSpot(1)),
                Align(alignment: Alignment.centerRight, child: seatSpot(3)),
                Align(alignment: Alignment.bottomCenter, child: seatSpot(0)),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

String _seatName(SpadesLobby? lobby, int seat) {
  final s = lobby?.seats[seat];
  if (s == null || s.isOpen) return 'Seat ${seat + 1}';
  if (s.kind == SpadesSeatKind.bot) return 'Bot';
  return s.name.isEmpty ? 'Seat ${seat + 1}' : s.name;
}

/// Walks up to [listing]'s table: connects as a spectator and opens the
/// read-only table with its chat.
Future<void> walkUpToTable(BuildContext context, TableListing listing) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger?.showSnackBar(
    SnackBar(
      content: Text('Walking up to ${_tableTitle(listing)}…'),
      duration: const Duration(seconds: 2),
    ),
  );
  try {
    final name = await SpadesPlayerProfile.loadName();
    final id = await SpadesPlayerProfile.identity(name);
    final w = SpadesTableWatcher(
      identity: id,
      transport: LanSpadesTransport(id),
      endpoint: listing.endpoint,
      expectHostKey: listing.hostKey,
      tableId: listing.tableId,
    );
    await w.watch();
    if (!context.mounted) {
      await w.dispose();
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => SpadesTableScreen.watch(watcher: w)),
    );
  } catch (e) {
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          e is SpadesNetError ? e.message : "Couldn't reach that table.",
        ),
      ),
    );
  }
}

/// A screen following one live table, move by move, as a spectator.
class _LiveTableScreen extends StatefulWidget {
  const _LiveTableScreen({super.key, required this.listing});

  final TableListing listing;

  @override
  State<_LiveTableScreen> createState() => _LiveTableScreenState();
}

class _LiveTableScreenState extends State<_LiveTableScreen> {
  SpadesTableWatcher? _w;
  StreamSubscription<void>? _sub;
  String? _error;

  @override
  void initState() {
    super.initState();
    _connect();
  }

  Future<void> _connect() async {
    try {
      final name = await SpadesPlayerProfile.loadName();
      final id = await SpadesPlayerProfile.identity(name);
      final w = SpadesTableWatcher(
        identity: id,
        transport: LanSpadesTransport(id),
        endpoint: widget.listing.endpoint,
        expectHostKey: widget.listing.hostKey,
        tableId: widget.listing.tableId,
      );
      if (!mounted) return;
      _w = w;
      _sub = w.changes.listen((_) {
        if (mounted) setState(() {});
      });
      await w.watch();
    } catch (e) {
      if (mounted) {
        final msg = e is SpadesNetError ? e.message : '';
        setState(
          () => _error =
              msg == 'That is the host phone.' ||
                  msg == 'You have a seat at this table.'
              ? "You're playing at this table."
              : msg.isNotEmpty
              ? msg
              : "Can't reach this table.",
        );
      }
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    unawaited(_w?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = _w;
    final st = w?.state;
    final Widget body;
    if (_error != null) {
      body = Center(
        child: Text(
          _error!,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 11, color: Colors.orangeAccent),
        ),
      );
    } else if (st == null) {
      body = const Center(
        child: Text(
          'Tuning in…',
          style: TextStyle(fontSize: 11, color: Colors.white60),
        ),
      );
    } else {
      body = _MiniTable(state: st, nameOf: (s) => _seatName(w!.lobby, s));
    }
    return _arcadeFrame(
      key: ValueKey('arcade-screen-${widget.listing.tableId}'),
      badge: 'LIVE',
      badgeColor: Colors.redAccent.shade100,
      title: '${_tableTitle(widget.listing)} · Spades',
      body: body,
      footer: 'Walk up: tap to watch · read-only',
      onTap: () => walkUpToTable(context, widget.listing),
    );
  }
}

/// The Arcade's attract screen: four bots playing on this phone, game after
/// game, labelled as a demo.
class _DemoScreen extends StatefulWidget {
  const _DemoScreen();

  @override
  State<_DemoScreen> createState() => _DemoScreenState();
}

class _DemoScreenState extends State<_DemoScreen> {
  final SpadesDemoTable _demo = SpadesDemoTable();
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (!plazaScreensLive) return;
    _timer = Timer.periodic(const Duration(milliseconds: 700), (_) {
      if (!mounted) return;
      setState(_demo.step);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _arcadeFrame(
      key: const ValueKey('arcade-screen-demo'),
      badge: 'DEMO',
      badgeColor: Colors.white70,
      title: 'Spades · 4 bots',
      body: _MiniTable(
        state: _demo.view,
        nameOf: (s) => const ['South', 'West', 'North', 'East'][s],
      ),
      footer: 'Live tables on this Wi-Fi show here',
      onTap: () => ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text(
            'This screen is a demo: four bots on this phone. When someone '
            'hosts a Spades table on this Wi-Fi, its game shows here and you '
            'can walk up and watch.',
          ),
        ),
      ),
    );
  }
}
