/// The Spades game state machine: deal, bid, play tricks, score, repeat.
///
/// Plain Dart, no Flutter. A UI drives it with [SpadesGame.bid],
/// [SpadesGame.play] and [SpadesGame.startNextHand], and reads everything it
/// shows from the getters. Illegal moves throw [SpadesIllegalMove].
library spades_game;

import 'cards.dart';
import 'rng.dart';
import 'rules.dart';
import 'scoring.dart';

enum SpadesPhase { bidding, playing, handOver, gameOver }

/// Thrown when a move breaks the rules or comes at the wrong time.
class SpadesIllegalMove implements Exception {
  SpadesIllegalMove(this.message);
  final String message;
  @override
  String toString() => 'SpadesIllegalMove: $message';
}

/// One card played into a trick.
class TrickPlay {
  const TrickPlay(this.seat, this.card);
  final int seat;
  final Card card;
  @override
  String toString() => '$seat:$card';
}

/// A trick in progress or finished.
class Trick {
  Trick(this.leader);

  final int leader;
  final List<TrickPlay> _plays = [];
  int? _winner;

  List<TrickPlay> get plays => List.unmodifiable(_plays);
  bool get isComplete => _plays.length == SpadesRules.players;
  Suit? get ledSuit => _plays.isEmpty ? null : _plays.first.card.suit;

  /// The winning seat once complete.
  int? get winner => _winner;

  /// The seat winning so far, or null if nothing has been played.
  int? get currentWinner => _plays.isEmpty ? null : trickWinner(_plays).seat;

  @override
  String toString() => 'Trick(lead $leader: ${_plays.join(' ')})';
}

/// The play that wins [plays]: the highest spade, otherwise the highest card
/// of the suit led.
TrickPlay trickWinner(List<TrickPlay> plays) {
  if (plays.isEmpty) throw ArgumentError('empty trick');
  var best = plays.first;
  for (final p in plays.skip(1)) {
    final c = p.card;
    final b = best.card;
    if (c.isSpade && !b.isSpade) {
      best = p;
    } else if (c.suit == b.suit && c.rank > b.rank) {
      // Same suit as the best so far (both spades, or both the led suit).
      best = p;
    }
    // Any other card (off-suit, not a spade) can't win.
  }
  return best;
}

/// Everything that happened in one finished hand.
class HandResult {
  const HandResult({
    required this.handNumber,
    required this.dealer,
    required this.bids,
    required this.tricks,
    required this.teams,
    required this.scoresAfter,
  });

  final int handNumber;
  final int dealer;
  final List<int> bids;
  final List<int> tricks;

  /// Index 0 = seats 0 & 2, index 1 = seats 1 & 3.
  final List<TeamHandScore> teams;
  final List<int> scoresAfter;
}

class SpadesGame {
  /// A new game with a deterministic deal from [seed]. [firstDealer] deals
  /// the first hand; the seat on the dealer's left bids and leads first.
  SpadesGame({
    this.rules = SpadesRules.standard,
    required this.seed,
    int firstDealer = 0,
  }) : _rng = SpadesRng(seed),
       _dealer = firstDealer % SpadesRules.players {
    _dealHand(null);
  }

  /// A game whose first hand uses the given [hands] (13 distinct cards each).
  /// For tests, puzzles and replays. Later hands are dealt from [seed].
  SpadesGame.fromHands(
    List<List<Card>> hands, {
    this.rules = SpadesRules.standard,
    this.seed = 0,
    int dealer = 0,
  }) : _rng = SpadesRng(seed),
       _dealer = dealer % SpadesRules.players {
    if (hands.length != SpadesRules.players) {
      throw ArgumentError('need ${SpadesRules.players} hands');
    }
    final all = <Card>{};
    for (final h in hands) {
      if (h.length != SpadesRules.cardsPerPlayer) {
        throw ArgumentError(
          'each hand needs ${SpadesRules.cardsPerPlayer} '
          'cards',
        );
      }
      all.addAll(h);
    }
    if (all.length != 52) throw ArgumentError('hands must not share cards');
    _dealHand(hands);
  }

  final SpadesRules rules;
  final int seed;
  final SpadesRng _rng;

  SpadesPhase _phase = SpadesPhase.bidding;
  int _dealer;
  int _handNumber = 0;
  int? _turn;
  final List<List<Card>> _hands = List.generate(4, (_) => <Card>[]);
  final List<int?> _bids = List.filled(4, null);
  final List<int> _tricksTaken = List.filled(4, 0);
  final List<Trick> _completedTricks = [];
  Trick? _currentTrick;
  bool _spadesBroken = false;
  final List<int> _scores = [0, 0];
  final List<int> _bags = [0, 0];
  final List<HandResult> _handHistory = [];
  int? _winningTeam;

  static int teamOf(int seat) => seat % 2;
  static int partnerOf(int seat) => (seat + 2) % 4;
  static int leftOf(int seat) => (seat + 1) % 4;

  // ---- Read-only state -------------------------------------------------

  SpadesPhase get phase => _phase;
  int get dealer => _dealer;

  /// 1-based number of the current (or just finished) hand.
  int get handNumber => _handNumber;

  /// The seat that must act now, or null in handOver / gameOver.
  int? get currentTurn => _turn;

  /// A sorted copy of [seat]'s cards.
  List<Card> hand(int seat) => List.unmodifiable([..._hands[seat]]..sort());

  /// Bids this hand, null for seats that haven't bid yet.
  List<int?> get bids => List.unmodifiable(_bids);
  List<int> get tricksTaken => List.unmodifiable(_tricksTaken);
  bool get isSpadesBroken => _spadesBroken;

  /// The trick being played, or null between hands.
  Trick? get currentTrick => _currentTrick;

