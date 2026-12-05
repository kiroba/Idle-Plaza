/// One table of Spades for the app: you in seat 0, bots in seats 1-3, plus a
/// move log that saves the game as text and rebuilds it by replay.
///
/// Plain Dart, no Flutter. The table screen drives it; tests drive it too.
library spades_session;

import 'dart:convert';
import 'dart:math' as math;

import 'bot.dart';
import 'cards.dart';
import 'game.dart';
import 'rules.dart';
import 'scoring.dart';

/// A save slot for one game, as text. The app backs it with the Idle Plaza
/// key-value store; tests use [MemorySpadesSaveSlot].
abstract class SpadesSaveSlot {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> clear();
}

/// An in-memory slot (tests, and a fallback when there is no storage).
class MemorySpadesSaveSlot implements SpadesSaveSlot {
  MemorySpadesSaveSlot([this.value]);

  String? value;

  @override
  Future<String?> read() async => value;

  @override
  Future<void> write(String value) async => this.value = value;

  @override
  Future<void> clear() async => value = null;
}

/// A game in progress: the engine, the bots, and every move made so far.
///
/// The deal comes from [seed], so the seed plus the move list rebuilds the
/// exact same game ([encode] / [decode]). Bot decisions are not re-run on
/// replay: the moves they made are in the log.
class SpadesSession {
  SpadesSession({
    required this.seed,
    this.firstDealer = 0,
    this.rules = SpadesRules.standard,
    List<SpadesBot>? bots,
  }) : game = SpadesGame(rules: rules, seed: seed, firstDealer: firstDealer),
       bots =
           bots ??
           const [_human, HeuristicBot(), HeuristicBot(), HeuristicBot()];

  /// A new table with a fresh random deal and a random first dealer.
  factory SpadesSession.fresh({math.Random? random}) {
    final r = random ?? math.Random.secure();
    return SpadesSession(seed: r.nextInt(1 << 32), firstDealer: r.nextInt(4));
  }

  /// The seat the person at this phone plays.
  static const int humanSeat = 0;

  /// Save format version. Bump it if the move codes or the rules change;
  /// [decode] drops saves from other versions instead of misreading them.
  static const int saveVersion = 1;

  static const HeuristicBot _human = HeuristicBot();

  final int seed;
  final int firstDealer;

  /// House rules for this table. The save format does not carry them, so
  /// [decode] rebuilds with the standard rules unless told otherwise.
  final SpadesRules rules;
  final SpadesGame game;

  /// The bot for each seat. Seat 0's entry is only used for the bid hint.
  final List<SpadesBot> bots;

  final List<String> _moves = [];

  /// Every move so far: `b<seat>:<bid>`, `p<seat>:<card>`, or `n` (next hand).
  List<String> get moves => List.unmodifiable(_moves);

  SpadesPhase get phase => game.phase;

  bool get isHumanTurn => game.currentTurn == humanSeat;

  /// Whether a bot has to act now (bidding or playing, not your turn).
  bool get botToAct =>
      (game.phase == SpadesPhase.bidding ||
          game.phase == SpadesPhase.playing) &&
      game.currentTurn != null &&
      game.currentTurn != humanSeat;

  /// What the bot would bid with your hand. Only meaningful on your bid.
  int suggestedBid([int seat = humanSeat]) =>
      bots[seat].chooseBid(SpadesBotView.of(game, seat));

  void bid(int seat, int n) {
    game.bid(seat, n);
    _moves.add('b$seat:$n');
  }

  /// Plays [card] for [seat]. Returns the trick when this card completed it.
  Trick? play(int seat, Card card) {
    final trick = game.play(seat, card);
    _moves.add('p$seat:${card.code}');
    return trick;
  }

  void nextHand() {
    game.startNextHand();
    _moves.add('n');
  }

  /// One bot move for the seat on turn. Returns the trick if it completed
  /// one. Throws [StateError] when no bot is on turn.
  Trick? stepBot() {
    if (!botToAct) throw StateError('no bot to act (phase ${game.phase})');
    final seat = game.currentTurn!;
    final view = SpadesBotView.of(game, seat);
    if (game.phase == SpadesPhase.bidding) {
      bid(seat, bots[seat].chooseBid(view));
      return null;
    }
    return play(seat, bots[seat].choosePlay(view));
  }

  String encode() => jsonEncode({
    'v': saveVersion,
    'seed': seed,
    'dealer': firstDealer,
    'moves': _moves,
  });

  /// Rebuilds a saved game by replaying its moves on the same deal. Returns
  /// null for no save, a save from another version, or anything that does
  /// not replay cleanly (never a half-built game).
  static SpadesSession? decode(
    String? raw, {
    List<SpadesBot>? bots,
    SpadesRules rules = SpadesRules.standard,
  }) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final m = jsonDecode(raw);
      if (m is! Map || m['v'] != saveVersion) return null;
      final s = SpadesSession(
        seed: m['seed'] as int,
        firstDealer: m['dealer'] as int,
        rules: rules,
        bots: bots,
      );
      for (final move in (m['moves'] as List).cast<String>()) {
        s._apply(move);
      }
      return s;
    } catch (_) {
      return null;
    }
  }

  void _apply(String move) {
    if (move == 'n') return nextHand();
    final colon = move.indexOf(':');
    if (colon < 2) throw FormatException('bad move $move');
    final seat = int.parse(move.substring(1, colon));
    final arg = move.substring(colon + 1);
    switch (move[0]) {
      case 'b':
        bid(seat, int.parse(arg));
      case 'p':
        play(seat, Card.parse(arg));
      default:
        throw FormatException('bad move $move');
    }
  }
}

/// Plain-words lines for one team's hand result, for the hand-over summary.
/// [team] 0 is you and your partner. [nameOf] names a seat (defaults to
/// [seatName]; an online table passes the players' names).
List<String> describeTeamHand(
  TeamHandScore t,
  List<int> bids,
  List<int> tricks,
  SpadesRules rules, {
  String Function(int seat) nameOf = seatName,
}) {
  String pts(int n) => n >= 0 ? '+$n' : '$n';
  final seats = [t.team, t.team + 2];
  final lines = <String>[];
  if (t.contract > 0) {
    lines.add(
      'Contract ${t.contract}, took ${t.contractTricks}: '
      '${t.made ? 'made' : 'set'} ${pts(t.contractPoints)}',
    );
  } else {
    lines.add('No contract (both nil)');
  }
  for (final s in seats) {
    if (rules.isNil(bids[s])) {
      final made = tricks[s] == 0;
      lines.add(
        '${nameOf(s)} nil ${made ? 'made' : 'failed'} '
        '${pts(made ? rules.nilBonus : -rules.nilPenalty)}',
      );
    }
  }
  if (t.bagsTaken > 0) {
    lines.add('Bags +${t.bagsTaken} (${pts(t.bagPointsEarned)})');
  }
  if (t.bagPenalties > 0) {
    lines.add('Bag penalty x${t.bagPenalties}: -${t.bagPenaltyPoints}');
  }
  lines.add('Hand ${pts(t.points)} · bags now ${t.bagsAfter}');
  return lines;
}

/// The name shown for a seat at the table (you at the bottom, partner at
/// the top, opponents left and right).
String seatName(int seat) => const ['You', 'West', 'Partner', 'East'][seat];
