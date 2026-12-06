import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:idle_plaza/src/spades/net/net.dart';

/// The LAN table broadcast over real UDP on loopback: a host's signed
/// listing goes out, the browser verifies the signature and lists it, and
/// forged or stale datagrams are ignored. Pure Dart.
void main() {
  Future<void> waitFor(bool Function() cond, String what) async {
    final end = DateTime.now().add(const Duration(seconds: 10));
    while (!cond()) {
      if (DateTime.now().isAfter(end)) fail('timed out waiting for $what');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test(
    'listing round trip on loopback: signed, verified, listed, joinable',
    () async {
      final id = await SpadesIdentity.random(displayName: 'Kiro');
      final host = SpadesTableHost(
        identity: id,
        transport: LanSpadesTransport(
          id,
          bindAddress: InternetAddress.loopbackIPv4,
          port: 0,
        ),
        codeRequired: true,
      );
      await host.open();
      final browser = SpadesLanBrowser(
        port: 0,
        bindAddress: InternetAddress.loopbackIPv4,
        life: const Duration(milliseconds: 600),
      );
      await browser.start();
      final announcer = SpadesLanAnnouncer(
        host.listing,
        port: browser.boundPort!,
        broadcast: false,
        targets: [InternetAddress.loopbackIPv4],
        interval: const Duration(milliseconds: 100),
      );
      await announcer.start();

      await waitFor(() => browser.current.isNotEmpty, 'a listing');
      final l = browser.current.single;
      expect(await l.verify(), isTrue);
      expect(l.hostKey, id.pubkeyHex);
      expect(l.hostName, 'Kiro');
      expect(l.tableId, host.tableId);
      expect(l.codeRequired, isTrue);
      expect(l.joinable, isTrue);
      expect(l.openSeats, 3);
      expect(l.endpoint.address['port'], host.endpoint!.address['port']);

      // The list follows the lobby: start the game and it is not joinable.
      host.start();
      await waitFor(() => browser.current.single.started, 'started listing');
      expect(browser.current.single.joinable, isFalse);

      // Silence: the table drops off the list after its life.
      await announcer.stop();
      await waitFor(() => browser.current.isEmpty, 'expiry');

      await browser.stop();
      await host.close();
    },
  );

  test('forged, tampered and oversized datagrams are ignored', () async {
    final id = await SpadesIdentity.random(displayName: 'Real');
    final browser = SpadesLanBrowser(
      port: 0,
      bindAddress: InternetAddress.loopbackIPv4,
    );
    await browser.start();
    final sock = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = browser.boundPort!;
    final lobby = SpadesLobby(
      tableId: randomSpadesHex(16),
      hostKey: id.pubkeyHex,
      hostName: 'Real',
      seats: [
        const SpadesSeat(index: 0, kind: SpadesSeatKind.human),
        for (var i = 1; i < 4; i++) SpadesSeat.openSeat(i),
      ],
      started: false,
      rulesSummary: 'To 500',
    );
    final good = await TableListing.sign(
      host: id,
      lobby: lobby,
      endpoint: SpadesEndpoint.lan('127.0.0.1', 5078),
    );

    // Tampered: the address swapped after signing.
    final tampered = jsonDecode(good.encode()) as Map<String, dynamic>;
    tampered['endpoint'] = {'kind': 'lan', 'ip': '10.0.0.66', 'port': 5078};
    sock.send(
      utf8.encode(jsonEncode(tampered)),
      InternetAddress.loopbackIPv4,
      port,
    );
    // Forged: signed by a different key than the host key it claims.
    final other = await SpadesIdentity.random();
    final forged = jsonDecode(good.encode()) as Map<String, dynamic>;
    forged['sig'] = await other.sign(good.signingBytes);
    sock.send(
      utf8.encode(jsonEncode(forged)),
      InternetAddress.loopbackIPv4,
      port,
    );
    // Junk and an oversized packet.
    sock.send(utf8.encode('not json'), InternetAddress.loopbackIPv4, port);
    sock.send(List<int>.filled(5000, 0x41), InternetAddress.loopbackIPv4, port);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(browser.current, isEmpty);

    // The real one gets through.
    sock.send(utf8.encode(good.encode()), InternetAddress.loopbackIPv4, port);
    await waitFor(() => browser.current.isNotEmpty, 'good listing');
    expect(browser.current.single.endpoint.address['ip'], '127.0.0.1');

    // An older copy (replay) never replaces the newer one.
    final newer = await TableListing.sign(
      host: id,
      lobby: lobby,
      endpoint: SpadesEndpoint.lan('127.0.0.1', 5078),
      now: DateTime.now().add(const Duration(seconds: 5)),
    );
    sock.send(utf8.encode(newer.encode()), InternetAddress.loopbackIPv4, port);
    await waitFor(
      () => browser.current.single.timestampMs == newer.timestampMs,
      'newer listing',
    );
    sock.send(utf8.encode(good.encode()), InternetAddress.loopbackIPv4, port);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(browser.current.single.timestampMs, newer.timestampMs);

    sock.close();
    await browser.stop();
  });

  test('a guest joins from a heard listing with the host key pinned', () async {
    final id = await SpadesIdentity.random(displayName: 'Host');
    final host = SpadesTableHost(
      identity: id,
      transport: LanSpadesTransport(
        id,
        bindAddress: InternetAddress.loopbackIPv4,
        port: 0,
      ),
    );
    await host.open();
    final l = (await host.listing())!;
    final parsed = TableListing.tryParse(l.encode())!;
    expect(await parsed.verify(), isTrue);
    final gid = await SpadesIdentity.random(displayName: 'Guest');
    final g = SpadesTableGuest(
      identity: gid,
      transport: LanSpadesTransport(gid, pingInterval: null),
      endpoint: parsed.endpoint,
      expectHostKey: parsed.hostKey,
      tableId: parsed.tableId,
      reconnectAttempts: 0,
    );
    await g.join();
    expect(g.seat, 1);
    await g.dispose();
    await host.close();
  });

  test('ports: listings on UDP 5079, tables on TCP 5078', () {
    expect(spadesLanListingPort, 5079);
    expect(spadesLanDefaultPort, 5078);
  });
}
