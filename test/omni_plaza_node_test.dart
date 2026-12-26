import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idle_plaza/idle_plaza_home.dart';
import 'package:idle_plaza/src/omni_plaza_node.dart';
import 'package:omni_core/omni_core.dart'
    show HubConnection, HubConnectionState, HubStatus;

OmniPlazaNode _node(HubConnection result, {MemoryNodeTokenStore? store}) =>
    OmniPlazaNode(
      tokenStore: store ?? MemoryNodeTokenStore(),
      probe: (_) async => result,
    );

void main() {
  group('statusFromConnection tells the three states apart', () {
    test('connected shows the node version', () {
      final s = statusFromConnection(const HubConnection(
        HubConnectionState.connected,
        status: HubStatus(online: true, peers: 2, version: '8.28.0'),
      ));
      expect(s.state, OmniPlazaNodeState.connected);
      expect(s.words, 'Omni Plaza node connected · v8.28.0');
      expect(s.peers, 2);
    });

    test('401 is running, wrong key — never dead', () {
      final s =
          statusFromConnection(const HubConnection(HubConnectionState.unauthorized));
      expect(s.state, OmniPlazaNodeState.wrongKey);
      expect(s.words, 'Omni Plaza node running, wrong key');
      expect(s.words.toLowerCase(), isNot(contains('dead')));
    });

    test('unreachable is not answering, and offline is fine', () {
      final s =
          statusFromConnection(const HubConnection(HubConnectionState.unreachable));
      expect(s.state, OmniPlazaNodeState.notAnswering);
      expect(s.words, 'Omni Plaza node not answering');
      expect(s.explanation, contains('work on their own'));
    });

    test('403 and other answers stay honest', () {
      expect(
        statusFromConnection(const HubConnection(HubConnectionState.forbidden))
            .state,
        OmniPlazaNodeState.refused,
      );
      final err = statusFromConnection(
          const HubConnection(HubConnectionState.error, detail: 'HTTP 500'));
      expect(err.state, OmniPlazaNodeState.error);
      expect(err.explanation, contains('HTTP 500'));
    });
  });

  group('OmniPlazaNode probe + token', () {
    test('refresh publishes the probed state', () async {
      final node = _node(const HubConnection(HubConnectionState.unreachable));
      expect(node.status.value.state, OmniPlazaNodeState.checking);
      final s = await node.refresh();
      expect(s.state, OmniPlazaNodeState.notAnswering);
      expect(node.status.value.words, 'Omni Plaza node not answering');
    });

    test('saved token is sent to the probe; none saved sends null', () async {
      final seen = <String?>[];
      final store = MemoryNodeTokenStore('sekrit');
      final node = OmniPlazaNode(
        tokenStore: store,
        probe: (token) async {
          seen.add(token);
          return const HubConnection(HubConnectionState.connected,
              status: HubStatus(online: true, peers: 0, version: '8.28.0'));
        },
      );
      await node.refresh();
      expect(seen, ['sekrit']);
      expect(node.hasToken, isTrue);

      await node.saveToken('  ');
      expect(seen.last, isNull);
      expect(node.hasToken, isFalse);
      expect(await store.read(), '');
    });

    test('a throwing probe reads as not answering, never throws', () async {
      final node = OmniPlazaNode(
        tokenStore: MemoryNodeTokenStore(),
        probe: (_) async => throw StateError('boom'),
      );
      final s = await node.refresh();
      expect(s.state, OmniPlazaNodeState.notAnswering);
    });

    test('signal client is built for the local node, sends nothing', () {
      final node = _node(const HubConnection(HubConnectionState.unreachable));
      final signal = node.signalClient(
        pubkeyHex: 'a' * 64,
        sign: (_) async => 'b' * 128,
      );
      expect(signal.hub.host, '127.0.0.1');
      expect(signal.hub.ipcPort, 5000);
      expect(node.hub.host, '127.0.0.1');
      expect(node.hub.telemetryPort, 9100);
    });
  });

  // The chip sits below the scene card in the "All places" ListView; a tall viewport
  // builds it without scrolling.
  void tallViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
  }

  testWidgets('Plaza Hub shows the chip; offline does not block the Plaza',
      (tester) async {
    tallViewport(tester);
    final node = _node(const HubConnection(HubConnectionState.unreachable));
    await tester.pumpWidget(MaterialApp(home: IdlePlazaHome(omniPlazaNode: node)));
    await tester.pump();
    await tester.pump();
    // Slice 1b: the map is home; the chip lives in the "All places" list.
    await tester.tap(find.text('All places'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Omni Plaza node not answering'), findsOneWidget);
    // The Plaza itself is still there, whole, with no node.
    expect(find.text('Plaza Gathering Destinations'), findsOneWidget);

    await tester.tap(find.text('Omni Plaza node not answering'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('No node answered'), findsOneWidget);
    expect(find.text('Check again'), findsOneWidget);
  });

  testWidgets('connected chip shows the version', (tester) async {
    tallViewport(tester);
    final node = _node(const HubConnection(
      HubConnectionState.connected,
      status: HubStatus(online: true, peers: 1, version: '8.28.0'),
    ));
    await tester.pumpWidget(MaterialApp(home: IdlePlazaHome(omniPlazaNode: node)));
    await tester.pump();
    await tester.pump();
    // Slice 1b: the map is home; the chip lives in the "All places" list.
    await tester.tap(find.text('All places'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Omni Plaza node connected · v8.28.0'), findsOneWidget);
  });
}
