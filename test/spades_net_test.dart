import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:idle_plaza/src/spades/net/net.dart';
import 'package:idle_plaza/src/spades/spades.dart';

/// Spades tables over real loopback sockets: one host, guests on the same
/// machine, the real WebSocket transport and handshake. Pure Dart.
///
/// Run in a sandbox with NO_PROXY=127.0.0.1,localhost so dart:io does not
/// send loopback traffic through an HTTP proxy.

/// A transport that records every frame a guest receives and lets a test
/// cut the link (a phone dropping off Wi-Fi).
class TapTransport implements SpadesTransport {
  TapTransport(this.inner);
  final SpadesTransport inner;
  final List<String> received = [];
  final List<SpadesLink> links = [];
  final List<SpadesListener> listeners = [];
  final List<SpadesLink> hostLinks = [];

  @override
  Future<SpadesListener> listen() async {
    final l = await inner.listen();
    listeners.add(l);
    l.events.listen((e) {
      if (e is SpadesPeerConnected) hostLinks.add(e.link);
    });
    return l;
  }

  @override
  Future<SpadesLink> connect(SpadesEndpoint to, {String? expectHostKey}) async {
    final l = await inner.connect(to, expectHostKey: expectHostKey);
    final t = _TapLink(l, received);
    links.add(t);
    return t;
  }

  /// Cuts the newest link without a goodbye.
  Future<void> cut() => links.last.close();
}

class _TapLink implements SpadesLink {
  _TapLink(this.inner, this.log);
  final SpadesLink inner;
  final List<String> log;

  @override
  String get peerKey => inner.peerKey;
  @override
  Stream<String> get frames => inner.frames.map((f) {
    log.add(f);
    return f;
  });
  @override
  void send(String frame) => inner.send(frame);
  @override
  Future<void> get done => inner.done;
  @override
  bool get isClosed => inner.isClosed;
  @override
  Future<void> close() => inner.close();
}

/// A key slot whose storage always fails, for identity error tests.
class _FailingKeySlot implements SpadesKeySlot {
  _FailingKeySlot({this.failRead = false, this.failWrite = false});

  final bool failRead;
  final bool failWrite;
  String? value;
  int writes = 0;

  @override
  Future<String?> read() async {
    if (failRead) throw StateError('storage unavailable');
    return value;
  }

  @override
  Future<void> write(String v) async {
    writes++;
    if (failWrite) throw StateError('storage unavailable');
    value = v;
  }
}

/// A key slot that accepts writes but never actually keeps them.
class _DroppingKeySlot implements SpadesKeySlot {
  @override
  Future<String?> read() async => null;

  @override
  Future<void> write(String v) async {}
}

LanSpadesTransport lan(SpadesIdentity id, {int port = 0}) => LanSpadesTransport(
  id,
  bindAddress: InternetAddress.loopbackIPv4,
  port: port,
  pingInterval: null,
);

SpadesTableHost makeHost(
  SpadesIdentity id, {
  SpadesTransport? transport,
  bool codeRequired = false,
  Duration rejoinGrace = const Duration(seconds: 30),
  Duration botDelay = const Duration(milliseconds: 1),
  int? seed,
  int? firstDealer,
}) => SpadesTableHost(
  identity: id,
  transport: transport ?? lan(id),
  codeRequired: codeRequired,
  rejoinGrace: rejoinGrace,
  botDelay: botDelay,
  trickPause: const Duration(milliseconds: 1),
  handPause: const Duration(milliseconds: 1),
  seed: seed,
  firstDealer: firstDealer,
);

SpadesTableGuest makeGuest(
  SpadesIdentity id,
  SpadesTableHost host, {
  SpadesTransport? transport,
  String? expectHostKey,
  String? code,
  bool pinned = true,
  int reconnectAttempts = 0,
}) => SpadesTableGuest(
  identity: id,
  transport: transport ?? lan(id),
  endpoint: host.endpoint!,
  tableId: host.tableId,
  expectHostKey: expectHostKey ?? (pinned ? host.identity.pubkeyHex : null),
  code: code,
  reconnectAttempts: reconnectAttempts,
  reconnectDelay: const Duration(milliseconds: 50),
);

