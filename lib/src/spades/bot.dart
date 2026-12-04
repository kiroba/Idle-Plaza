/// Spades bots. A bot sees only a [SpadesBotView]: its own hand plus what
/// every player at the table can see (bids, tricks, cards played). It never
/// sees another seat's cards.
library spades_bot;

import 'cards.dart';
import 'game.dart';
import 'rules.dart';

/// What one seat is allowed to know.
class SpadesBotView {
  SpadesBotView._({
    required this.seat,
    required this.rules,
    required this.hand,
    required this.legal,
    required this.dealer,
    required this.bids,
    required this.tricksTaken,
    required this.currentTrick,
    required this.completedTricks,
    required this.spadesBroken,
    required this.scores,
    required this.bags,
  });

  /// Builds the view for [seat] from a live game.
  factory SpadesBotView.of(SpadesGame game, int seat) => SpadesBotView._(
    seat: seat,
    rules: game.rules,
    hand: game.hand(seat),
    legal: game.legalPlays(seat),
    dealer: game.dealer,
    bids: game.bids,
    tricksTaken: game.tricksTaken,
    currentTrick: game.currentTrick?.plays ?? const [],
    completedTricks: [for (final t in game.completedTricks) t.plays],
    spadesBroken: game.isSpadesBroken,
    scores: game.scores,
    bags: game.bags,
  );

  final int seat;
  final SpadesRules rules;
  final List<Card> hand;
  final List<Card> legal;
  final int dealer;
  final List<int?> bids;
  final List<int> tricksTaken;
  final List<TrickPlay> currentTrick;
  final List<List<TrickPlay>> completedTricks;
  final bool spadesBroken;
  final List<int> scores;
  final List<int> bags;

  int get partner => SpadesGame.partnerOf(seat);

  /// Cards played this hand by anyone, including the current trick.
  Set<Card> get seen => {
    for (final t in completedTricks) ...t.map((p) => p.card),
    ...currentTrick.map((p) => p.card),
  };

  /// Seats known to be out of [suit] (they failed to follow it).
  Set<int> voidSeats(Suit suit) {
    final out = <int>{};
    for (final t in [...completedTricks, currentTrick]) {
      if (t.isEmpty) continue;
      final led = t.first.card.suit;
      if (led != suit) continue;
      for (final p in t.skip(1)) {
        if (p.card.suit != suit) out.add(p.seat);
      }
    }
    return out;
  }
}

/// A Spades player that decides with only its [SpadesBotView].
abstract class SpadesBot {
  /// The bid (0 = nil) for the seat in [view].
  int chooseBid(SpadesBotView view);

  /// A card from [SpadesBotView.legal].
  Card choosePlay(SpadesBotView view);
}

/// A simple, readable heuristic bot.
///
/// Bidding counts sure tricks; play follows a handful of table rules:
/// play low under a partner who is winning, win as cheaply as possible,
/// protect a partner's nil, duck once the contract is made (avoid bags), and
/// lead from long, safe side suits.
class HeuristicBot implements SpadesBot {
  const HeuristicBot();

  // ---- Bidding -----------------------------------------------------------

  /// Estimated tricks for [hand] (exposed for tests and tuning).
  static double estimateTricks(List<Card> hand) {
    List<Card> suit(Suit s) => hand.where((c) => c.suit == s).toList()..sort();
    final spades = suit(Suit.spades);
    final spadeRanks = spades.map((c) => c.rank).toSet();
    var tricks = 0.0;

    // High spades that should win.
    var spadeHonors = 0;
    if (spadeRanks.contains(14)) spadeHonors++;
    if (spadeRanks.contains(13) && spades.length >= 2) spadeHonors++;
    if (spadeRanks.contains(12) && spades.length >= 3) spadeHonors++;
    tricks += spadeHonors;

    // Side-suit aces and kings.
    var lowSpades = spades.length - spadeHonors;
    var ruffs = 0.0;
    for (final s in const [Suit.clubs, Suit.diamonds, Suit.hearts]) {
      final cards = suit(s);
      final ranks = cards.map((c) => c.rank).toSet();
      if (ranks.contains(14)) tricks += cards.length <= 6 ? 1 : 0.5;
      if (ranks.contains(13) && cards.length >= 2 && cards.length <= 5) {
        tricks += ranks.contains(14) ? 1 : 0.6;
      }
      // A queen backed by the ace or king in a 3-4 card suit.
      if (ranks.contains(12) &&
          cards.length >= 3 &&
          cards.length <= 4 &&
          (ranks.contains(14) || ranks.contains(13))) {
        tricks += 0.5;
      }
      // Shortness only helps with spare spades to ruff with.
      if (cards.isEmpty && lowSpades >= 1) {
        final use = lowSpades >= 2 ? 2 : 1;
        ruffs += use * 0.8;
        lowSpades -= use;
      } else if (cards.length == 1 && lowSpades >= 2) {
        ruffs += 0.7;
        lowSpades -= 1;
      }
    }
    tricks += ruffs;

    // Long spades take tricks late.
    if (spades.length >= 4) tricks += (spades.length - 3) * 0.7;
    return tricks;
  }

