/// The hidden-hand projection: the table as ONE seat may see it.
///
/// The host builds a [SpadesTableState] per seat from its live game with
/// [SpadesTableState.forSeat] and sends it as JSON. It holds every public
/// fact (bids, tricks, cards played, scores, how many cards each seat holds)
/// plus that seat's own hand, legal plays and a bid hint. It never holds
/// another seat's cards, the deal seed or the move log.
library spades_net_table_state;

import '../bot.dart';
import '../cards.dart';
import '../game.dart';
import '../rules.dart';
import '../scoring.dart';

/// A trick as the table shows it.
class SpadesTrickView {
  const SpadesTrickView({
    required this.leader,
    required this.plays,
    this.winner,
  });

  factory SpadesTrickView.of(Trick t) =>
      SpadesTrickView(leader: t.leader, plays: t.plays, winner: t.winner);

  final int leader;
  final List<TrickPlay> plays;
  final int? winner;

  Map<String, Object?> toJson() => {
    'lead': leader,
    'plays': [
      for (final p in plays) [p.seat, p.card.code],
    ],
    if (winner != null) 'win': winner,
  };

  static SpadesTrickView fromJson(Map<String, dynamic> m) => SpadesTrickView(
    leader: m['lead'] as int,
    plays: [
      for (final p in m['plays'] as List)
        TrickPlay((p as List)[0] as int, Card.parse(p[1] as String)),
    ],
    winner: m['win'] as int?,
  );
}

class SpadesTableState {
  const SpadesTableState({
    required this.seq,
    required this.seat,
    required this.rules,
    required this.phase,
    required this.handNumber,
    required this.dealer,
    required this.turn,
    required this.bids,
    required this.tricksTaken,
    required this.handSizes,
    required this.spadesBroken,
    required this.trick,
    required this.lastTrick,
    required this.scores,
    required this.bags,
    required this.lastHand,
    required this.winningTeam,
    required this.hand,
    required this.legal,
    required this.hint,
  });

  /// Host's change counter; a later state always has a higher [seq].
  final int seq;

  /// The seat this view belongs to.
  final int seat;
  final SpadesRules rules;
  final SpadesPhase phase;
  final int handNumber;
  final int dealer;
  final int? turn;
  final List<int?> bids;
  final List<int> tricksTaken;

  /// Cards left in each seat's hand (public: everyone can count them).
  final List<int> handSizes;
  final bool spadesBroken;

  /// The trick being played (may be empty), or null between hands.
  final SpadesTrickView? trick;

  /// The most recently finished trick of this hand, with its winner.
  final SpadesTrickView? lastTrick;
  final List<int> scores;
  final List<int> bags;
  final HandResult? lastHand;
  final int? winningTeam;

  /// This seat's own cards, sorted.
  final List<Card> hand;

  /// What this seat may play right now (empty unless it is their play).
  final List<Card> legal;

  /// The bot's bid for this hand (only on this seat's bid), else null.
  final int? hint;

  bool get myTurn => turn == seat;

  /// A spectator's view ([SpadesTableState.forSpectator]): no seat, no hand.
  bool get isSpectatorView => seat < 0;

  /// The table as a SPECTATOR may see it (someone watching from a Plaza
  /// screen): every public fact and nobody's hand. [seat] is -1, [hand]
  /// and [legal] are empty and there is no bid hint.
  factory SpadesTableState.forSpectator(SpadesGame game, {required int seq}) {
    final completed = game.completedTricks;
    return SpadesTableState(
      seq: seq,
      seat: -1,
      rules: game.rules,
      phase: game.phase,
      handNumber: game.handNumber,
      dealer: game.dealer,
      turn: game.currentTurn,
      bids: game.bids,
      tricksTaken: game.tricksTaken,
      handSizes: [for (var s = 0; s < 4; s++) game.hand(s).length],
      spadesBroken: game.isSpadesBroken,
      trick: game.currentTrick == null
          ? null
          : SpadesTrickView.of(game.currentTrick!),
      lastTrick: completed.isEmpty ? null : SpadesTrickView.of(completed.last),
      scores: game.scores,
      bags: game.bags,
      lastHand: game.lastHandResult,
      winningTeam: game.winningTeam,
      hand: const [],
      legal: const [],
      hint: null,
    );
  }

  /// Builds [seat]'s view of [game]. [hintBot] supplies the bid hint.
  factory SpadesTableState.forSeat(
    SpadesGame game,
    int seat, {
    required int seq,
    SpadesBot hintBot = const HeuristicBot(),
  }) {
    final completed = game.completedTricks;
    final myBid = game.phase == SpadesPhase.bidding && game.currentTurn == seat;
    return SpadesTableState(
      seq: seq,
      seat: seat,
      rules: game.rules,
      phase: game.phase,
      handNumber: game.handNumber,
      dealer: game.dealer,
      turn: game.currentTurn,
      bids: game.bids,
      tricksTaken: game.tricksTaken,
      handSizes: [for (var s = 0; s < 4; s++) game.hand(s).length],
      spadesBroken: game.isSpadesBroken,
      trick: game.currentTrick == null
          ? null
          : SpadesTrickView.of(game.currentTrick!),
      lastTrick: completed.isEmpty ? null : SpadesTrickView.of(completed.last),
      scores: game.scores,
      bags: game.bags,
      lastHand: game.lastHandResult,
      winningTeam: game.winningTeam,
      hand: game.hand(seat),
      legal: game.legalPlays(seat),
      hint: myBid ? hintBot.chooseBid(SpadesBotView.of(game, seat)) : null,
    );
  }

