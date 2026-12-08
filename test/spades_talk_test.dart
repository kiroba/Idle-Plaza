import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:idle_plaza/src/spades/net/net.dart';
import 'package:idle_plaza/src/spades/spades.dart';

/// Table talk (chat + emoji reactions) and Plaza-screen spectators over real
/// loopback sockets. Pure Dart.
///
/// Run in a sandbox with NO_PROXY=127.0.0.1,localhost so dart:io does not
/// send loopback traffic through an HTTP proxy.

/// Records every frame a connecting side receives.
class TapTransport implements SpadesTransport {
  TapTransport(this.inner);
  final SpadesTransport inner;
  final List<String> received = [];

  @override
  Future<SpadesListener> listen() => inner.listen();

  @override
  Future<SpadesLink> connect(SpadesEndpoint to, {String? expectHostKey}) async {
    final l = await inner.connect(to, expectHostKey: expectHostKey);
    return _TapLink(l, received);
  }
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

LanSpadesTransport lan(SpadesIdentity id) => LanSpadesTransport(
  id,
  bindAddress: InternetAddress.loopbackIPv4,
  port: 0,
  pingInterval: null,
);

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

void main() {
  final hosts = <SpadesTableHost>[];
  final guests = <SpadesTableGuest>[];
  final watchers = <SpadesTableWatcher>[];
  final subs = <StreamSubscription<void>>[];

  tearDown(() async {
    for (final s in subs) {
      await s.cancel();
    }
    subs.clear();
    for (final w in watchers) {
      await w.dispose();
    }
    watchers.clear();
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
    String name, {
    bool codeRequired = false,
    int Function()? clock,
    int maxSpectators = spadesMaxSpectators,
  }) async {
    final id = await SpadesIdentity.random(displayName: name);
    final h = SpadesTableHost(
      identity: id,
      transport: lan(id),
      codeRequired: codeRequired,
      botDelay: const Duration(milliseconds: 1),
      trickPause: const Duration(milliseconds: 1),
      handPause: const Duration(milliseconds: 1),
      clock: clock,
      maxSpectators: maxSpectators,
    );
    hosts.add(h);
    await h.open();
    return h;
  }

  Future<SpadesTableGuest> seat(
    SpadesTableHost host,
    String name, {
    SpadesTransport? transport,
  }) async {
    final id = await SpadesIdentity.random(displayName: name);
    final g = SpadesTableGuest(
      identity: id,
      transport: transport ?? lan(id),
      endpoint: host.endpoint!,
      tableId: host.tableId,
      expectHostKey: host.identity.pubkeyHex,
      reconnectAttempts: 0,
    );
    guests.add(g);
    await g.join();
    return g;
  }

  Future<SpadesTableWatcher> watch(
    SpadesTableHost host,
    String name, {
    SpadesTransport? transport,
    SpadesIdentity? id,
    String? code,
  }) async {
    final who = id ?? await SpadesIdentity.random(displayName: name);
    final w = SpadesTableWatcher(
      identity: who,
      transport: transport ?? lan(who),
      endpoint: host.endpoint!,
      tableId: host.tableId,
      expectHostKey: host.identity.pubkeyHex,
      code: code,
      welcomeTimeout: const Duration(seconds: 5),
    );
    watchers.add(w);
    await w.watch();
    return w;
  }

  test('chat and reactions relay to every seat AND every spectator, '
      'stamped with who said them', () async {
    final host = await openHost('Kiro');
    final a = await seat(host, 'Ann');
    final b = await seat(host, 'Bob');
    final w = await watch(host, 'Halo Cy');
    expect(host.spectatorCount, 1);
    expect(host.lobby.humans, 3, reason: 'a spectator takes no seat');

    a.say('gg partner');
    await waitFor(() => host.talk.length == 1, what: 'first line');
    w.say('nice hand');
    await waitFor(() => host.talk.length == 2, what: 'spectator line');
    host.local.say('thanks all');
    host.local.react('👍');
    b.react('🔥');

    final everyone = <SpadesTalkSource>[host.local, a, b, w];
    await waitFor(
      () => everyone.every((c) => c.talk.length == 5),
      what: 'five lines everywhere',
    );
    for (final c in everyone) {
      final t = c.talk;
      expect(
        [for (final l in t) l.text],
        ['gg partner', 'nice hand', 'thanks all', '👍', '🔥'],
      );
      expect([for (final l in t) l.n], [1, 2, 3, 4, 5]);
      expect(t[0].seat, a.seat);
      expect(t[0].name, 'Ann');
      expect(t[1].seat, isNull, reason: 'spectator lines carry no seat');
      expect(t[1].fromSpectator, isTrue);
      expect(t[1].name, 'Halo Cy');
      expect(t[2].seat, host.local.seat);
      expect(t[3].kind, SpadesTalkKind.react);
      expect(t[4].kind, SpadesTalkKind.react);
      expect(t[4].seat, b.seat);
    }

    // Late arrivals get the recent history.
    final late = await watch(host, 'Late');
    expect(late.talk.length, 5);
    final c = await seat(host, 'Cat');
    expect(c.talk.length, 5);
  });

  test('a spectator never receives any hand, the bid hint or the deal '
      'record, and can watch and chat but not play', () async {
    final host = await openHost('Kiro');
    final g = await seat(host, 'Ann');
    final w = await watch(host, 'Halo');
    // A tapped spectator for the frame audit.
    final wid2 = await SpadesIdentity.random(displayName: 'Halo 2');
    final tap2 = TapTransport(lan(wid2));
    final w2 = await watch(host, 'Halo 2', id: wid2, transport: tap2);

    host.start();
    subs.add(autoPlay(host.local));
    subs.add(autoPlay(g));

    // Read-only: a spectator's bid, play or seat request is refused and
    // changes nothing.
    await waitFor(() => w.state != null, what: 'first spectator view');
    final rid = await SpadesIdentity.random(displayName: 'Raw');
    final raw = await lan(rid)
        .connect(host.endpoint!, expectHostKey: host.identity.pubkeyHex);
    final rawFrames = <String>[];
    raw.frames.listen(rawFrames.add);
    raw.send(const SpadesMsg(SpadesMsg.watch, {'name': 'Halo'}).encode());
    await waitFor(
      () => rawFrames.any((f) => f.contains('"t":"watching"')),
      what: 'raw watcher admitted',
    );
    raw.send(const SpadesMsg(SpadesMsg.bid, {'n': 3, 'id': 1}).encode());
    raw.send(const SpadesMsg(SpadesMsg.play, {'card': 'AS', 'id': 2}).encode());
    raw.send(const SpadesMsg(SpadesMsg.seat, {'seat': 1, 'id': 3}).encode());
    await waitFor(
      () => rawFrames.where((f) => f.contains('"t":"nack"')).length == 3,
      what: 'three nacks',
    );
    expect(
      rawFrames.where((f) => f.contains('Spectators can watch and chat')),
      hasLength(3),
    );
    // Moves made by the bots/autoplay may have advanced the game, but no
    // seat moved and the spectator is still not seated.
    expect(host.lobby.seatOf(rid.pubkeyHex), isNull);
    expect(host.lobby.humans, 2);
    await raw.close();

    await waitFor(
      () => w2.status == SpadesTableStatus.ended,
      timeout: const Duration(seconds: 90),
      what: 'game over seen by the spectator',
    );
    expect(host.session!.phase, SpadesPhase.gameOver);

    var views = 0;
    for (final f in tap2.received) {
      expect(f.contains('"record"'), isFalse, reason: 'no deal record');
      expect(f.contains('"seed"'), isFalse);
      expect(f.contains('"moves"'), isFalse);
      final m = jsonDecode(f) as Map<String, dynamic>;
      expect(
        m['t'],
        isNot('state'),
        reason: 'seat states never go to a screen',
      );
      expect(m['t'], isNot('welcome'));
      if (m['t'] != 'view') continue;
      views++;
      final st = m['state'] as Map<String, dynamic>;
      expect(st['seat'], -1);
      expect(st['hand'], isEmpty);
      expect(st['legal'], isEmpty);
      expect(st['hint'], isNull);
      expect(st.containsKey('hands'), isFalse);
      expect(
        st.keys.toSet(),
        containsAll(['scores', 'bags', 'bids', 'tricks', 'sizes']),
      );
      // The only cards in a view are cards already face up on the table.
      final shown = <String>{
        for (final k in ['trick', 'last_trick'])
          if (st[k] != null)
            for (final p in (st[k] as Map)['plays'] as List)
              (p as List)[1] as String,
      };
      final codes = RegExp(r'"([2-9TJQKA][CDHS])"')
          .allMatches(jsonEncode(st))
          .map((x) => x.group(1)!)
          .toSet();
      expect(shown.containsAll(codes), isTrue, reason: 'face-up cards only');
    }
    expect(views, greaterThan(50));
    final end = tap2.received.lastWhere((f) => f.contains('"t":"end"'));
    expect((jsonDecode(end) as Map)['over'], isTrue);
    expect(w2.endedReason, startsWith('Game over'));
    // Players still get the record after game over, as before.
    expect(g.record, isNotNull);
  }, timeout: const Timeout(Duration(seconds: 120)));

  test('rate limit per sender and length cap; text is cleaned to plain '
      'text', () async {
    var now = 1000000;
    final host = await openHost('Kiro', clock: () => now);
    final a = await seat(host, 'Ann');
    final b = await seat(host, 'Bob');

    for (var i = 0; i < 8; i++) {
      a.say('spam $i');
    }
    await waitFor(() => a.lastError != null, what: 'rate-limit nack');
    expect(a.lastError, 'Slow down a little.');
    // Another sender is not affected by Ann's limit.
    b.say('hello');
    await waitFor(() => host.talk.any((l) => l.text == 'hello'), what: 'Bob');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final ann = host.talk.where((l) => l.seat == a.seat).toList();
    expect(ann.length, spadesChatBurst);
    expect(
      [for (final l in ann) l.text],
      [for (var i = 0; i < spadesChatBurst; i++) 'spam $i'],
    );

    // Time refills the bucket: one more line every 2 s.
    now += spadesChatRefill.inMilliseconds;
    a.say('after the wait');
    await waitFor(
      () => host.talk.any((l) => l.text == 'after the wait'),
      what: 'refilled line',
    );

    // Length cap: a 500-character line arrives as 200 characters.
    now += 60000;
    final long = List.filled(500, 'x').join();
    a.say(long);
    await waitFor(
      () => host.talk.any((l) => l.text.startsWith('xxxx')),
      what: 'capped line',
    );
    final capped = host.talk.lastWhere((l) => l.text.startsWith('xxxx'));
    expect(capped.text.runes.length, spadesChatMaxChars);
    await waitFor(
      () => b.talk.any((l) => l.n == capped.n),
      what: 'capped line at Bob',
    );
    expect(b.talk.firstWhere((l) => l.n == capped.n).text.length, 200);

    // Plain text: newlines and control characters are cleaned out, markup
    // is kept as literal text (never interpreted).
    expect(
      spadesCleanChat('  hi\n\nthere\u0007 <b>bold</b>\u202e  '),
      'hi there <b>bold</b>',
    );
    expect(spadesCleanChat(' \n\t '), isNull);
    expect(spadesCleanChat(long)!.length, spadesChatMaxChars);

    // Host-side checks don't trust the client: a raw frame with an
    // oversized or empty line is capped or refused.
    final rid = await SpadesIdentity.random(displayName: 'Raw');
    final raw = await lan(rid)
        .connect(host.endpoint!, expectHostKey: host.identity.pubkeyHex);
    final frames = <String>[];
    raw.frames.listen(frames.add);
    raw.send(const SpadesMsg(SpadesMsg.join, {'name': 'Raw'}).encode());
    await waitFor(() => frames.any((f) => f.contains('"t":"welcome"')));
    raw.send(SpadesMsg(SpadesMsg.chat, {'text': '\n\u0000 '}).encode());
    raw.send(SpadesMsg(SpadesMsg.chat, {'text': 42}).encode());
    raw.send(
      SpadesMsg(SpadesMsg.chat, {
        'text': List.filled(5000, 'y').join(),
      }).encode(),
    );
    await waitFor(
      () => host.talk.any((l) => l.text.startsWith('yyyy')),
      what: 'raw capped line',
    );
    expect(
      host.talk.lastWhere((l) => l.text.startsWith('yyyy')).text.length,
      spadesChatMaxChars,
    );
    expect(frames.where((f) => f.contains('Nothing to send.')), hasLength(2));
    await raw.close();
  });

  test('rate limiter: burst, refill, per key', () {
    var now = 0;
    final l = SpadesRateLimiter(
      burst: 3,
      refill: const Duration(seconds: 1),
      now: () => now,
    );
    expect(
      [for (var i = 0; i < 4; i++) l.allow('a')],
      [true, true, true, false],
    );
    expect(l.allow('b'), isTrue);
    now += 999;
    expect(l.allow('a'), isFalse);
    now += 2;
    expect(l.allow('a'), isTrue);
    expect(l.allow('a'), isFalse);
    now += 10000;
    expect(
      [for (var i = 0; i < 4; i++) l.allow('a')],
      [true, true, true, false],
    );
  });

  test('an emoji reaction is a talk frame of kind react; non-emoji is '
      'refused', () async {
    final host = await openHost('Kiro');
    final tap = TapTransport(
      lan(await SpadesIdentity.random(displayName: 'Ann')),
    );
    final a = await seat(host, 'Ann', transport: tap);
    final w = await watch(host, 'Halo');

    w.react('👍🏽');
    await waitFor(() => a.talk.isNotEmpty, what: 'reaction at the seat');
    final f = tap.received.lastWhere((f) => f.contains('"t":"talk"'));
    final m = jsonDecode(f) as Map<String, dynamic>;
    expect(m['v'], spadesProtocolVersion);
    final line = m['line'] as Map<String, dynamic>;
    expect(line['k'], 'react');
    expect(line['text'], '👍🏽');
    expect(line['seat'], isNull);
    expect(line['name'], 'Halo');
    expect(a.talk.single.kind, SpadesTalkKind.react);

    // The host refuses a "reaction" that is not an emoji.
    final rid = await SpadesIdentity.random(displayName: 'Raw');
    final raw = await lan(rid)
        .connect(host.endpoint!, expectHostKey: host.identity.pubkeyHex);
    final frames = <String>[];
    raw.frames.listen(frames.add);
    raw.send(const SpadesMsg(SpadesMsg.watch, {'name': 'Raw'}).encode());
    await waitFor(() => frames.any((f) => f.contains('"t":"watching"')));
    raw.send(SpadesMsg(SpadesMsg.react, {'emoji': 'hello'}).encode());
    raw.send(SpadesMsg(SpadesMsg.react, {'emoji': '👍 👍'}).encode());
    await waitFor(
      () =>
          frames.where((f) => f.contains('That is not an emoji.')).length == 2,
      what: 'two refusals',
    );
    expect(host.talk.length, 1);
    await raw.close();

    for (final ok in ['👍', '👍🏽', '👨‍👩‍👧', '1️⃣', '🇺🇸', '❤️', '♠️']) {
      expect(spadesCleanEmoji(ok), ok, reason: ok);
    }
    for (final bad in ['', 'a', ':)', '👍 👍', '1', 'hi👍', '\u202e👍']) {
      expect(spadesCleanEmoji(bad), isNull, reason: bad);
    }
  });

  test('watching rules: private table needs the code, a seated player or '
      'the host cannot also watch, and the spectator cap holds', () async {
    final host = await openHost('Kiro', codeRequired: true, maxSpectators: 1);
    await expectLater(
      watch(host, 'No code'),
      throwsA(
        isA<SpadesNetError>().having(
          (e) => e.message,
          'message',
          'This table needs its 6-digit code.',
        ),
      ),
    );
    await expectLater(
      watch(
        host,
        'Bad code',
        code: '000000' == host.code ? '111111' : '000000',
      ),
      throwsA(isA<SpadesNetError>()),
    );
    final w = await watch(host, 'Ok', code: host.code);
    expect(w.connected, isTrue);
    await expectLater(
      watch(host, 'Full', code: host.code),
      throwsA(
        isA<SpadesNetError>().having(
          (e) => e.message,
          'message',
          'This table has as many watchers as it takes.',
        ),
      ),
    );

    final open = await openHost('Open');
    final gid = await SpadesIdentity.random(displayName: 'Ann');
    final g = SpadesTableGuest(
      identity: gid,
      transport: lan(gid),
      endpoint: open.endpoint!,
      tableId: open.tableId,
      expectHostKey: open.identity.pubkeyHex,
      reconnectAttempts: 0,
    );
    guests.add(g);
    await g.join();
    await expectLater(
      watch(open, 'Ann', id: gid),
      throwsA(
        isA<SpadesNetError>().having(
          (e) => e.message,
          'message',
          'You have a seat at this table.',
        ),
      ),
    );
    await expectLater(
      watch(open, 'Host', id: open.identity),
      throwsA(isA<SpadesNetError>()),
    );
  });

  test('host closing the table tells spectators too', () async {
    final host = await openHost('Kiro');
    final w = await watch(host, 'Halo');
    hosts.remove(host);
    await host.close();
    await waitFor(
      () => w.status == SpadesTableStatus.ended,
      what: 'spectator sees the end',
    );
    expect(w.endedReason, spadesHostLeftText);
  });

  test('table state: the spectator projection holds no hand', () {
    final s = SpadesSession(seed: 7, firstDealer: 3);
    final st = SpadesTableState.forSpectator(s.game, seq: 1);
    expect(st.isSpectatorView, isTrue);
    expect(st.hand, isEmpty);
    expect(st.legal, isEmpty);
    expect(st.hint, isNull);
    expect(st.handSizes, [13, 13, 13, 13]);
    final back = SpadesTableState.fromJson(
      jsonDecode(jsonEncode(st.toJson())),
    )!;
    expect(back.isSpectatorView, isTrue);
    expect(back.hand, isEmpty);
  });
}
