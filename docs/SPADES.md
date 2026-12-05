# Spades engine (`lib/src/spades/`)

Pure Dart, no Flutter imports. PR 1 added the rules engine and bots; PR 2 added the table screen (`lib/spades_table_screen.dart`), the session/save layer (`session.dart`) and the Arcade entry.

| File | What it holds |
|---|---|
| `cards.dart` | `Suit`, `Card` (rank 2..14, codes like `AS`, `TH`), `standardDeck()` |
| `rng.dart` | `SpadesRng`: seeded mulberry32, same deals on every platform (tests, replays). Not secure. |
| `rules.dart` | `SpadesRules`: every rule value, with standard defaults |
| `scoring.dart` | `scoreTeamHand()` and `decideWinner()`, both pure |
| `game.dart` | `SpadesGame` state machine, `trickWinner()`, `SpadesIllegalMove` |
| `bot.dart` | `SpadesBot` interface, `SpadesBotView` (own hand + public info only), `HeuristicBot`, `playBotGame()` |
| `session.dart` | `SpadesSession`: you in seat 0 plus bots, a move log, `encode()`/`decode()` save by seed + replay; `SpadesSaveSlot`; hand-summary text |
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

## The table screen (PR 2)

`SpadesTableScreen` (`lib/spades_table_screen.dart`) is pushed from the Arcade's Spades Lounge cabinet (Play Spades). It has no MaterialApp of its own.

- You sit at the bottom (seat 0), Partner at the top, West (left) and East (right) are the bot opponents. Play goes clockwise: You, West, Partner, East.
- Your hand is a slightly fanned grid of text cards (♠♥♦♣, red/black), at most two rows, about 48 px per card. On your turn illegal cards are greyed out and can't be tapped; one tap plays a legal card.
- Bidding: a panel over the felt with Nil and 1-13, each button 56x52. The button the bot would pick for your hand is filled in, and the hint says it in words.
- Bots act 600 ms apart, and a finished trick stays on the felt for 1.1 s (winning card outlined) before it clears.
- The score strip shows both teams' scores and bags, whether spades are broken, and the hand number. Each seat badge shows its bid and tricks won, the dealer (D), and a yellow outline on whoever is to act.
- After each hand there's a summary for both teams (contract, made/set, nil results, bags, bag penalties, hand points, running score) with a Next hand button. At game end it shows the winner and a New game button.
- Each new game gets a fresh random seed and first dealer (`Random.secure`).

### Saving

After every move the screen writes `SpadesSession.encode()` (`{"v":1,"seed":…,"dealer":…,"moves":["b0:3","p1:AS","n",…]}`) to Idle Plaza's key-value store under `spades.game`. Opening the table replays the moves on the same seeded deal. A save that doesn't replay cleanly, or a finished game, starts a new game instead. Bump `SpadesSession.saveVersion` if the move codes or the rules change.
