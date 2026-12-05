import 'package:flutter_test/flutter_test.dart';
import 'package:idle_plaza/src/spades/spades.dart';

List<Card> cards(String codes) =>
    codes.split(' ').where((s) => s.isNotEmpty).map(Card.parse).toList();

List<Card> run(Suit suit, int from, int to) => [
  for (var r = from; r <= to; r++) Card(suit, r),
];

/// Dealer 3, so seat 0 bids and leads first.
/// seat 0: hearts 2..10 + spades 2..5
/// seat 1: clubs 2..K + 6S (void in hearts and diamonds)
/// seat 2: all diamonds
/// seat 3: hearts J..A, AC, spades 7..A
List<List<Card>> breakingDeal() => [
  [...run(Suit.hearts, 2, 10), ...run(Suit.spades, 2, 5)],
  [...run(Suit.clubs, 2, 13), Card.parse('6S')],
  run(Suit.diamonds, 2, 14),
  [...run(Suit.hearts, 11, 14), Card.parse('AC'), ...run(Suit.spades, 7, 14)],
];

void bidAll(SpadesGame g, [List<int> bids = const [3, 3, 3, 3]]) {
  for (var i = 0; i < 4; i++) {
    final s = g.currentTurn!;
    g.bid(s, bids[s]);
  }
}