  Map<String, Object?> toJson() => {
    'seq': seq,
    'seat': seat,
    'rules': rulesToJson(rules),
    'phase': phase.name,
    'hand_no': handNumber,
    'dealer': dealer,
    'turn': turn,
    'bids': bids,
    'tricks': tricksTaken,
    'sizes': handSizes,
    'broken': spadesBroken,
    if (trick != null) 'trick': trick!.toJson(),
    if (lastTrick != null) 'last_trick': lastTrick!.toJson(),
    'scores': scores,
    'bags': bags,
    if (lastHand != null) 'last_hand': handResultToJson(lastHand!),
    'winner': winningTeam,
    'hand': [for (final c in hand) c.code],
    'legal': [for (final c in legal) c.code],
    'hint': hint,
  };

  static SpadesTableState? fromJson(Object? raw) {
    try {
      final m = raw as Map<String, dynamic>;
      List<int> ints(String k) => (m[k] as List).cast<int>();
      List<Card> cards(String k) => [
        for (final c in m[k] as List) Card.parse(c as String),
      ];
      return SpadesTableState(
        seq: m['seq'] as int,
        seat: m['seat'] as int,
        rules: rulesFromJson(m['rules'] as Map<String, dynamic>),
        phase: SpadesPhase.values.byName(m['phase'] as String),
        handNumber: m['hand_no'] as int,
        dealer: m['dealer'] as int,
        turn: m['turn'] as int?,
        bids: (m['bids'] as List).cast<int?>(),
        tricksTaken: ints('tricks'),
        handSizes: ints('sizes'),
        spadesBroken: m['broken'] as bool,
        trick: m['trick'] == null
            ? null
            : SpadesTrickView.fromJson(m['trick'] as Map<String, dynamic>),
        lastTrick: m['last_trick'] == null
            ? null
            : SpadesTrickView.fromJson(m['last_trick'] as Map<String, dynamic>),
        scores: ints('scores'),
        bags: ints('bags'),
        lastHand: m['last_hand'] == null
            ? null
            : handResultFromJson(m['last_hand'] as Map<String, dynamic>),
        winningTeam: m['winner'] as int?,
        hand: cards('hand'),
        legal: cards('legal'),
        hint: m['hint'] as int?,
      );
    } catch (_) {
      return null;
    }
  }
}

Map<String, Object?> rulesToJson(SpadesRules r) => {
  'minBid': r.minBid,
  'maxBid': r.maxBid,
  'allowNil': r.allowNil,
  'contract': r.contractPointsPerTrick,
  'set': r.setPointsPerTrick,
  'bagPoints': r.bagPoints,
  'nilBonus': r.nilBonus,
  'nilPenalty': r.nilPenalty,
  'nilContract': r.nilTricksCountTowardContract,
  'nilBags': r.nilTricksCountAsBags,
  'bagLimit': r.bagLimit,
  'bagPenalty': r.bagPenalty,
  'win': r.winningScore,
  'lose': r.losingScore,
  'broken': r.spadesMustBeBroken,
};

SpadesRules rulesFromJson(Map<String, dynamic> m) => SpadesRules(
  minBid: m['minBid'] as int,
  maxBid: m['maxBid'] as int,
  allowNil: m['allowNil'] as bool,
  contractPointsPerTrick: m['contract'] as int,
  setPointsPerTrick: m['set'] as int,
  bagPoints: m['bagPoints'] as int,
  nilBonus: m['nilBonus'] as int,
  nilPenalty: m['nilPenalty'] as int,
  nilTricksCountTowardContract: m['nilContract'] as bool,
  nilTricksCountAsBags: m['nilBags'] as bool,
  bagLimit: m['bagLimit'] as int,
  bagPenalty: m['bagPenalty'] as int,
  winningScore: m['win'] as int,
  losingScore: m['lose'] as int,
  spadesMustBeBroken: m['broken'] as bool,
);

Map<String, Object?> handResultToJson(HandResult r) => {
  'no': r.handNumber,
  'dealer': r.dealer,
  'bids': r.bids,
  'tricks': r.tricks,
  'scores': r.scoresAfter,
  'teams': [
    for (final t in r.teams)
      [
        t.team,
        t.contract,
        t.contractTricks,
        t.nilTricks,
        t.made,
        t.contractPoints,
        t.bagsTaken,
        t.bagPointsEarned,
        t.nilPoints,
        t.bagPenalties,
        t.bagPenaltyPoints,
        t.bagsAfter,
        t.points,
      ],
  ],
};

HandResult handResultFromJson(Map<String, dynamic> m) => HandResult(
  handNumber: m['no'] as int,
  dealer: m['dealer'] as int,
  bids: (m['bids'] as List).cast<int>(),
  tricks: (m['tricks'] as List).cast<int>(),
  scoresAfter: (m['scores'] as List).cast<int>(),
  teams: [
    for (final raw in m['teams'] as List)
      TeamHandScore(
        team: (raw as List)[0] as int,
        contract: raw[1] as int,
        contractTricks: raw[2] as int,
        nilTricks: raw[3] as int,
        made: raw[4] as bool,
        contractPoints: raw[5] as int,
        bagsTaken: raw[6] as int,
        bagPointsEarned: raw[7] as int,
        nilPoints: raw[8] as int,
        bagPenalties: raw[9] as int,
        bagPenaltyPoints: raw[10] as int,
        bagsAfter: raw[11] as int,
        points: raw[12] as int,
      ),
  ],
);