  /// Tricks finished in this hand, oldest first.
  List<Trick> get completedTricks => List.unmodifiable(_completedTricks);

  /// Running scores: index 0 = seats 0 & 2, index 1 = seats 1 & 3.
  List<int> get scores => List.unmodifiable(_scores);
  List<int> get bags => List.unmodifiable(_bags);

  /// Results of every finished hand, oldest first.
  List<HandResult> get handHistory => List.unmodifiable(_handHistory);
  HandResult? get lastHandResult =>
      _handHistory.isEmpty ? null : _handHistory.last;

  /// 0 or 1 once the game is over.
  int? get winningTeam => _winningTeam;

  /// Every card played so far this hand, in order.
  List<Card> get playedCards => [
    for (final t in _completedTricks) ...t._plays.map((p) => p.card),
    if (_currentTrick != null) ..._currentTrick!._plays.map((p) => p.card),
  ];

  // ---- Moves -----------------------------------------------------------

  /// The cards [seat] may play right now (empty when it isn't their turn).
  List<Card> legalPlays(int seat) {
    if (_phase != SpadesPhase.playing || seat != _turn) return const [];
    final hand = _hands[seat];
    final trick = _currentTrick!;
    final led = trick.ledSuit;
    List<Card> out;
    if (led == null) {
      final nonSpades = hand.where((c) => !c.isSpade).toList();
      out = (!rules.spadesMustBeBroken || _spadesBroken || nonSpades.isEmpty)
          ? [...hand]
          : nonSpades;
    } else {
      final follow = hand.where((c) => c.suit == led).toList();
      out = follow.isNotEmpty ? follow : [...hand];
    }
    out.sort();
    return List.unmodifiable(out);
  }

  /// [seat] bids [n] tricks (0 = nil).
  void bid(int seat, int n) {
    if (_phase != SpadesPhase.bidding) {
      throw SpadesIllegalMove('not bidding now (phase $_phase)');
    }
    if (seat != _turn) throw SpadesIllegalMove('seat $seat bid out of turn');
    if (!rules.isLegalBid(n)) throw SpadesIllegalMove('illegal bid $n');
    _bids[seat] = n;
    if (_bids.every((b) => b != null)) {
      _phase = SpadesPhase.playing;
      _turn = leftOf(_dealer);
      _currentTrick = Trick(_turn!);
    } else {
      _turn = leftOf(seat);
    }
  }

  /// [seat] plays [card]. Returns the trick if this card completed it.
  Trick? play(int seat, Card card) {
    if (_phase != SpadesPhase.playing) {
      throw SpadesIllegalMove('not playing now (phase $_phase)');
    }
    if (seat != _turn) throw SpadesIllegalMove('seat $seat played out of turn');
    if (!_hands[seat].contains(card)) {
      throw SpadesIllegalMove('seat $seat does not hold $card');
    }
    if (!legalPlays(seat).contains(card)) {
      throw SpadesIllegalMove('$card is not a legal play for seat $seat');
    }
    _hands[seat].remove(card);
    final trick = _currentTrick!;
    trick._plays.add(TrickPlay(seat, card));
    if (card.isSpade) _spadesBroken = true;

    if (!trick.isComplete) {
      _turn = leftOf(seat);
      return null;
    }
    final w = trickWinner(trick._plays).seat;
    trick._winner = w;
    _tricksTaken[w]++;
    _completedTricks.add(trick);
    if (_completedTricks.length == SpadesRules.cardsPerPlayer) {
      _currentTrick = null;
      _finishHand();
    } else {
      _turn = w;
      _currentTrick = Trick(w);
    }
    return trick;
  }

  /// Deals the next hand after a hand is over. The dealer moves left.
  void startNextHand() {
    if (_phase != SpadesPhase.handOver) {
      throw SpadesIllegalMove('hand is not over (phase $_phase)');
    }
    _dealer = leftOf(_dealer);
    _dealHand(null);
  }

  // ---- Internals ---------------------------------------------------------

  void _dealHand(List<List<Card>>? fixed) {
    _handNumber++;
    for (var s = 0; s < 4; s++) {
      _hands[s].clear();
      _bids[s] = null;
      _tricksTaken[s] = 0;
    }
    _completedTricks.clear();
    _currentTrick = null;
    _spadesBroken = false;
    if (fixed != null) {
      for (var s = 0; s < 4; s++) {
        _hands[s].addAll(fixed[s]);
      }
    } else {
      final deck = standardDeck();
      _rng.shuffle(deck);
      // Deal one at a time, starting left of the dealer.
      for (var i = 0; i < deck.length; i++) {
        _hands[(_dealer + 1 + i) % 4].add(deck[i]);
      }
    }
    _phase = SpadesPhase.bidding;
    _turn = leftOf(_dealer);
  }

  void _finishHand() {
    final teams = <TeamHandScore>[];
    for (var t = 0; t < 2; t++) {
      final seats = [t, t + 2];
      final r = scoreTeamHand(
        rules: rules,
        team: t,
        bids: [for (final s in seats) _bids[s]!],
        tricks: [for (final s in seats) _tricksTaken[s]],
        bagsBefore: _bags[t],
      );
      _scores[t] += r.points;
      _bags[t] = r.bagsAfter;
      teams.add(r);
    }
    _handHistory.add(
      HandResult(
        handNumber: _handNumber,
        dealer: _dealer,
        bids: List.unmodifiable(_bids.map((b) => b!)),
        tricks: List.unmodifiable(_tricksTaken),
        teams: List.unmodifiable(teams),
        scoresAfter: List.unmodifiable(_scores),
      ),
    );
    _turn = null;
    _winningTeam = decideWinner(rules, _scores);
    _phase = _winningTeam == null ? SpadesPhase.handOver : SpadesPhase.gameOver;
  }
}
