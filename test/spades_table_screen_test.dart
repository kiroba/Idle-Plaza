import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idle_plaza/idle_plaza_home.dart';
import 'package:idle_plaza/spades_table_screen.dart';
import 'package:idle_plaza/src/spades/spades.dart' as sp;

/// Widget checks for the Spades table (Arcade cabinet 04).
///
/// Deal used throughout: seed 7 with East (seat 3) dealing, so you bid and
/// lead first. Your hand is 6C 8C QC 2D 4D QD 8H TH QH 2S 3S 8S 9S: on the
/// first lead spades aren't broken, so 2S is illegal and 6C is legal.
///
/// Same phone-sized viewport as the Arcade sheet tests: 360x800 logical
/// with a 48-logical-pixel system nav bar.
void main() {
  void setViewport(
    WidgetTester tester, {
    Size physical = const Size(1080, 2400),
    double bottomBar = 144,
  }) {
    tester.view.physicalSize = physical;
    tester.view.devicePixelRatio = 3.0;
    tester.view.viewPadding = FakeViewPadding(bottom: bottomBar);
    tester.view.padding = FakeViewPadding(bottom: bottomBar);
    addTearDown(tester.view.reset);
  }

  Future<sp.MemorySpadesSaveSlot> openTable(WidgetTester tester) async {
    final slot = sp.MemorySpadesSaveSlot();
    await tester.pumpWidget(
      MaterialApp(
        home: SpadesTableScreen(seed: 7, firstDealer: 3, saveSlot: slot),
      ),
    );
    await tester.pump();
    return slot;
  }

  Finder handCards() => find.byWidgetPredicate(
    (w) =>
        w.key is ValueKey<String> &&
        (w.key as ValueKey<String>).value.startsWith('hand-'),
  );

  /// Bid 3, then let the three bots bid (600 ms each).
  Future<void> bidThree(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('bid-3')));
    await tester.pump();
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 700));
    }
  }

  testWidgets('the table renders: seats, scores, hand and bid sheet', (
    tester,
  ) async {
    setViewport(tester);
    await openTable(tester);
    expect(find.text('Spades Lounge'), findsOneWidget);
    expect(find.text('You'), findsOneWidget);
    expect(find.text('West'), findsOneWidget);
    expect(find.text('Partner'), findsOneWidget);
    expect(find.text('East (D)'), findsOneWidget);
    expect(find.text('Us  (You + Partner)'), findsOneWidget);
    expect(find.text('Them  (East + West)'), findsOneWidget);
    expect(find.byKey(const ValueKey('score-0')), findsOneWidget);
    expect(find.text('bags 0'), findsNWidgets(2));
    expect(find.textContaining('Cabinet 04'), findsOneWidget);
    expect(find.text('Race to 500'), findsOneWidget);
    // The chat box sits under the table with Emoji and Send.
    expect(find.byKey(const ValueKey('spades-chat')), findsOneWidget);
    expect(find.byKey(const ValueKey('spades-emoji')), findsOneWidget);
    expect(find.byKey(const ValueKey('spades-chat-send')), findsOneWidget);
    expect(find.text('♠ not broken'), findsOneWidget);
    expect(handCards(), findsNWidgets(13));
    // You bid first: the bid sheet is up with Nil..13.
    expect(find.text('Your bid'), findsOneWidget);
    for (var n = 0; n <= 13; n++) {
      expect(find.byKey(ValueKey('bid-$n')), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('hand cards and bid buttons are big enough to tap', (
    tester,
  ) async {
    setViewport(tester);
    await openTable(tester);
    final card = tester.getSize(find.byKey(const ValueKey('hand-6C')));
    expect(card.width, greaterThanOrEqualTo(44));
    expect(card.height, greaterThanOrEqualTo(58));
    final bid = tester.getSize(find.byKey(const ValueKey('bid-3')));
    expect(bid.width, greaterThanOrEqualTo(48));
    expect(bid.height, greaterThanOrEqualTo(48));
  });

  testWidgets('bidding advances the phase to play', (tester) async {
    setViewport(tester);
    final slot = await openTable(tester);
    await bidThree(tester);
    expect(find.text('Your bid'), findsNothing);
    expect(find.byKey(const ValueKey('bid-3')), findsNothing);
    expect(find.text('Your turn — tap a card'), findsOneWidget);
    final saved = sp.SpadesSession.decode(slot.value)!;
    expect(saved.phase, sp.SpadesPhase.playing);
    expect(saved.game.bids[0], 3);
    expect(saved.game.bids.every((b) => b != null), isTrue);
  });

  testWidgets('an illegal card cannot be played; a legal one can', (
    tester,
  ) async {
    setViewport(tester);
    await openTable(tester);
    await bidThree(tester);
    // Spades aren't broken and you hold other suits: 2S can't be led.
    await tester.tap(
      find.byKey(const ValueKey('hand-2S')),
      warnIfMissed: false,
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('hand-2S')), findsOneWidget);
    expect(find.byKey(const ValueKey('trick-0')), findsNothing);
    expect(handCards(), findsNWidgets(13));
    // 6C is legal: it leaves your hand and lands in the trick.
    await tester.tap(find.byKey(const ValueKey('hand-6C')));
    await tester.pump();
    expect(find.byKey(const ValueKey('hand-6C')), findsNothing);
    expect(find.byKey(const ValueKey('trick-0')), findsOneWidget);
    expect(handCards(), findsNWidgets(12));
    // A bot answers after its delay.
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.byKey(const ValueKey('trick-1')), findsOneWidget);
  });

  testWidgets('a saved game resumes where it left off', (tester) async {
    setViewport(tester);
    final saved = sp.SpadesSession(seed: 7, firstDealer: 3)..bid(0, 3);
    final slot = sp.MemorySpadesSaveSlot(saved.encode());
    await tester.pumpWidget(
      MaterialApp(home: SpadesTableScreen(saveSlot: slot)),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('Resumed your saved game'), findsOneWidget);
    expect(find.text('Your bid'), findsNothing); // you already bid
    expect(handCards(), findsNWidgets(13));
    expect(find.byKey(const ValueKey('hand-QH')), findsOneWidget);
  });

  testWidgets('small portrait phone and landscape lay out without overflow', (
    tester,
  ) async {
    // 320x568 logical (iPhone SE class), then the same phone sideways.
    setViewport(tester, physical: const Size(960, 1704), bottomBar: 0);
    await openTable(tester);
    expect(tester.takeException(), isNull);
    expect(handCards(), findsNWidgets(13));
    tester.view.physicalSize = const Size(2400, 1080);
    await tester.pump();
    expect(tester.takeException(), isNull);
    await bidThree(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Your turn — tap a card'), findsOneWidget);
  });

  testWidgets('the Arcade Spades cabinet opens the table', (tester) async {
    setViewport(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: IdlePlazaHome(spadesSaveSlot: sp.MemorySpadesSaveSlot()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('The Arcade').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Spades Lounge'), 200);
    await tester.ensureVisible(find.text('Spades Lounge'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Spades Lounge'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Play Spades'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('Play Spades'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(SpadesTableScreen), findsOneWidget);
    expect(find.text('Play Spades'), findsNothing); // the sheet closed
  });
}