  /// A hand weak enough to bid nil.
  static bool isNilHand(List<Card> hand) {
    final spades = hand.where((c) => c.isSpade).toList();
    if (spades.length > 3) return false;
    if (spades.any((c) => c.rank >= 11)) return false;
    if (hand.any((c) => c.rank == 14)) return false;
    // A king or queen in a short side suit is hard to duck.
    for (final s in const [Suit.clubs, Suit.diamonds, Suit.hearts]) {
      final cards = hand.where((c) => c.suit == s).toList();
      final high = cards.where((c) => c.rank >= 12).length;
      if (high > 0 && cards.length - high < 2) return false;
    }
    return estimateTricks(hand) < 1.5;
  }

  @override
  int chooseBid(SpadesBotView view) {
    final rules = view.rules;
    final partnerBid = view.bids[view.partner];
    final partnerNil = partnerBid != null && rules.isNil(partnerBid);
    if (rules.allowNil && !partnerNil && isNilHand(view.hand)) return 0;
    var bid = estimateTricks(view.hand).round();
    if (bid < 1) bid = 1;
    if (bid < rules.minBid) bid = rules.minBid;
    if (bid > rules.maxBid) bid = rules.maxBid;
    if (!rules.isLegalBid(bid)) bid = rules.allowNil ? 1 : rules.minBid;
    return bid;
  }

  // ---- Play --------------------------------------------------------------

  @override
  Card choosePlay(SpadesBotView v) {
    final legal = v.legal;
    if (legal.length == 1) return legal.single;
    final rules = v.rules;
    final myBid = v.bids[v.seat] ?? 1;
    final partnerBid = v.bids[v.partner] ?? 1;
    final iAmNil = rules.isNil(myBid);
    final partnerNil = rules.isNil(partnerBid);

    if (iAmNil) return _playNil(v);
    if (partnerNil && v.tricksTaken[v.partner] == 0) {
      return _coverPartnerNil(v);
    }

    // Our contract (non-nil bids) and the tricks that count toward it.
    var contract = 0;
    var won = 0;
    for (final s in [v.seat, v.partner]) {
      final b = v.bids[s] ?? 0;
      if (!rules.isNil(b)) {
        contract += b;
        won += v.tricksTaken[s];
      }
    }
    final made = won >= contract;

    if (v.currentTrick.isEmpty) return made ? _leadLow(v) : _leadToWin(v);
    return made ? _duck(v) : _followToWin(v);
  }

  /// Nil: never win if it can be helped.
  Card _playNil(SpadesBotView v) {
    if (v.currentTrick.isEmpty) return _leadLow(v);
    return _duck(v);
  }

  /// Partner bid nil and hasn't taken a trick: take tricks over them.
  Card _coverPartnerNil(SpadesBotView v) {
    final legal = v.legal;
    final trick = v.currentTrick;
    if (trick.isEmpty) {
      // Lead high so partner can play under it.
      final side = legal.where((c) => !c.isSpade).toList();
      return _highest(side.isNotEmpty ? side : legal);
    }
    final partnerPlayed = trick.any((p) => p.seat == v.partner);
    final winning = trickWinner(trick);
    if (partnerPlayed) {
      if (winning.seat == v.partner) {
        // Rescue partner: beat their card as cheaply as possible.
        final beats = _winners(legal, trick);
        if (beats.isNotEmpty) return _lowest(beats);
      }
      return _lowest(legal);
    }
    // Partner plays after us: win big so partner can duck.
    final beats = _winners(legal, trick);
    if (beats.isNotEmpty) return _highest(beats);
    return _highest(legal);
  }

  /// Lead when we still need tricks.
  Card _leadToWin(SpadesBotView v) {
    final legal = v.legal;
    final seen = v.seen;
    // Cash a boss card in a side suit the opponents can still follow.
    final opponents = {(v.seat + 1) % 4, (v.seat + 3) % 4};
    final bosses = legal
        .where(
          (c) =>
              !c.isSpade &&
              _isBoss(c, v.hand, seen) &&
              v.voidSeats(c.suit).intersection(opponents).isEmpty,
        )
        .toList();
    if (bosses.isNotEmpty) return _highest(bosses);
    // Pull trump with the boss spade when we hold a lot of spades.
    final spades = legal.where((c) => c.isSpade).toList();
    if (spades.length >= 4) {
      final top = _highest(spades);
      if (_isBoss(top, v.hand, seen)) return top;
    }
    return _leadLong(v, opponents);
  }

