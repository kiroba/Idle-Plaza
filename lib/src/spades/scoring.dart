/// Pure scoring for one Spades hand and the end-of-game check.
library spades_scoring;

import 'rules.dart';

/// One team's result for one hand.
class TeamHandScore {
  const TeamHandScore({
    required this.team,
    required this.contract,
    required this.contractTricks,
    required this.nilTricks,
    required this.made,
    required this.contractPoints,
    required this.bagsTaken,
    required this.bagPointsEarned,
    required this.nilPoints,
    required this.bagPenalties,
    required this.bagPenaltyPoints,
    required this.bagsAfter,
    required this.points,
  });

  final int team;

  /// Sum of the partners' non-nil bids. 0 when both partners bid nil.
  final int contract;

  /// Tricks that count toward the contract.
  final int contractTricks;

  /// Tricks taken by this team's nil bidder(s).
  final int nilTricks;

  /// Whether the contract was made (always true for a 0 contract).
  final bool made;

  /// +points for a made contract, -points for a set.
  final int contractPoints;

  /// Bags added this hand (overtricks, plus nil tricks when they count).
  final int bagsTaken;

  /// Points from [bagsTaken].
  final int bagPointsEarned;

  /// Sum of nil bonuses and penalties.
  final int nilPoints;

  /// How many times the bag limit was crossed this hand.
  final int bagPenalties;

  /// Points lost to bag penalties (a positive number; it is subtracted).
  final int bagPenaltyPoints;

  /// Bag count carried into the next hand.
  final int bagsAfter;

  /// Net points for the hand.
  final int points;

  @override
  String toString() =>
      'Team $team: contract $contract, tricks $contractTricks+$nilTricks nil, '
      '${made ? 'made' : 'set'}, $points pts, bags $bagsAfter';
}

/// Scores one team for one hand.
///
/// [bids] and [tricks] are the two partners' bids and tricks (any order, but
/// matching). [bagsBefore] is the team's bag count going into the hand.
TeamHandScore scoreTeamHand({
  required SpadesRules rules,
  required int team,
  required List<int> bids,
  required List<int> tricks,
  required int bagsBefore,
}) {
  if (bids.length != tricks.length) {
    throw ArgumentError('bids and tricks must have the same length');
  }
  var contract = 0;
  var nonNilTricks = 0;
  var nilTricks = 0;
  var nilPoints = 0;
  for (var i = 0; i < bids.length; i++) {
    if (rules.isNil(bids[i])) {
      nilTricks += tricks[i];
      nilPoints += tricks[i] == 0 ? rules.nilBonus : -rules.nilPenalty;
    } else {
      contract += bids[i];
      nonNilTricks += tricks[i];
    }
  }
  final contractTricks =
      nonNilTricks + (rules.nilTricksCountTowardContract ? nilTricks : 0);

  var made = true;
  var contractPoints = 0;
  var overtricks = 0;
  if (contract > 0) {
    made = contractTricks >= contract;
    if (made) {
      contractPoints = rules.contractPointsPerTrick * contract;
      overtricks = contractTricks - contract;
    } else {
      contractPoints = -rules.setPointsPerTrick * contract;
    }
  } else {
    // Both partners bid nil: any tricks counted toward the (empty) contract
    // are overtricks.
    overtricks = contractTricks;
  }
  final nilBags =
      (!rules.nilTricksCountTowardContract && rules.nilTricksCountAsBags)
      ? nilTricks
      : 0;
  final bagsTaken = overtricks + nilBags;
  final bagPointsEarned = bagsTaken * rules.bagPoints;

  var bags = bagsBefore + bagsTaken;
  var penalties = 0;
  if (rules.bagLimit > 0) {
    while (bags >= rules.bagLimit) {
      bags -= rules.bagLimit;
      penalties++;
    }
  }
  final penaltyPoints = penalties * rules.bagPenalty;

  return TeamHandScore(
    team: team,
    contract: contract,
    contractTricks: contractTricks,
    nilTricks: nilTricks,
    made: made,
    contractPoints: contractPoints,
    bagsTaken: bagsTaken,
    bagPointsEarned: bagPointsEarned,
    nilPoints: nilPoints,
    bagPenalties: penalties,
    bagPenaltyPoints: penaltyPoints,
    bagsAfter: bags,
    points: contractPoints + bagPointsEarned + nilPoints - penaltyPoints,
  );
}

/// The winning team (0 or 1) given running [scores] at the end of a hand, or
/// null when the game goes on.
///
/// * A team at or below [SpadesRules.losingScore] loses, so the other team
///   wins. If both are, the higher score wins.
/// * Otherwise, if a team is at or above [SpadesRules.winningScore], the
///   higher score wins.
/// * An exact tie in either case plays another hand.
int? decideWinner(SpadesRules rules, List<int> scores) {
  final s0 = scores[0];
  final s1 = scores[1];
  final lost0 = s0 <= rules.losingScore;
  final lost1 = s1 <= rules.losingScore;
  if (lost0 && !lost1) return 1;
  if (lost1 && !lost0) return 0;
  if (lost0 && lost1) return s0 == s1 ? null : (s0 > s1 ? 0 : 1);
  if (s0 >= rules.winningScore || s1 >= rules.winningScore) {
    return s0 == s1 ? null : (s0 > s1 ? 0 : 1);
  }
  return null;
}