void main() {
  group('cards and deck', () {
    test('deck has 52 distinct cards, 13 per suit', () {
      final d = standardDeck();
      expect(d.length, 52);
      expect(d.toSet().length, 52);
      for (final s in Suit.values) {
        expect(d.where((c) => c.suit == s).length, 13);
      }
    });

    test('codes round-trip through parse', () {
      for (final c in standardDeck()) {
        expect(Card.parse(c.code), c);
      }
      expect(Card.parse('10h'), Card(Suit.hearts, 10));
      expect(() => Card.parse('1X'), throwsFormatException);
    });
  });

  group('seeded RNG and dealing', () {
    test('same seed gives the same sequence', () {
      final a = SpadesRng(1234);
      final b = SpadesRng(1234);
      for (var i = 0; i < 100; i++) {
        expect(a.nextUint32(), b.nextUint32());
      }
      expect(SpadesRng(1).nextUint32(), isNot(SpadesRng(2).nextUint32()));
    });

    test('nextInt stays in range', () {
      final r = SpadesRng(9);
      for (var i = 0; i < 1000; i++) {
        final n = r.nextInt(52);
        expect(n, inInclusiveRange(0, 51));
      }
    });

    test('same seed deals the same hands; different seeds differ', () {
      final a = SpadesGame(seed: 77);
      final b = SpadesGame(seed: 77);
      final c = SpadesGame(seed: 78);
      for (var s = 0; s < 4; s++) {
        expect(a.hand(s), b.hand(s));
      }
      expect(
        List.generate(4, (s) => a.hand(s).join()).join('|') ==
            List.generate(4, (s) => c.hand(s).join()).join('|'),
        isFalse,
      );
    });

    test('a deal is 4 hands of 13 using all 52 cards', () {
      final g = SpadesGame(seed: 5);
      final all = <Card>{};
      for (var s = 0; s < 4; s++) {
        expect(g.hand(s).length, 13);
        all.addAll(g.hand(s));
      }
      expect(all.length, 52);
    });

    test('later hands are deterministic too (replay)', () {
      SpadesGame playOneHand(int seed) {
        final g = SpadesGame(seed: seed);
        playBotGameOneHand(g);
        g.startNextHand();
        return g;
      }

      final a = playOneHand(31);
      final b = playOneHand(31);
      for (var s = 0; s < 4; s++) {
        expect(a.hand(s), b.hand(s));
      }
    });
  });

  group('turn order', () {
    test('left of the dealer bids first, then clockwise', () {
      final g = SpadesGame(seed: 1, firstDealer: 2);
      expect(g.phase, SpadesPhase.bidding);
      expect(g.currentTurn, 3);
      g.bid(3, 2);
      expect(g.currentTurn, 0);
      g.bid(0, 2);
      g.bid(1, 2);
      g.bid(2, 2);
      expect(g.phase, SpadesPhase.playing);
      expect(g.currentTurn, 3, reason: 'left of dealer leads first');
    });

    test('dealer rotates left each hand', () {
      final g = SpadesGame(seed: 3, firstDealer: 0);
      playBotGameOneHand(g);
      expect(g.phase, SpadesPhase.handOver);
      g.startNextHand();
      expect(g.dealer, 1);
      expect(g.currentTurn, 2);
      expect(g.handNumber, 2);
    });

    test('out-of-turn and wrong-phase moves throw', () {
      final g = SpadesGame(seed: 1, firstDealer: 0);
      expect(() => g.bid(0, 3), throwsA(isA<SpadesIllegalMove>()));
      expect(
        () => g.play(1, g.hand(1).first),
        throwsA(isA<SpadesIllegalMove>()),
      );
      expect(() => g.startNextHand(), throwsA(isA<SpadesIllegalMove>()));
      expect(() => g.bid(1, 14), throwsA(isA<SpadesIllegalMove>()));
      expect(() => g.bid(1, -1), throwsA(isA<SpadesIllegalMove>()));
      g.bid(1, 0); // nil is legal by default
      expect(g.bids[1], 0);
    });

    test('nil is illegal when the rules turn it off', () {
      final g = SpadesGame(
        seed: 1,
        firstDealer: 0,
        rules: const SpadesRules(allowNil: false),
      );
      expect(() => g.bid(1, 0), throwsA(isA<SpadesIllegalMove>()));
      g.bid(1, 1);
    });
  });

  group('legal plays', () {
    test('must follow suit when able; void may play anything', () {
      final g = SpadesGame.fromHands(breakingDeal(), dealer: 3);
      bidAll(g);
      expect(g.currentTurn, 0);
      g.play(0, Card.parse('2H'));
      // seat 1 is void in hearts: every card is legal.
      expect(g.legalPlays(1).length, 13);
      g.play(1, Card.parse('3C'));
      g.play(2, Card.parse('2D'));
      // seat 3 holds hearts and must follow.
      expect(g.legalPlays(3), cards('JH QH KH AH'));
      expect(
        () => g.play(3, Card.parse('AC')),
        throwsA(isA<SpadesIllegalMove>()),
      );
      expect(
        () => g.play(3, Card.parse('2C')),
        throwsA(isA<SpadesIllegalMove>()),
        reason: 'not in hand',
      );
      g.play(3, Card.parse('JH'));
    });

    test('not your turn means no legal plays', () {
      final g = SpadesGame.fromHands(breakingDeal(), dealer: 3);
      bidAll(g);
      expect(g.legalPlays(1), isEmpty);
      expect(g.legalPlays(0), isNotEmpty);
    });
  });

  group('breaking spades', () {
    test('spades cannot be led until broken, then can', () {
      final g = SpadesGame.fromHands(breakingDeal(), dealer: 3);
      bidAll(g);
      expect(g.isSpadesBroken, isFalse);
      expect(g.legalPlays(0).any((c) => c.isSpade), isFalse);
      expect(
        () => g.play(0, Card.parse('2S')),
        throwsA(isA<SpadesIllegalMove>()),
      );
      g.play(0, Card.parse('2H'));
      g.play(1, Card.parse('6S')); // trumps in: breaks spades
      expect(g.isSpadesBroken, isTrue);
      g.play(2, Card.parse('2D'));
      final t = g.play(3, Card.parse('JH'))!;
      expect(t.winner, 1);
      expect(g.currentTurn, 1, reason: 'winner leads');
      g.play(1, Card.parse('2C'));
      g.play(2, Card.parse('3D'));
      g.play(3, Card.parse('AC'));
      g.play(0, Card.parse('3H'));
      expect(g.currentTurn, 3);
      expect(g.legalPlays(3).any((c) => c.isSpade), isTrue);
      g.play(3, Card.parse('AS'));
    });

    test('a leader holding only spades may lead one', () {
      final g = SpadesGame.fromHands([
        run(Suit.spades, 2, 14),
        run(Suit.clubs, 2, 14),
        run(Suit.diamonds, 2, 14),
        run(Suit.hearts, 2, 14),
      ], dealer: 3);
      bidAll(g);
      expect(g.isSpadesBroken, isFalse);
      expect(g.legalPlays(0).length, 13);
      g.play(0, Card.parse('2S'));
      expect(g.isSpadesBroken, isTrue);
    });

    test('house rule: spades may be led any time', () {
      final g = SpadesGame.fromHands(
        breakingDeal(),
        dealer: 3,
        rules: const SpadesRules(spadesMustBeBroken: false),
      );
      bidAll(g);
      expect(g.legalPlays(0).any((c) => c.isSpade), isTrue);
    });
  });

  group('trick winner', () {
    TrickPlay p(int seat, String c) => TrickPlay(seat, Card.parse(c));

    test('highest card of the led suit wins without spades', () {
      expect(
        trickWinner([p(0, '5H'), p(1, 'KH'), p(2, '9H'), p(3, 'QH')]).seat,
        1,
      );
    });

    test('off-suit non-spades never win', () {
      expect(
        trickWinner([p(0, '5H'), p(1, 'AC'), p(2, 'AD'), p(3, '3H')]).seat,
        0,
      );
    });

    test('any spade beats the led suit; highest spade wins', () {
      expect(
        trickWinner([p(0, 'AH'), p(1, '2S'), p(2, 'KH'), p(3, 'QH')]).seat,
        1,
      );
      expect(
        trickWinner([p(0, 'AH'), p(1, '2S'), p(2, '9S'), p(3, '3S')]).seat,
        2,
      );
    });

    test('spade lead: highest spade wins', () {
      expect(
        trickWinner([p(0, '4S'), p(1, 'AH'), p(2, 'JS'), p(3, '5S')]).seat,
        2,
      );
    });
  });

  group('hand flow', () {
    test('a hand scores into running totals and hand history', () {
      final g = SpadesGame(seed: 11);
      playBotGameOneHand(g);
      final r = g.lastHandResult!;
      expect(r.tricks.reduce((a, b) => a + b), 13);
      expect(g.completedTricks.length, 13);
      expect(g.scores, [r.teams[0].points, r.teams[1].points]);
      expect(g.bags, [r.teams[0].bagsAfter, r.teams[1].bagsAfter]);
      expect(g.currentTurn, isNull);
      for (var s = 0; s < 4; s++) {
        expect(g.hand(s), isEmpty);
      }
    });
  });
}

/// Plays exactly one hand with heuristic bots.
void playBotGameOneHand(SpadesGame g) {
  const bot = HeuristicBot();
  while (g.phase == SpadesPhase.bidding || g.phase == SpadesPhase.playing) {
    final s = g.currentTurn!;
    if (g.phase == SpadesPhase.bidding) {
      g.bid(s, bot.chooseBid(SpadesBotView.of(g, s)));
    } else {
      g.play(s, bot.choosePlay(SpadesBotView.of(g, s)));
    }
  }
}
