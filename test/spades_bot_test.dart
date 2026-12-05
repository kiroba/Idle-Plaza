import 'package:flutter_test/flutter_test.dart';
import 'package:idle_plaza/src/spades/spades.dart';

List<Card> cards(String codes) =>
    codes.split(' ').where((s) => s.isNotEmpty).map(Card.parse).toList();

void main() {
  const bot = HeuristicBot();

  group('bidding', () {
    test('a strong hand bids high', () {
      final hand = cards('AS KS QS JS 9S AH KH AD KD AC 2C 3C 4H');
      expect(HeuristicBot.estimateTricks(hand), greaterThanOrEqualTo(8));
      expect(HeuristicBot.isNilHand(hand), isFalse);
    });

    test('a very weak hand is a nil hand', () {
      final hand = cards('2S 3S 2H 3H 4H 6H 2D 4D 5D 7D 2C 3C 5C');
      expect(HeuristicBot.isNilHand(hand), isTrue);
    });

    test('a hand with the ace of spades never bids nil', () {
      final hand = cards('AS 3S 2H 3H 4H 6H 2D 4D 5D 7D 2C 3C 5C');
      expect(HeuristicBot.isNilHand(hand), isFalse);
    });

    test('no nil when partner already bid nil', () {
      // Seat 3 deals; seats 0,1,2 bid before seat 3. Give seat 3 a nil hand.
      final weak = cards('2S 3S 2H 3H 4H 6H 2D 4D 5D 7D 2C 3C 5C');
      final rest = standardDeck().where((c) => !weak.contains(c)).toList();
      final g = SpadesGame.fromHands([
        rest.sublist(0, 13),
        rest.sublist(13, 26),
        rest.sublist(26, 39),
        weak,
      ], dealer: 2);
      // Seat 3 bids first here, so partner (seat 1) hasn't bid: nil is fine.
      expect(bot.chooseBid(SpadesBotView.of(g, 3)), 0);

      final g2 = SpadesGame.fromHands([
        rest.sublist(0, 13),
        rest.sublist(13, 26),
        rest.sublist(26, 39),
        weak,
      ], dealer: 0);
      g2.bid(1, 0); // partner of seat 3 bids nil
      g2.bid(2, 4);
      expect(g2.currentTurn, 3);
      expect(bot.chooseBid(SpadesBotView.of(g2, 3)), greaterThanOrEqualTo(1));
    });

    test('bids are always legal', () {
      for (var seed = 0; seed < 200; seed++) {
        final g = SpadesGame(seed: seed);
        for (var i = 0; i < 4; i++) {
          final s = g.currentTurn!;
          final b = bot.chooseBid(SpadesBotView.of(g, s));
          expect(g.rules.isLegalBid(b), isTrue);
          g.bid(s, b);
        }
      }
    });
  });

  group('play', () {
    // Dealer 3: seat 0 leads. Seat 0 leads AH (boss); seat 1 follows low;
    // seat 2 (partner) should play low under a winning partner.
    List<List<Card>> deal() => [
      cards('AH 2S 3S 4S 5S 6S 7S 8S 9S TS JS QS KS'),
      cards('2H 3H 2C 3C 4C 5C 6C 7C 8C 9C TC JC QC'),
      cards('KH QH 4H 2D 3D 4D 5D 6D 7D 8D 9D TD JD'),
      cards('5H 6H 7H 8H 9H TH JH KC AC QD KD AD AS'),
    ];

    test('plays low when partner is winning with a boss card', () {
      final g = SpadesGame.fromHands(deal(), dealer: 3);
      for (final b in [5, 1, 2, 3]) {
        g.bid(g.currentTurn!, b);
      }
      g.play(0, Card.parse('AH'));
      g.play(1, Card.parse('2H'));
      expect(bot.choosePlay(SpadesBotView.of(g, 2)), Card.parse('4H'));
    });

    test('a nil bidder ducks under the winning card', () {
      final g = SpadesGame.fromHands(deal(), dealer: 3);
      for (final b in [5, 0, 2, 3]) {
        g.bid(g.currentTurn!, b);
      }
      g.play(0, Card.parse('AH'));
      // Seat 1 (nil) sheds its highest heart that still loses.
      expect(bot.choosePlay(SpadesBotView.of(g, 1)), Card.parse('3H'));
    });

    test('covers a nil partner by winning over them', () {
      final g = SpadesGame.fromHands(deal(), dealer: 3);
      // Seat 2 bids nil; seat 0 is its partner.
      for (final b in [5, 2, 0, 3]) {
        g.bid(g.currentTurn!, b);
      }
      // Seat 0 leads high so its nil partner can play under.
      final lead = bot.choosePlay(SpadesBotView.of(g, 0));
      expect(lead, Card.parse('AH'));
    });

    test('the bot view hides other hands', () {
      final g = SpadesGame(seed: 4);
      final v = SpadesBotView.of(g, 2);
      expect(v.hand, g.hand(2));
      expect(v.legal, isEmpty, reason: 'still bidding');
    });
  });

  group('simulated games', () {
    test('400 seeded bot games all finish with only legal moves', () {
      const bots = [bot, bot, bot, bot];
      final wins = [0, 0];
      for (var seed = 0; seed < 400; seed++) {
        final g = SpadesGame(seed: seed, firstDealer: seed % 4);
        final w = playBotGame(g, bots);
        wins[w]++;
        expect(g.phase, SpadesPhase.gameOver);
        // Score bookkeeping is consistent hand by hand.
        final totals = [0, 0];
        for (final h in g.handHistory) {
          expect(h.tricks.reduce((a, b) => a + b), 13);
          for (var t = 0; t < 2; t++) {
            totals[t] += h.teams[t].points;
            expect(h.teams[t].bagsAfter, inInclusiveRange(0, 9));
          }
          expect(h.scoresAfter, totals);
          if (h != g.handHistory.last) {
            expect(decideWinner(g.rules, h.scoresAfter), isNull);
          }
        }
        expect(decideWinner(g.rules, g.scores), w);
      }
      expect(wins[0] + wins[1], 400);
    });

    test('the same seed replays the same game', () {
      const bots = [bot, bot, bot, bot];
      final a = SpadesGame(seed: 99);
      final b = SpadesGame(seed: 99);
      playBotGame(a, bots);
      playBotGame(b, bots);
      expect(a.scores, b.scores);
      expect(a.handHistory.length, b.handHistory.length);
    });
  });
}
