import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:idle_plaza/src/plaza_live_tables.dart';
import 'package:idle_plaza/src/spades/net/net.dart';

/// The Plaza screens' plain-Dart side: big-screen rotation, the events
/// feed, which tables a screen shows, the Arcade's bot demo, and hearing a
/// live table on (loopback) Wi-Fi.
TableListing listing(
  String id, {
  String host = 'Kiro',
  bool started = false,
  bool codeRequired = false,
  List<String> seats = const ['human', 'open', 'open', 'open'],
}) => TableListing(
  tableId: id,
  hostKey: 'ab' * 32,
  hostName: host,
  seats: seats,
  started: started,
  rulesSummary: 'To 500',
  codeRequired: codeRequired,
  endpoint: SpadesEndpoint.lan('10.0.0.2', 5078),
  timestampMs: 0,
);

void main() {
  test('big screen rotates Info -> Live games -> Events -> Info', () {
    var p = PlazaBigScreenPanel.info;
    final seen = <String>[];
    for (var i = 0; i < 4; i++) {
      seen.add(plazaPanelTitle(p));
      p = plazaNextPanel(p);
    }
    expect(seen, ['Info', 'Live games', 'Events', 'Info']);
  });

  test('events: a table opens, goes live, closes', () {
    final now = DateTime(2026, 12, 8, 12);
    final a = listing('a' * 32);
    final aLive = listing('a' * 32, started: true);
    final b = listing('b' * 32, host: '', started: true);
    expect(
      [
        for (final e in plazaTableEvents([], [a], now)) e.text,
      ],
      ["Kiro's Spades table opened · 3 open seats"],
    );
    expect(
      [
        for (final e in plazaTableEvents([a], [aLive, b], now)) e.text,
      ],
      [
        "Kiro's Spades table started · watch it live",
        'A Spades table is live in the Arcade',
      ],
    );
    expect(
      [
        for (final e in plazaTableEvents([aLive, b], [b], now)) e.text,
      ],
      ["Kiro's Spades table closed"],
    );
    expect(plazaTableEvents([aLive], [aLive], now), isEmpty);
  });

  test('screens show live games first and never a private table', () {
    final open = listing('c' * 32);
    final live = listing('d' * 32, started: true);
    final private = listing('e' * 32, started: true, codeRequired: true);
    final shown = plazaScreenTables([open, private, live]);
    expect([for (final t in shown) t.tableId], ['d' * 32, 'c' * 32]);
  });

  test('the Arcade demo plays real games uninterrupted, public view only', () {
    final demo = SpadesDemoTable();
    var maxSeq = 0;
    for (var i = 0; i < 6000 && demo.gamesPlayed < 2; i++) {
      demo.step();
      final v = demo.view;
      expect(v.isSpectatorView, isTrue);
      expect(v.hand, isEmpty);
      expect(v.seq, greaterThan(maxSeq));
      maxSeq = v.seq;
    }
    expect(demo.gamesPlayed, 2, reason: 'loops into a new game');
  });

  test(
    'a live table announced on (loopback) Wi-Fi reaches the Plaza feed',
    () async {
      final host = await SpadesIdentity.random(displayName: 'Kiro');
      final lobby = SpadesLobby(
        tableId: randomSpadesHex(16),
        hostKey: host.pubkeyHex,
        hostName: 'Kiro',
        seats: [for (var i = 0; i < 4; i++) SpadesSeat.openSeat(i)],
        started: true,
        rulesSummary: 'To 500',
      );
      final signed = await TableListing.sign(
        host: host,
        lobby: lobby,
        endpoint: SpadesEndpoint.lan('127.0.0.1', 5078),
      );
      final browser = SpadesLanBrowser(
        port: 0,
        bindAddress: InternetAddress.loopbackIPv4,
      );
      final plaza = PlazaLiveTables(browser: () => browser);
      await plaza.acquire();
      expect(plaza.listening, isTrue);
      final announcer = SpadesLanAnnouncer(
        () async => signed,
        port: browser.boundPort!,
        broadcast: false,
        targets: [InternetAddress.loopbackIPv4],
        interval: const Duration(milliseconds: 50),
      );
      await announcer.start();
      final end = DateTime.now().add(const Duration(seconds: 5));
      while (plaza.tables.isEmpty && DateTime.now().isBefore(end)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(plaza.tables.single.started, isTrue);
      expect(plazaScreenTables(plaza.tables), hasLength(1));
      expect(plaza.events.first.text, contains('is live in the Arcade'));
      await announcer.stop();
      await plaza.release();
      expect(plaza.listening, isFalse);
    },
  );
}
