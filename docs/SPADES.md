# Spades engine (`lib/src/spades/`)

Pure Dart, no Flutter imports. PR 1 is the rules engine and bots only; the table UI and the Arcade entry come in PR 2.

| File | What it holds |
|---|---|
| `cards.dart` | `Suit`, `Card` (rank 2..14, codes like `AS`, `TH`), `standardDeck()` |
| `rng.dart` | `SpadesRng`: seeded mulberry32, same deals on every platform (tests, replays). Not secure. |
| `rules.dart` | `SpadesRules`: every rule value, with standard defaults |
| `scoring.dart` | `scoreTeamHand()` and `decideWinner()`, both pure |
| `game.dart` | `SpadesGame` state machine, `trickWinner()`, `SpadesIllegalMove` |
| `bot.dart` | `SpadesBot` interface, `SpadesBotView` (own hand + public info only), `HeuristicBot`, `playBotGame()` |
| `spades.dart` | Barrel export |

## Rules (defaults)

- 4 players, fixed partners: seats 0 & 2 (team 0) vs 1 & 3 (team 1). 52 cards, 13 each.
- The dealer rotates left each hand; play goes clockwise (seat + 1). The seat left of the dealer bids and leads first; each trick's winner leads the next.
- Bids 0..13, 0 = nil. A team's contract is the sum of its non-nil bids.
- Spades are always trump. Follow suit if you can. Spades can't be led until broken (a spade has been played), unless the leader holds only spades.
- A trick goes to the highest spade, otherwise the highest card of the led suit.
- Made contract: 10 x bid + 1 per overtrick (bag). Set: -10 x bid.
- Nil made +100, failed -100. A nil player's tricks don't count toward the partner's contract but do count as bags (1 point each).
- Every 10 bags: -100, and the bag count drops by 10.
- After each hand: a team at or below -200 loses (if both are, the higher score wins). Otherwise a team at or above 500 wins; if both are, the higher score wins. An exact tie plays another hand.
- No blind nil, no jokers.

## House rules

Pass a `SpadesRules` to `SpadesGame(rules: ...)`:

| Field | Default | Meaning |
|---|---|---|
| `minBid` / `maxBid` | 0 / 13 | Bid range |
| `allowNil` | true | 0 is a nil bid; when false the lowest bid is 1 |
| `contractPointsPerTrick` | 10 | Points per bid trick when made |
| `setPointsPerTrick` | 10 | Points lost per bid trick when set |
| `bagPoints` | 1 | Points per bag |
| `nilBonus` / `nilPenalty` | 100 / 100 | Nil made / failed |
| `nilTricksCountTowardContract` | false | Nil player's tricks help the partner's contract |
| `nilTricksCountAsBags` | true | Nil player's tricks are bags |
| `bagLimit` / `bagPenalty` | 10 / 100 | Bag penalty threshold and cost |
| `winningScore` / `losingScore` | 500 / -200 | Game end |
| `spadesMustBeBroken` | true | Spades can't be led until broken |

Blind nil, jokers and other variants need new code; the config is where their switches will go.

## Driving it from a UI

```dart
final game = SpadesGame(seed: 42);           // deals hand 1, phase = bidding
game.bid(game.currentTurn!, 3);              // 0 = nil
game.legalPlays(seat);                       // empty unless it's seat's turn
final trick = game.play(seat, card);         // returns the trick when complete
if (game.phase == SpadesPhase.handOver) game.startNextHand();
```

Read state from `phase`, `currentTurn`, `dealer`, `hand(seat)`, `bids`, `tricksTaken`, `currentTrick`, `completedTricks`, `isSpadesBroken`, `scores`, `bags`, `handHistory` / `lastHandResult`, and `winningTeam`. Bots get `SpadesBotView.of(game, seat)`. Any illegal or out-of-turn move throws `SpadesIllegalMove`.

## Sanity check

`dart run tool/spades_sim.dart 1000` plays bot games and prints win rates per team (plain Dart, from a harness with `package:idle_plaza` resolvable).
