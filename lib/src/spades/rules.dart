/// House-rules config for Spades. Defaults are the standard partnership game.
library spades_rules;

/// Every rule value the engine reads. Change a field to add a house rule
/// without touching the engine. Defaults:
///
/// * 4 players, fixed partners (seats 0 & 2 vs 1 & 3), 13 cards each.
/// * Bids 0..13, where 0 means nil ([allowNil]).
/// * Made contract: [contractPointsPerTrick] x bid, plus [bagPoints] per
///   overtrick (bag). Set: minus [setPointsPerTrick] x bid.
/// * Nil made: +[nilBonus]; nil failed: -[nilPenalty]. A nil player's tricks
///   don't count toward the partner's contract ([nilTricksCountTowardContract])
///   but do count as bags ([nilTricksCountAsBags]).
/// * Every [bagLimit] bags: -[bagPenalty] and the bag count drops by
///   [bagLimit].
/// * A team at or above [winningScore] at the end of a hand wins (higher score
///   if both; a tie plays another hand). A team at or below [losingScore]
///   loses.
/// * Spades can't be led until broken ([spadesMustBeBroken]) unless the
///   leader holds only spades.
class SpadesRules {
  const SpadesRules({
    this.minBid = 0,
    this.maxBid = 13,
    this.allowNil = true,
    this.contractPointsPerTrick = 10,
    this.setPointsPerTrick = 10,
    this.bagPoints = 1,
    this.nilBonus = 100,
    this.nilPenalty = 100,
    this.nilTricksCountTowardContract = false,
    this.nilTricksCountAsBags = true,
    this.bagLimit = 10,
    this.bagPenalty = 100,
    this.winningScore = 500,
    this.losingScore = -200,
    this.spadesMustBeBroken = true,
  });

  /// The standard game.
  static const standard = SpadesRules();

  /// Fixed for this engine: 4 seats, 13 cards each from a 52-card deck.
  static const int players = 4;
  static const int cardsPerPlayer = 13;

  final int minBid;
  final int maxBid;

  /// A bid of 0 is nil. When false, the lowest legal bid is 1.
  final bool allowNil;

  final int contractPointsPerTrick;
  final int setPointsPerTrick;
  final int bagPoints;
  final int nilBonus;
  final int nilPenalty;
  final bool nilTricksCountTowardContract;
  final bool nilTricksCountAsBags;
  final int bagLimit;
  final int bagPenalty;
  final int winningScore;
  final int losingScore;
  final bool spadesMustBeBroken;

  /// Whether [n] is a legal bid under these rules.
  bool isLegalBid(int n) {
    final low = allowNil ? minBid : (minBid < 1 ? 1 : minBid);
    return n >= low && n <= maxBid;
  }

  /// Whether a bid counts as nil.
  bool isNil(int bid) => allowNil && bid == 0;
}