  /// Lead low from the longest side suit no opponent is known to be out of.
  Card _leadLong(SpadesBotView v, Set<int> opponents) {
    final legal = v.legal;
    Suit? best;
    var bestLen = 0;
    for (final s in const [Suit.clubs, Suit.diamonds, Suit.hearts]) {
      final n = legal.where((c) => c.suit == s).length;
      if (n == 0) continue;
      if (v.voidSeats(s).intersection(opponents).isNotEmpty) continue;
      if (n > bestLen) {
        best = s;
        bestLen = n;
      }
    }
    if (best != null) return _lowest(legal.where((c) => c.suit == best));
    final side = legal.where((c) => !c.isSpade).toList();
    return _lowest(side.isNotEmpty ? side : legal);
  }

  /// Lead when we don't want tricks: the lowest side card we hold.
  Card _leadLow(SpadesBotView v) {
    final side = v.legal.where((c) => !c.isSpade).toList();
    return _lowest(side.isNotEmpty ? side : v.legal);
  }

  /// Follow when we still need tricks.
  Card _followToWin(SpadesBotView v) {
    final legal = v.legal;
    final trick = v.currentTrick;
    final winning = trickWinner(trick);
    final last = trick.length == 3;
    if (winning.seat == v.partner) {
      // Partner is winning: stay low unless partner's card looks beatable.
      final safe =
          last || winning.card.isSpade || _isBoss(winning.card, v.hand, v.seen);
      if (safe) return _lowest(legal);
    }
    final beats = _winners(legal, trick);
    if (beats.isEmpty) return _lowest(legal);
    final cheapest = _lowest(beats);
    if (last) return cheapest;
    // Not last: win only with a card that should hold up.
    // A boss card holds; so does a trump on a side-suit lead (unless someone
    // over-trumps, which we accept).
    final holds = beats.where(
      (c) => _isBoss(c, v.hand, v.seen) || (c.isSpade && !_ledIsSpade(trick)),
    );
    if (holds.isNotEmpty) return _lowest(holds);
    // Otherwise a cheap win is still worth trying in third seat.
    if (trick.length == 2) return cheapest;
    return _lowest(legal);
  }

  /// Play to lose the trick, shedding the highest card that still loses.
  Card _duck(SpadesBotView v) {
    final legal = v.legal;
    final trick = v.currentTrick;
    if (trick.isEmpty) return _leadLow(v);
    final winning = trickWinner(trick);
    final losers = legal
        .where(
          (c) =>
              trickWinner([...trick, TrickPlay(v.seat, c)]).seat ==
              winning.seat,
        )
        .toList();
    if (losers.isNotEmpty) {
      final side = losers.where((c) => !c.isSpade).toList();
      return _highest(side.isNotEmpty ? side : losers);
    }
    // Every card wins: win with the highest to get rid of it, but keep
    // spades for later if a side card does the job.
    final side = legal.where((c) => !c.isSpade).toList();
    return _highest(side.isNotEmpty ? side : legal);
  }

  // ---- Helpers -----------------------------------------------------------

  static bool _ledIsSpade(List<TrickPlay> trick) =>
      trick.isNotEmpty && trick.first.card.isSpade;

  /// Cards in [legal] that would win [trick] as it stands.
  static List<Card> _winners(List<Card> legal, List<TrickPlay> trick) {
    final seat = -1;
    return legal
        .where((c) => trickWinner([...trick, TrickPlay(seat, c)]).seat == seat)
        .toList();
  }

  /// No unseen card of the same suit outranks [card].
  static bool _isBoss(Card card, List<Card> hand, Set<Card> seen) {
    for (var r = card.rank + 1; r <= 14; r++) {
      final higher = Card(card.suit, r);
      if (!seen.contains(higher) && !hand.contains(higher)) return false;
    }
    return true;
  }

  /// Lowest by rank, with spades counted above every side card.
  static Card _lowest(Iterable<Card> cards) =>
      cards.reduce((a, b) => _value(b) < _value(a) ? b : a);

  static Card _highest(Iterable<Card> cards) =>
      cards.reduce((a, b) => _value(b) > _value(a) ? b : a);

  static int _value(Card c) => c.rank + (c.isSpade ? 20 : 0);
}

/// Runs bots for every seat until the game ends. Returns the winning team.
/// An illegal bot move throws [SpadesIllegalMove] from the engine; a game
/// that runs past [maxHands] throws [StateError] (a guard for tests).
int playBotGame(SpadesGame game, List<SpadesBot> bots, {int maxHands = 200}) {
  if (bots.length != SpadesRules.players) {
    throw ArgumentError('need ${SpadesRules.players} bots');
  }
  while (game.phase != SpadesPhase.gameOver) {
    if (game.handNumber > maxHands) {
      throw StateError('game did not end within $maxHands hands');
    }
    switch (game.phase) {
      case SpadesPhase.bidding:
        final s = game.currentTurn!;
        game.bid(s, bots[s].chooseBid(SpadesBotView.of(game, s)));
      case SpadesPhase.playing:
        final s = game.currentTurn!;
        game.play(s, bots[s].choosePlay(SpadesBotView.of(game, s)));
      case SpadesPhase.handOver:
        game.startNextHand();
      case SpadesPhase.gameOver:
        break;
    }
  }
  return game.winningTeam!;
}