/// Plays [c]'s seat automatically: the hint bid, then the first legal card.
/// Returns a subscription to cancel.
StreamSubscription<void> autoPlay(SpadesTableClient c) {
  var actedSeq = -1;
  void act() {
    final st = c.state;
    if (st == null || !st.myTurn || st.seq == actedSeq) return;
    if (c.status != SpadesTableStatus.playing) return;
    actedSeq = st.seq;
    if (st.phase == SpadesPhase.bidding) {
      c.bid(st.hint ?? 1);
    } else if (st.phase == SpadesPhase.playing && st.legal.isNotEmpty) {
      c.play(st.legal.first);
    }
  }

  final sub = c.changes.listen((_) => act());
  scheduleMicrotask(act);
  return sub;
}

Future<void> waitFor(
  bool Function() cond, {
  Duration timeout = const Duration(seconds: 20),
  String what = 'condition',
}) async {
  final end = DateTime.now().add(timeout);
  while (!cond()) {
    if (DateTime.now().isAfter(end)) fail('timed out waiting for $what');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// The 13 cards each seat was dealt in each hand, from a finished game's
/// record (seed + moves), by replay.
Map<int, List<Set<Card>>> dealtHands(String record, SpadesRules rules) {
  final m = jsonDecode(record) as Map<String, dynamic>;
  final s = SpadesSession(
    seed: m['seed'] as int,
    firstDealer: m['dealer'] as int,
    rules: rules,
  );
  final out = <int, List<Set<Card>>>{};
  void snap() => out[s.game.handNumber] = [
    for (var i = 0; i < 4; i++) s.game.hand(i).toSet(),
  ];
  snap();
  for (final mv in (m['moves'] as List).cast<String>()) {
    if (mv == 'n') {
      s.nextHand();
      snap();
      continue;
    }
    final seat = int.parse(mv.substring(1, mv.indexOf(':')));
    final arg = mv.substring(mv.indexOf(':') + 1);
    if (mv[0] == 'b') {
      s.bid(seat, int.parse(arg));
    } else {
      s.play(seat, Card.parse(arg));
    }
  }
  return out;
}

void main() {
  final hosts = <SpadesTableHost>[];
  final guests = <SpadesTableGuest>[];
  final subs = <StreamSubscription<void>>[];

  tearDown(() async {
    for (final s in subs) {
      await s.cancel();
    }
    subs.clear();
    for (final g in guests) {
      await g.dispose();
    }
    guests.clear();
    for (final h in hosts) {
      await h.close();
    }
    hosts.clear();
  });

  Future<SpadesTableHost> openHost(
    SpadesIdentity id, {
    SpadesTransport? transport,
    bool codeRequired = false,
    Duration rejoinGrace = const Duration(seconds: 30),
    Duration botDelay = const Duration(milliseconds: 1),
    int? seed,
    int? firstDealer,
  }) async {
    final h = makeHost(
      id,
      transport: transport,
      codeRequired: codeRequired,
      rejoinGrace: rejoinGrace,
      botDelay: botDelay,
      seed: seed,
      firstDealer: firstDealer,
    );
    hosts.add(h);
    await h.open();
    return h;
  }

  test('a full 4-player game over sockets runs to game over; hands stay '
      'hidden and the seed is revealed only after game over', () async {
    final hostId = await SpadesIdentity.random(displayName: 'Kiro');
    final host = await openHost(hostId);
    final taps = <TapTransport>[];
    for (var i = 0; i < 3; i++) {
      final id = await SpadesIdentity.random(displayName: 'Guest $i');
      final tap = TapTransport(lan(id));
      taps.add(tap);
      final g = makeGuest(id, host, transport: tap);
      guests.add(g);
      await g.join();
    }
    expect(host.lobby.humans, 4);
    expect([for (final g in guests) g.seat]..sort(), [1, 2, 3]);

    host.start();
    subs.add(autoPlay(host.local));
    for (final g in guests) {
      subs.add(autoPlay(g));
    }
    await waitFor(
      () => guests.every((g) => g.gameOver),
      timeout: const Duration(seconds: 90),
      what: 'game over on every guest',
    );
    final session = host.session!;
    expect(session.phase, SpadesPhase.gameOver);
    expect(host.local.status, SpadesTableStatus.ended);

    for (var i = 0; i < 3; i++) {
      final g = guests[i];
      final frames = taps[i].received;
      final endIdx = frames.indexWhere((f) => f.contains('"t":"end"'));
      expect(endIdx, greaterThan(0));
      // Seed reveal only after game over: no earlier frame carries the
      // seed, the record or the move log.
      for (final f in frames.take(endIdx)) {
        expect(f.contains('"record"'), isFalse);
        expect(f.contains('"seed"'), isFalse);
        expect(f.contains('"moves"'), isFalse);
      }
      final end = jsonDecode(frames[endIdx]) as Map<String, dynamic>;
      expect(end['over'], isTrue);
      final rec = jsonDecode(end['record'] as String) as Map<String, dynamic>;
      expect(rec['seed'], session.seed);
      expect(g.record, isNotNull);

      // The record replays to the same final scores.
      final replay = g.replayRecord()!;
      expect(replay.phase, SpadesPhase.gameOver);
      expect(replay.game.scores, session.game.scores);

      // Hidden hands: every state this guest got holds only its own cards,
      // and never a field naming other hands.
      final dealt = dealtHands(g.record!, session.rules);
      var states = 0;
      for (final f in frames) {
        final m = jsonDecode(f) as Map<String, dynamic>;
        if (m['t'] != 'state') continue;
        states++;
        final st = m['state'] as Map<String, dynamic>;
        expect(st.containsKey('hands'), isFalse);
        expect(st['seat'], g.seat);
        final hand = [
          for (final c in st['hand'] as List) Card.parse(c as String),
        ];
        expect(hand.length, (st['sizes'] as List)[g.seat]);
        final mine = dealt[st['hand_no'] as int]![g.seat];
        expect(mine.containsAll(hand), isTrue, reason: 'only own cards');
      }
      expect(states, greaterThan(50));
    }
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('1 human + 3 bots plays to game over', () async {
    final host = await openHost(
      await SpadesIdentity.random(displayName: 'Solo'),
    );
    host.start();
    expect(
      [for (final s in host.lobby.seats) s.kind],
      [
        SpadesSeatKind.human,
        SpadesSeatKind.bot,
        SpadesSeatKind.bot,
        SpadesSeatKind.bot,
      ],
    );
    subs.add(autoPlay(host.local));
    await waitFor(
      () => host.session!.phase == SpadesPhase.gameOver,
      timeout: const Duration(seconds: 60),
      what: 'game over',
    );
    expect(host.local.endedReason, startsWith('Game over'));
  }, timeout: const Timeout(Duration(seconds: 90)));

  test('illegal and out-of-turn moves get a nack and change nothing', () async {
    // Dealer 3: seat 0 (the host) bids first, so the guest at seat 1 is
    // out of turn. Long bot delay keeps the table still.
    final host = await openHost(
      await SpadesIdentity.random(displayName: 'Host'),
      seed: 42,
      firstDealer: 3,
      botDelay: const Duration(seconds: 30),
    );
    final g = makeGuest(await SpadesIdentity.random(displayName: 'G'), host);
    guests.add(g);
    await g.join();
    expect(g.seat, 1);
    host.start();
    await waitFor(() => g.state != null, what: 'first state');

    final movesBefore = host.session!.moves.length;
    g.bid(3); // out of turn
    await waitFor(
      () => g.lastError?.contains('out of turn') == true,
      what: 'nack out of turn',
    );
    expect(host.session!.moves.length, movesBefore);

    host.local.bid(2);
    await waitFor(() => g.state!.myTurn, what: 'guest turn');
    g.bid(14); // illegal bid
    await waitFor(
      () => g.lastError?.contains('illegal bid') == true,
      what: 'nack illegal bid',
    );
    g.play(g.state!.hand.first); // play during bidding
    await waitFor(
      () => g.lastError?.contains('not playing now') == true,
      what: 'nack play while bidding',
    );
    expect(host.session!.moves.length, movesBefore + 1);

    g.bid(3);
    await waitFor(() => g.state!.bids[1] == 3, what: 'legal bid accepted');
    expect(g.lastError, isNull);
  });

  test(
    'a card the guest does not hold, or may not play, gets a nack',
    () async {
      final host = await openHost(
        await SpadesIdentity.random(displayName: 'Host'),
        seed: 7,
        firstDealer: 0, // seat 1 bids and leads first
        botDelay: const Duration(milliseconds: 1),
      );
      final g = makeGuest(await SpadesIdentity.random(displayName: 'G'), host);
      guests.add(g);
      await g.join();
      host.start();
      subs.add(autoPlay(host.local));
      await waitFor(() => g.state?.myTurn == true, what: 'guest bid turn');
      g.bid(3);
      await waitFor(
        () => g.state?.phase == SpadesPhase.playing && g.state!.myTurn,
        what: 'guest lead',
      );
      final st = g.state!;
      final notMine = standardDeck().firstWhere((c) => !st.hand.contains(c));
      g.play(notMine);
      await waitFor(
        () => g.lastError?.contains('does not hold') == true,
        what: 'nack not held',
      );
      // Seed 7 gives seat 1 spades and other suits: leading a spade before
      // spades are broken is illegal.
      final illegal = st.hand.where((c) => !st.legal.contains(c)).toList();
      expect(illegal, isNotEmpty);
      g.play(illegal.first);
      await waitFor(
        () => g.lastError?.contains('not a legal play') == true,
        what: 'nack illegal',
      );
      expect(host.session!.game.hand(1).length, 13);
      g.play(st.legal.first);
      await waitFor(() => g.state!.hand.length == 12, what: 'legal play');
    },
  );

  test('a wrong pinned host key is refused', () async {
    final host = await openHost(await SpadesIdentity.random());
    final other = await SpadesIdentity.random();
    final g = makeGuest(
      await SpadesIdentity.random(),
      host,
      expectHostKey: other.pubkeyHex,
    );
    await expectLater(
      g.join(),
      throwsA(
        isA<SpadesNetError>().having(
          (e) => e.message,
          'message',
          contains('did not match'),
        ),
      ),
    );
    expect(host.lobby.humans, 1);
  });

  test('a wrong or missing code is refused on a private table; the right '
      'code joins', () async {
    final host = await openHost(
      await SpadesIdentity.random(),
      codeRequired: true,
    );
    final wrong = host.code == '000000' ? '111111' : '000000';
    final g1 = makeGuest(
      await SpadesIdentity.random(),
      host,
      code: wrong,
      pinned: false,
    );
    await expectLater(
      g1.join(),
      throwsA(
        isA<SpadesNetError>().having(
          (e) => e.message,
          'm',
          'Wrong table code.',
        ),
      ),
    );
    final g2 = makeGuest(await SpadesIdentity.random(), host, pinned: false);
    await expectLater(
      g2.join(),
      throwsA(
        isA<SpadesNetError>().having(
          (e) => e.message,
          'm',
          contains('6-digit code'),
        ),
      ),
    );
    final g3 = makeGuest(
      await SpadesIdentity.random(),
      host,
      code: host.code,
      pinned: false,
    );
    guests.add(g3);
    await g3.join();
    expect(g3.seat, 1);
    expect(host.lobby.humans, 2);
  });

  test('drop -> a bot takes the seat after the grace period -> rejoin gives '
      'it back', () async {
    final host = await openHost(
      await SpadesIdentity.random(displayName: 'Host'),
      rejoinGrace: const Duration(milliseconds: 200),
      botDelay: const Duration(milliseconds: 20),
    );
    final gid = await SpadesIdentity.random(displayName: 'Dropper');
    final tap = TapTransport(lan(gid));
    final g = makeGuest(gid, host, transport: tap);
    guests.add(g);
    await g.join();
    host.start();
    subs.add(autoPlay(host.local));
    subs.add(autoPlay(g));
    await waitFor(() => host.session!.moves.length > 8, what: 'some play');

    await tap.cut();
    await waitFor(() => !host.lobby.seats[1].connected, what: 'host sees drop');
    expect(host.lobby.seats[1].botStandIn, isFalse, reason: 'still in grace');
    await waitFor(() => host.lobby.seats[1].botStandIn, what: 'bot stands in');
    final at = host.session!.moves.length;
    await waitFor(
      () => host.session!.moves
          .skip(at)
          .any((m) => m.startsWith('b1:') || m.startsWith('p1:')),
      what: 'bot moves for seat 1',
    );
    expect(g.canRejoin, isTrue);

    await g.rejoin();
    await waitFor(
      () => host.lobby.seats[1].connected && !host.lobby.seats[1].botStandIn,
      what: 'seat back',
    );
    expect(g.seat, 1);
    expect(g.status, SpadesTableStatus.playing);
    final seqAfter = g.state!.seq;
    await waitFor(() => g.state!.seq > seqAfter, what: 'states flow again');
  }, timeout: const Timeout(Duration(seconds: 60)));

  test(
    'host closes the table -> every guest gets "Host left the table."',
    () async {
      final host = await openHost(await SpadesIdentity.random());
      for (var i = 0; i < 3; i++) {
        final g = makeGuest(
          await SpadesIdentity.random(),
          host,
          reconnectAttempts: 1,
        );
        guests.add(g);
        await g.join();
      }
      host.start();
      await waitFor(() => guests.every((g) => g.state != null), what: 'states');
      await host.close();
      await waitFor(
        () => guests.every((g) => g.status == SpadesTableStatus.ended),
        what: 'ended everywhere',
      );
      for (final g in guests) {
        expect(g.endedReason, 'Host left the table.');
        expect(g.gameOver, isFalse);
        expect(g.record, isNull, reason: 'no seed reveal without game over');
      }
    },
  );

  test('host phone vanishes (no goodbye) -> every guest gets "Host left the '
      'table."', () async {
    final hid = await SpadesIdentity.random();
    final htap = TapTransport(lan(hid));
    final host = await openHost(
      hid,
      transport: htap,
      botDelay: const Duration(seconds: 30),
    );
    for (var i = 0; i < 3; i++) {
      final g = makeGuest(
        await SpadesIdentity.random(),
        host,
        reconnectAttempts: 2,
      );
      guests.add(g);
      await g.join();
    }
    host.start();
    await waitFor(() => guests.every((g) => g.state != null), what: 'states');
    // Kill the listener and every socket without sending `end`.
    await htap.listeners.single.close();
    await waitFor(
      () => guests.every((g) => g.status == SpadesTableStatus.ended),
      what: 'ended everywhere',
    );
    for (final g in guests) {
      expect(g.endedReason, 'Host left the table.');
      expect(g.linkStatus, SpadesLinkStatus.offline);
    }
  });

  test('no new player joins after Start', () async {
    final host = await openHost(await SpadesIdentity.random());
    host.start();
    final late = makeGuest(await SpadesIdentity.random(), host);
    await expectLater(
      late.join(),
      throwsA(
        isA<SpadesNetError>().having(
          (e) => e.message,
          'm',
          contains('already started'),
        ),
      ),
    );
  });

  test(
    'lobby: host moves a guest to pick partners; guest asks for a seat',
    () async {
      final host = await openHost(await SpadesIdentity.random());
      final g = makeGuest(
        await SpadesIdentity.random(displayName: 'Pat'),
        host,
      );
      guests.add(g);
      await g.join();
      expect(g.seat, 1);
      expect(host.moveSeat(1, 2), isTrue);
      await waitFor(() => g.seat == 2, what: 'guest moved to partner seat');
      g.requestSeat(3);
      await waitFor(() => g.seat == 3, what: 'guest moved itself');
      expect(host.lobby.seats[2].isOpen, isTrue);
    },
  );

  test('host port: 5078-style fallback to the next free port', () async {
    final blocker = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final id = await SpadesIdentity.random();
    final l = await lan(id, port: blocker.port).listen();
    expect(l.endpoint.address['port'], blocker.port + 1);
    await l.close();
    await blocker.close();
    expect(spadesLanDefaultPort, 5078);
    expect(spadesLanPortFallbacks, 10);
  });

  test(
    'player key: first use is explicit, then the same key every time',
    () async {
      final slot = MemorySpadesKeySlot();
      // Nothing saved yet: loading creates nothing.
      expect(await SpadesIdentity.loadExisting(slot), isNull);
      expect(slot.value, isNull);
      final a = await SpadesIdentity.createAndSave(slot);
      expect(isSpadesHex(slot.value, 64), isTrue);
      final saved = slot.value;
      final b = await SpadesIdentity.loadExisting(slot);
      expect(b!.pubkeyHex, a.pubkeyHex);
      final sig = await a.sign([1, 2, 3]);
      expect(await spadesVerify([1, 2, 3], sig, b.pubkeyHex), isTrue);
      // Creating again never replaces the saved key.
      final c = await SpadesIdentity.createAndSave(slot);
      expect(c.pubkeyHex, a.pubkeyHex);
      expect(slot.value, saved);
    },
  );

  test(
    'player key: a corrupt saved value stops loading and is not overwritten',
    () async {
      for (final corrupt in ['not a key', '', 'A' * 64, 'ab' * 16]) {
        final slot = MemorySpadesKeySlot(corrupt);
        await expectLater(
          SpadesIdentity.loadExisting(slot),
          throwsA(
            isA<SpadesIdentityError>().having(
              (e) => e.problem,
              'problem',
              SpadesIdentityProblem.corruptSaved,
            ),
          ),
        );
        expect(slot.value, corrupt);
        // Explicit creation refuses to overwrite it too.
        await expectLater(
          SpadesIdentity.createAndSave(slot),
          throwsA(
            isA<SpadesIdentityError>().having(
              (e) => e.problem,
              'problem',
              SpadesIdentityProblem.corruptSaved,
            ),
          ),
        );
        expect(slot.value, corrupt);
      }
    },
  );

  test(
    'player key: a read failure is not a first launch and writes nothing',
    () async {
      final slot = _FailingKeySlot(failRead: true);
      await expectLater(
        SpadesIdentity.loadExisting(slot),
        throwsA(
          isA<SpadesIdentityError>().having(
            (e) => e.problem,
            'problem',
            SpadesIdentityProblem.readFailed,
          ),
        ),
      );
      await expectLater(
        SpadesIdentity.createAndSave(slot),
        throwsA(
          isA<SpadesIdentityError>().having(
            (e) => e.problem,
            'problem',
            SpadesIdentityProblem.readFailed,
          ),
        ),
      );
      expect(slot.writes, 0);
      expect(slot.value, isNull);
    },
  );

  test('player key: a write failure is surfaced, never swallowed', () async {
    final slot = _FailingKeySlot(failWrite: true);
    await expectLater(
      SpadesIdentity.createAndSave(slot),
      throwsA(
        isA<SpadesIdentityError>().having(
          (e) => e.problem,
          'problem',
          SpadesIdentityProblem.writeFailed,
        ),
      ),
    );
    expect(slot.value, isNull);
    // A write that does not stick is caught by the read-back check.
    await expectLater(
      SpadesIdentity.createAndSave(_DroppingKeySlot()),
      throwsA(
        isA<SpadesIdentityError>().having(
          (e) => e.problem,
          'problem',
          SpadesIdentityProblem.writeFailed,
        ),
      ),
    );
  });

  test('join code: 6 digits from sha256(tableId), the same for everyone', () {
    final id = randomSpadesHex(16);
    expect(spadesTableCode(id), hasLength(6));
    expect(spadesTableCode(id), spadesTableCode(id));
  });

  test('session takes house rules (default stays standard)', () {
    const house = SpadesRules(winningScore: 250);
    final s = SpadesSession(seed: 1, rules: house);
    expect(s.game.rules.winningScore, 250);
    expect(SpadesSession(seed: 1).game.rules.winningScore, 500);
  });
}
