import 'package:flutter_test/flutter_test.dart';
import 'package:idle_plaza/src/spades/spades.dart';

TeamHandScore score(
  List<int> bids,
  List<int> tricks, {
  int bags = 0,
  SpadesRules rules = SpadesRules.standard,
}) => scoreTeamHand(
  rules: rules,
  team: 0,
  bids: bids,
  tricks: tricks,
  bagsBefore: bags,
);

void main() {
  group('contracts', () {
    test('made exactly: 10 x bid, no bags', () {
      final r = score([3, 4], [3, 4]);
      expect(r.contract, 7);
      expect(r.made, isTrue);
      expect(r.points, 70);
      expect(r.bagsTaken, 0);
      expect(r.bagsAfter, 0);
    });

    test('overtricks score 1 each and add bags', () {
      final r = score([3, 2], [4, 3]);
      expect(r.points, 52);
      expect(r.bagsTaken, 2);
      expect(r.bagsAfter, 2);
    });

    test('partners pool tricks toward the team contract', () {
      final r = score([5, 1], [1, 5]);
      expect(r.made, isTrue);
      expect(r.points, 60);
    });

    test('set: minus 10 x bid, no bags', () {
      final r = score([5, 4], [4, 3]);
      expect(r.made, isFalse);
      expect(r.points, -90);
      expect(r.bagsTaken, 0);
    });
  });

  group('nil', () {
    test('nil made: +100 on top of the partner contract', () {
      final r = score([0, 4], [0, 5]);
      expect(r.nilPoints, 100);
      expect(r.points, 40 + 1 + 100);
      expect(r.bagsAfter, 1);
    });

    test('nil failed: -100; nil tricks are bags, not contract tricks', () {
      final r = score([0, 4], [2, 4]);
      expect(r.contractTricks, 4);
      expect(r.nilTricks, 2);
      expect(r.nilPoints, -100);
      expect(r.bagsTaken, 2);
      expect(r.points, 40 + 2 - 100);
    });

    test("nil player's tricks can't save the partner's contract", () {
      final r = score([0, 5], [2, 4]);
      expect(r.made, isFalse);
      expect(r.points, -50 + 2 - 100);
    });

    test('double nil', () {
      expect(score([0, 0], [0, 0]).points, 200);
      final r = score([0, 0], [1, 0]);
      expect(r.contract, 0);
      expect(r.points, -100 + 100 + 1);
      expect(r.bagsAfter, 1);
    });

    test('house rule: nil tricks count toward the contract', () {
      final r = score(
        [0, 5],
        [2, 4],
        rules: const SpadesRules(nilTricksCountTowardContract: true),
      );
      expect(r.made, isTrue);
      expect(r.points, 50 + 1 - 100);
    });
  });

  group('bags', () {
    test('reaching 10 bags costs 100 and rolls over', () {
      final r = score([3, 3], [5, 4], bags: 8);
      expect(r.bagsTaken, 3);
      expect(r.bagPenalties, 1);
      expect(r.bagsAfter, 1);
      expect(r.points, 60 + 3 - 100);
    });

    test('exactly 10 bags resets to 0', () {
      final r = score([3, 3], [4, 3], bags: 9);
      expect(r.bagPenalties, 1);
      expect(r.bagsAfter, 0);
      expect(r.points, 61 - 100);
    });

    test('9 bags is no penalty yet', () {
      final r = score([3, 3], [4, 3], bags: 8);
      expect(r.bagPenalties, 0);
      expect(r.bagsAfter, 9);
      expect(r.points, 61);
    });

    test('a huge bag hand can cross the limit twice', () {
      final r = score([0, 1], [0, 13], bags: 9);
      expect(r.bagsTaken, 12);
      expect(r.bagPenalties, 2);
      expect(r.bagsAfter, 1);
      expect(r.points, 10 + 12 + 100 - 200);
    });
  });

  group('end of game', () {
    const r = SpadesRules.standard;
    test('reaching 500 wins', () {
      expect(decideWinner(r, [500, 300]), 0);
      expect(decideWinner(r, [490, 510]), 1);
    });
    test('below 500 and above -200 goes on', () {
      expect(decideWinner(r, [499, -199]), isNull);
      expect(decideWinner(r, [0, 0]), isNull);
    });
    test('both over 500: the higher score wins', () {
      expect(decideWinner(r, [520, 560]), 1);
      expect(decideWinner(r, [610, 505]), 0);
    });
    test('both over 500 and tied: play another hand', () {
      expect(decideWinner(r, [510, 510]), isNull);
    });
    test('falling to -200 loses', () {
      expect(decideWinner(r, [-200, 100]), 1);
      expect(decideWinner(r, [100, -250]), 0);
      expect(decideWinner(r, [-210, 600]), 1);
    });
    test('both at or below -200: the higher score wins', () {
      expect(decideWinner(r, [-300, -220]), 1);
    });
    test('custom targets come from the rules', () {
      const short = SpadesRules(winningScore: 250, losingScore: -100);
      expect(decideWinner(short, [250, 0]), 0);
      expect(decideWinner(short, [0, -100]), 0);
    });
  });
}
