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

## Online tables over the LAN (draft, v5.8.0)

`lib/src/spades/net/` (plain Dart) lets one phone host a table that up to three phones on the same Wi-Fi join. LAN only; there is no mesh discovery.

- **Host-authoritative.** Only the host runs the engine. Guests send intents (bid, play, move seat, leave); the host checks each with the engine and answers an illegal, out-of-turn or not-your-seat move with a `nack` that changes nothing.
- **Hidden hands.** After every change each seat gets its own `state`: public facts plus that seat's hand only. The deal seed and the move log are sent once, in the `end` frame after game over, so anyone can replay and check the game (`SpadesTableGuest.replayRecord`).
- **Seats.** Fixed partners 0 & 2 vs 1 & 3. The host moves players between open seats in the lobby. Start fills open seats with bots (1 human + 3 bots up to 4 humans). Nobody new joins after Start.
- **Drops.** A guest that drops keeps its seat for 30 s, then a bot stands in; the same key can take the seat back until game over. An optional per-table turn timer (off by default) lets the bot make one move for a slow player. No host migration: if the host goes, every guest sees "Host left the table."
- **Transport.** `SpadesTransport` is the seam; `LanSpadesTransport` is a `dart:io` WebSocket on TCP 5078 (+9 fallbacks; Brawler keeps 5077) with a signed Ed25519 hello/challenge/ready handshake. Joining pins the host key (QR / listing) or uses the 6-digit code + IP:port.
- **Player key.** A minimal Idle Plaza Ed25519 key, stored in the Idle Plaza key-value store under `spades.identity.v1`, like the app's other local data. Loading (`SpadesIdentity.loadExisting`) never creates or replaces a key: a saved value that cannot be read stops with a plain-words error and its bytes are left untouched. First-time creation is the separate `SpadesIdentity.createAndSave`, which refuses to overwrite anything already saved and proves the new seed read back intact before use. TODO: migrate to omni_identity_kit.

**Security (flag for security review before any public or party use):**
1. v1 LAN frames are plaintext. Anyone on the same network can read them. v1 LAN play is not private and not encrypted.
2. The 6-digit join code is derived from sha256(tableId). It is a public-by-design convenience code, not a secret and not access control.

### Lounge screens and the LAN table list (v5.9.0)

- The Spades Lounge sheet adds **Host a table**, **Join a table** and **Tables on this Wi-Fi** under Play Spades.
- **Host:** name, "Ask for the code" (private table) and an optional 45 s turn timer, then Open the table. The lobby shows a QR, the code and the IP:port, the four seats (Team A = seats 1 & 3, Team B = seats 2 & 4 on screen) with Move buttons, and Start (bots take the open seats).
- **Join:** scan the host's QR (host key pinned) or type the 6-digit code and the address. A guest waits in a lobby where it can pick an open seat until the host starts.
- **Tables on this Wi-Fi:** the host announces a signed listing on UDP 5079 every 2 s (`SpadesLanAnnouncer`); the list (`SpadesLanBrowser`) keeps listings whose host signature checks out, forgets a table 8 s after it last heard it, and pins the host key on Join. LAN only; some Wi-Fi networks (guest Wi-Fi, AP isolation) or phones filter broadcasts, so the QR and code still work there.
- **Online table:** the same table screen, drawn from the host's state for your seat (you at the bottom, your partner at the top), with a connection dot and words, "Waiting for …", and Leave. Nothing is saved; an online game is not resumed after an app restart.

### Table chat, emoji and Plaza spectator screens (v5.10.0)

Approved sketch (Dec 7, 2026). Build as ruled; no audio or video in this slice.

- **Table view.** Score bar on top: Us (You + Partner) and Them (East + West), each with score and bags; Hand N · Cabinet 04 and Race to 500 in the middle. West / Partner / East around the trick, your hand below it, then the chat box: "Chat — visible to players + spectators", with **Emoji ☺**, the text field and **Send**.
- **Emoji.** The Emoji button opens the full picker (`emoji_picker_flutter`, all categories, skin tones, search). A tapped emoji lands as a reaction at the table: it pops up by the sender's seat (spectators: at the rail) for everyone.
- **Chat.** One chat per table, visible to every player AND every spectator, for accountability. There is no private, players-only or direct-message path. At a bot table the box is local only (nobody else is there).
- **Wire (additive, v1 envelope):** guest/spectator -> host `chat {text}`, `react {emoji}`, `watch {table, name, code?}`; host -> everyone `talk {line:{n,k,seat,name,text,at}}`; host -> spectator `watching {lobby, history, feat}` and `view {state}`. `welcome` gains `history` and `feat: ["talk1","watch1"]`. Older apps drop the unknown types and play on.
- **Host relay rules.** Chat is cleaned to plain text (control and bidi characters out, whitespace collapsed, at most 200 characters); a reaction must be one short emoji. Rate limits per sender: chat 5 at once then 1 every 2 s; reactions 8 at once then 1 per second. Over the limit: `nack "Slow down a little."`. The last 50 lines go to anyone who joins or walks up.
- **Spectators.** A `watch` link takes no seat, can't bid, play or sit (`nack`), and only gets `view`: the public projection (`SpadesTableState.forSpectator`: scores, bags, bids, tricks, cards on the felt, hand sizes; `hand` and `legal` empty, no hint). After game over a spectator gets the result but not the deal record. Private tables (code required) need the code to watch, so Plaza screens leave them out. Up to 16 spectators per table.
- **Plaza screens.** The big central screen hangs in the Plaza Hub scene and rotates Info / Live games / Events (events are tables opening, going live and closing on this Wi-Fi). The Arcade has screens on its floor: each live table on this Wi-Fi plays on its own screen uninterrupted (a background spectator link); with none, a screen runs a labelled bot demo. Tapping a table's screen walks up to it: the read-only table with the live game and its chat. The host keeps announcing its listing during play so screens can find the game.
- **Not built:** the Plaza is not a walkable 3D world in this app yet, so there is no Halo walking to a table; walking up is a tap on the table's screen.

**Security (flag for security review before any public or party use):**
3. Table chat is plaintext like every v1 frame: anyone on the same Wi-Fi can read it, and anyone on the Wi-Fi can watch an open (no-code) table from a Plaza screen and read its chat.
