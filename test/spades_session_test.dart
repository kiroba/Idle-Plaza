import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:idle_plaza/src/spades/spades.dart';

/// The table's session: you in seat 0, bots elsewhere, and the save/replay
/// that keeps a game across app restarts. Pure Dart.
void main() {
  /// Plays [session] until [stop] says so, using the bot for seat 0 too.
  void drive(SpadesSession s, bool Function(SpadesSession) stop) {
    while (!stop(s)) {
      switch (s.phase) {
        case SpadesPhase.bidding:
          if (s.isHumanTurn) {
            s.bid(0, s.suggestedBid());
          } else {
            s.stepBot();
          }
        case SpadesPhase.playing:
          if (s.isHumanTurn) {
            s.play(0, s.bots[0].choosePlay(SpadesBotView.of(s.game, 0)));
          } else {
            s.stepBot();
          }
        case SpadesPhase.handOver:
          s.nextHand();
        case SpadesPhase.gameOver:
          return;
      }
    }
  }

  void expectSameState(SpadesSession a, SpadesSession b) {
    expect(b.phase, a.phase);
    expect(b.game.handNumber, a.game.handNumber);
    expect(b.game.dealer, a.game.dealer);
    expect(b.game.currentTurn, a.game.currentTurn);
    expect(b.game.bids, a.game.bids);
    expect(b.game.tricksTaken, a.game.tricksTaken);
    expect(b.game.scores, a.game.scores);
    expect(b.game.bags, a.game.bags);
    expect(b.game.isSpadesBroken, a.game.isSpadesBroken);
    expect(b.game.playedCards, a.game.playedCards);
    for (var seat = 0; seat < 4; seat++) {
      expect(b.game.hand(seat), a.game.hand(seat), reason: 'seat $seat');
    }
    expect(b.moves, a.moves);
  }

  test('bots act only when it is not your turn', () {
    final s = SpadesSession(seed: 7, firstDealer: 3); // seat 0 bids first
    expect(s.isHumanTurn, isTrue);
    expect(s.botToAct, isFalse);
    expect(() => s.stepBot(), throwsStateError);
    s.bid(0, 3);
    expect(s.botToAct, isTrue);
    s.stepBot();
    s.stepBot();
    s.stepBot();
    expect(s.phase, SpadesPhase.playing);
    expect(s.isHumanTurn, isTrue); // left of dealer 3 leads
  });

  test('the bid hint is a legal bid for your hand', () {
    for (var seed = 0; seed < 50; seed++) {
      final s = SpadesSession(seed: seed, firstDealer: 3);
      final hint = s.suggestedBid();
      expect(s.game.rules.isLegalBid(hint), isTrue, reason: 'seed $seed');
    }
  });

  test('save and replay rebuild the same game mid-trick', () {
    final s = SpadesSession(seed: 1234, firstDealer: 1);
    var steps = 0;
    drive(s, (_) => ++steps > 37); // part-way through hand 1
    expect(s.phase, SpadesPhase.playing);
    expect(s.game.currentTrick!.plays, isNotEmpty);
    final copy = SpadesSession.decode(s.encode())!;
    expectSameState(s, copy);
  });

  test('save and replay rebuild a game across several hands', () {
    for (final seed in [3, 99, 4242]) {
      final s = SpadesSession(seed: seed, firstDealer: seed % 4);
      drive(s, (x) => x.game.handNumber >= 3 && x.moves.length % 11 == 0);
      final copy = SpadesSession.decode(s.encode())!;
      expectSameState(s, copy);
      // And the copy keeps playing the same as the original.
      drive(s, (x) => x.phase == SpadesPhase.gameOver);
      drive(copy, (x) => x.phase == SpadesPhase.gameOver);
      expect(copy.game.scores, s.game.scores, reason: 'seed $seed');
      expect(copy.game.winningTeam, s.game.winningTeam);
    }
  });

  test('a finished game saves and replays to game over', () {
    final s = SpadesSession(seed: 55, firstDealer: 2);
    drive(s, (x) => x.phase == SpadesPhase.gameOver);
    final copy = SpadesSession.decode(s.encode())!;
    expect(copy.phase, SpadesPhase.gameOver);
    expect(copy.game.winningTeam, s.game.winningTeam);
  });

  test('bad or foreign saves load as nothing, never half a game', () {
    expect(SpadesSession.decode(null), isNull);
    expect(SpadesSession.decode(''), isNull);
    expect(SpadesSession.decode('not json'), isNull);
    expect(
      SpadesSession.decode('{"v":99,"seed":1,"dealer":0,"moves":[]}'),
      isNull,
    );
    // An illegal move in the log (seat 2 bidding first) fails the replay.
    expect(
      SpadesSession.decode('{"v":1,"seed":1,"dealer":3,"moves":["b2:3"]}'),
      isNull,
    );
    expect(
      SpadesSession.decode('{"v":1,"seed":1,"dealer":3,"moves":["x0:1"]}'),
      isNull,
    );
  });

  test('fresh sessions get different seeds', () {
    final r = math.Random(1);
    final a = SpadesSession.fresh(random: r);
    final b = SpadesSession.fresh(random: r);
    expect(a.seed, isNot(b.seed));
    expect(a.firstDealer, inInclusiveRange(0, 3));
  });

  test('memory save slot round-trips', () async {
    final slot = MemorySpadesSaveSlot();
    expect(await slot.read(), isNull);
    await slot.write('x');
    expect(await slot.read(), 'x');
    await slot.clear();
    expect(await slot.read(), isNull);
  });

  test('hand summary lines name the contract, nil and bags', () {
    const rules = SpadesRules.standard;
    final t = scoreTeamHand(
      rules: rules,
      team: 0,
      bids: [4, 0],
      tricks: [6, 1],
      bagsBefore: 9,
    );
    final lines = describeTeamHand(t, [4, 3, 0, 2], [6, 3, 1, 3], rules);
    expect(lines.first, 'Contract 4, took 6: made +40');
    expect(lines, contains('Partner nil failed -100'));
    expect(lines, contains('Bags +3 (+3)'));
    expect(lines, contains('Bag penalty x1: -100'));
    expect(lines.last, contains('bags now 2'));
  });
}
