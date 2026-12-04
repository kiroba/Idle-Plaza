import 'package:idle_plaza/src/spades/spades.dart';

void main(List<String> args) {
  final n = args.isEmpty ? 1000 : int.parse(args[0]);
  const bot = HeuristicBot();
  final bots = [bot, bot, bot, bot];
  final wins = [0, 0];
  var hands = 0,
      maxHands = 0,
      nilBids = 0,
      nilMade = 0,
      sets = 0,
      contracts = 0;
  var byLoss = 0, bagPen = 0, bidSum = 0, overTricks = 0;
  final sw = Stopwatch()..start();
  for (var seed = 0; seed < n; seed++) {
    final g = SpadesGame(seed: seed, firstDealer: seed % 4);
    final w = playBotGame(g, bots);
    wins[w]++;
    if (g.scores[1 - w] <= g.rules.losingScore) byLoss++;
    hands += g.handHistory.length;
    if (g.handHistory.length > maxHands) maxHands = g.handHistory.length;
    for (final h in g.handHistory) {
      for (var s = 0; s < 4; s++) {
        if (h.bids[s] == 0) {
          nilBids++;
          if (h.tricks[s] == 0) nilMade++;
        }
      }
      for (final t in h.teams) {
        if (t.contract > 0) {
          contracts++;
          bidSum += t.contract;
          if (!t.made) sets++;
          overTricks += t.made ? t.contractTricks - t.contract : 0;
        }
        bagPen += t.bagPenalties;
      }
    }
  }
  print('games: $n in ${sw.elapsedMilliseconds} ms');
  print(
    'team 0 (seats 0&2) wins: ${wins[0]} (${(100 * wins[0] / n).toStringAsFixed(1)}%)',
  );
  print(
    'team 1 (seats 1&3) wins: ${wins[1]} (${(100 * wins[1] / n).toStringAsFixed(1)}%)',
  );
  print('hands per game: avg ${(hands / n).toStringAsFixed(1)}, max $maxHands');
  print('games ended by a team at -200: $byLoss');
  print(
    'team contracts: $contracts, avg ${(bidSum / contracts).toStringAsFixed(2)}, set ${(100 * sets / contracts).toStringAsFixed(1)}%, avg overtricks ${(overTricks / contracts).toStringAsFixed(2)}',
  );
  print(
    'nil bids: $nilBids (${(100 * nilBids / (hands * 4)).toStringAsFixed(1)}% of bids), made ${(100 * nilMade / (nilBids == 0 ? 1 : nilBids)).toStringAsFixed(1)}%',
  );
  print('bag penalties: $bagPen');
}
