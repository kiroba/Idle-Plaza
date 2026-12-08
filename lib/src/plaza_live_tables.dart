/// What the Plaza's screens show, in plain Dart (no Flutter).
///
/// Ruled design (Dec 7, 2026): spectating happens on the screens in the
/// Plaza. The big central screen rotates Info / Live games / Events; the
/// Arcade screens show games playing uninterrupted; a Halo walks up to a
/// table in the Arcade and watches the live game.
///
/// * [PlazaLiveTables] listens for the Spades tables announced on this
///   Wi-Fi (the signed LAN listings, UDP 5079) while a Plaza view is on
///   screen, and keeps a short feed of what happened ([PlazaEvent]).
/// * [SpadesDemoTable] is the Arcade's attract mode: four bots playing a
///   real game on this phone, round after round, for a screen with no live
///   table to show. It is labelled as a demo wherever it is drawn.
library plaza_live_tables;

import 'dart:async';
import 'dart:math' as math;

import 'spades/bot.dart';
import 'spades/game.dart';
import 'spades/net/lan_discovery.dart';
import 'spades/net/lobby.dart';
import 'spades/net/table_state.dart';
import 'spades/session.dart';

/// Panels on the big central screen, in rotation order.
enum PlazaBigScreenPanel { info, liveGames, events }

String plazaPanelTitle(PlazaBigScreenPanel p) => switch (p) {
  PlazaBigScreenPanel.info => 'Info',
  PlazaBigScreenPanel.liveGames => 'Live games',
  PlazaBigScreenPanel.events => 'Events',
};

/// How long each panel stays up before the next rotates in.
const Duration plazaBigScreenDwell = Duration(seconds: 7);

/// The panel after [p].
PlazaBigScreenPanel plazaNextPanel(PlazaBigScreenPanel p) =>
    PlazaBigScreenPanel.values[(p.index + 1) %
        PlazaBigScreenPanel.values.length];

/// One thing that happened on this Wi-Fi, for the Events panel.
class PlazaEvent {
  const PlazaEvent(this.at, this.text);
  final DateTime at;
  final String text;
}

/// How many events the feed keeps.
const int plazaEventLimit = 12;

String _tableName(TableListing t) =>
    t.hostName.isEmpty ? 'A Spades table' : "${t.hostName}'s Spades table";

/// What changed between two snapshots of the tables heard: a table opened,
/// went live, or closed. Newest last.
List<PlazaEvent> plazaTableEvents(
  List<TableListing> before,
  List<TableListing> after,
  DateTime now,
) {
  final was = {for (final t in before) t.tableId: t};
  final isNow = {for (final t in after) t.tableId: t};
  final out = <PlazaEvent>[];
  for (final t in after) {
    final old = was[t.tableId];
    if (old == null) {
      out.add(
        PlazaEvent(
          now,
          t.started
              ? '${_tableName(t)} is live in the Arcade'
              : '${_tableName(t)} opened · ${t.openSeats} open '
                    'seat${t.openSeats == 1 ? '' : 's'}',
        ),
      );
    } else if (!old.started && t.started) {
      out.add(PlazaEvent(now, '${_tableName(t)} started · watch it live'));
    }
  }
  for (final t in before) {
    if (!isNow.containsKey(t.tableId)) {
      out.add(PlazaEvent(now, '${_tableName(t)} closed'));
    }
  }
  return out;
}

/// The tables a screen can show live: started games (watchable) first,
/// then open tables. Private tables need their code, so a screen can't
/// show them; they are left out.
List<TableListing> plazaScreenTables(List<TableListing> all) {
  final open = [
    for (final t in all)
      if (!t.codeRequired) t,
  ];
  open.sort((a, b) {
    if (a.started != b.started) return a.started ? -1 : 1;
    return a.tableId.compareTo(b.tableId);
  });
  return open;
}

/// The Spades tables heard on this Wi-Fi, shared by every Plaza screen.
/// Screens [acquire] it while they are visible and [release] it after; the
/// LAN listener runs only while at least one screen holds it.
class PlazaLiveTables {
  PlazaLiveTables({SpadesLanBrowser Function()? browser})
    : _makeBrowser = browser ?? (() => SpadesLanBrowser());

  /// The app's one instance.
  static final PlazaLiveTables instance = PlazaLiveTables();

  final SpadesLanBrowser Function() _makeBrowser;
  SpadesLanBrowser? _browser;
  StreamSubscription<List<TableListing>>? _sub;
  int _users = 0;
  List<TableListing> _tables = const [];
  final List<PlazaEvent> _events = [];
  final _changes = StreamController<void>.broadcast();
  bool _listening = false;
  String? _error;

  /// Every table heard (open and live).
  List<TableListing> get tables => _tables;

  /// Recent events, newest first.
  List<PlazaEvent> get events => List.unmodifiable(_events.reversed);
  bool get listening => _listening;

  /// Why the Plaza can't hear tables on this network, if it can't.
  String? get error => _error;
  Stream<void> get changes => _changes.stream;

  Future<void> acquire() async {
    _users++;
    if (_browser != null) return;
    final b = _makeBrowser();
    _browser = b;
    try {
      await b.start();
      _listening = true;
      _error = null;
      _sub = b.tables.listen(_onTables);
    } catch (_) {
      _browser = null;
      _listening = false;
      _error = "Can't hear tables on this Wi-Fi.";
    }
    _changed();
  }

  Future<void> release() async {
    if (_users > 0) _users--;
    if (_users > 0) return;
    await _sub?.cancel();
    _sub = null;
    final b = _browser;
    _browser = null;
    _listening = false;
    await b?.stop();
  }

  void _onTables(List<TableListing> next) {
    final evs = plazaTableEvents(_tables, next, DateTime.now());
    _events.addAll(evs);
    if (_events.length > plazaEventLimit) {
      _events.removeRange(0, _events.length - plazaEventLimit);
    }
    _tables = next;
    _changed();
  }

  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }
}

/// The Arcade's attract mode: four bots playing real Spades on this phone,
/// one move per [step], a new game after each game over. Nothing here is a
/// live table; screens label it "Demo".
class SpadesDemoTable {
  SpadesDemoTable({math.Random? random, this.bot = const HeuristicBot()})
    : _r = random ?? math.Random() {
    _deal();
  }

  final math.Random _r;
  final SpadesBot bot;
  late SpadesSession _s;
  int _seq = 0;
  int _games = 0;

  /// Games finished so far (the demo loops forever).
  int get gamesPlayed => _games;

  /// The table as a spectator sees it: public facts only.
  SpadesTableState get view =>
      SpadesTableState.forSpectator(_s.game, seq: _seq);

  void _deal() {
    _s = SpadesSession(
      seed: _r.nextInt(1 << 31),
      firstDealer: _r.nextInt(4),
      bots: List.filled(4, bot),
    );
  }

  /// One move: a bid, a card, the next hand, or a new game.
  void step() {
    _seq++;
    final g = _s.game;
    switch (g.phase) {
      case SpadesPhase.gameOver:
        _games++;
        _deal();
      case SpadesPhase.handOver:
        _s.nextHand();
      case SpadesPhase.bidding:
        final seat = g.currentTurn!;
        _s.bid(seat, bot.chooseBid(SpadesBotView.of(g, seat)));
      case SpadesPhase.playing:
        final seat = g.currentTurn!;
        _s.play(seat, bot.choosePlay(SpadesBotView.of(g, seat)));
    }
  }
}
