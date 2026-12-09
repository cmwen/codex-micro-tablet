import 'package:codex_micro_tablet/bridge_client.dart';
import 'package:codex_micro_tablet/hid_service.dart';
import 'package:codex_micro_tablet/main.dart';
import 'package:codex_micro_tablet/openrouter_credits.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class MonitorHid extends HidService {
  int initialized = 0;
  int stopped = 0;
  @override
  Future<bool> stop() async {
    stopped++;
    return true;
  }

  @override
  Future<void> initialize() async => initialized++;
  @override
  Future<void> releaseAll() async {}
  @override
  Future<void> refresh() async {}
}

class MonitorBridge extends BridgeClient {
  @override
  OpenRouterCredits? credits;

  @override
  Future<void> load() async {}
  @override
  Future<void> refresh() async {}
  @override
  Future<void> refreshCredits() async {}

  void publish() => notifyListeners();
}

void main() {
  testWidgets('standalone usage distinguishes unavailable from zero', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'standalone_display': true});
    final hid = MonitorHid();
    final bridge = MonitorBridge()
      ..snapshot = {
        'codex': {
          'usage': {
            'five_hour': {'used_percent': 0},
            'weekly': {'used_percent': null},
          },
        },
        'agents': [],
      };
    await tester.pumpWidget(MicroTabletApp(hid: hid, bridge: bridge));
    await tester.pumpAndSettle();
    expect(find.text('0% used'), findsOneWidget);
    expect(find.text('100% remaining'), findsOneWidget);
    expect(find.text('Usage unavailable'), findsOneWidget);
    expect(find.text('Activity stale or unavailable'), findsOneWidget);
    expect(find.text('All agents idle'), findsNothing);
    expect(
      tester
          .widgetList<LinearProgressIndicator>(
            find.byType(LinearProgressIndicator),
          )
          .map((bar) => bar.semanticsLabel),
      [
        '5-hour usage: progress toward reset',
        'Weekly usage: progress toward reset',
      ],
    );
    await tester.pumpWidget(const SizedBox());
    hid.dispose();
    bridge.dispose();
  });

  for (final size in [const Size(853, 533), const Size(320, 640)]) {
    testWidgets('Standalone monitor fits $size and shifts', (tester) async {
      SharedPreferences.setMockInitialValues({'standalone_display': true});
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final hid = MonitorHid();
      final bridge = MonitorBridge()
        ..baseUrl = 'http://localhost:1234'
        ..status = 'Connected'
        ..connected = true
        ..lastUpdated = DateTime.now()
        ..snapshot = {
          'codex': {
            'usage': {
              'five_hour': {'used_percent': 25},
              'weekly': {'used_percent': 50},
            },
          },
          'agents': [
            {'id': '1', 'name': 'Build app', 'status': 'running'},
          ],
        };
      await tester.pumpWidget(MicroTabletApp(hid: hid, bridge: bridge));
      await tester.pumpAndSettle();
      expect(hid.initialized, 0);
      expect(find.text('25% used'), findsOneWidget);
      expect(find.text('75% remaining'), findsOneWidget);
      expect(find.text('50% remaining'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNWidgets(2));
      final bars = tester
          .widgetList<LinearProgressIndicator>(
            find.byType(LinearProgressIndicator),
          )
          .toList();
      expect(bars.map((bar) => bar.value), [0, 0]);
      expect(bars.map((bar) => bar.semanticsValue), [
        'Reset time unavailable',
        'Reset time unavailable',
      ]);
      expect(find.text('Reset time unavailable'), findsNWidgets(2));
      expect(find.byTooltip('Refresh usage'), findsNothing);
      expect(find.byTooltip('Usage bridge settings'), findsNothing);
      expect(find.text('Build app'), findsOneWidget);
      expect(find.text('1 running · visible chats'), findsWidgets);
      expect(find.byTooltip('Connection settings'), findsNothing);
      expect(
        tester
            .widget<Align>(find.byKey(const ValueKey('display-shift')))
            .alignment,
        const Alignment(-1, -1),
      );
      await tester.pump(const Duration(minutes: 1));
      expect(
        tester
            .widget<Align>(find.byKey(const ValueKey('display-shift')))
            .alignment,
        const Alignment(1, -1),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(minutes: 1));
      expect(
        tester
            .widget<Align>(find.byKey(const ValueKey('display-shift')))
            .alignment,
        const Alignment(1, -1),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(minutes: 1));
      expect(
        tester
            .widget<Align>(find.byKey(const ValueKey('display-shift')))
            .alignment,
        const Alignment(1, 1),
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('Exit standalone display'));
      await tester.pumpAndSettle();
      expect(hid.initialized, 1);
      await tester.tap(find.byTooltip('Standalone display'));
      await tester.pumpAndSettle();
      expect(hid.stopped, 1);
      expect(find.text('Agent Control'), findsNothing);
      await tester.tap(find.byTooltip('Exit standalone display'));
      await tester.pumpAndSettle();
      expect(hid.initialized, 1);
      expect(
        (await SharedPreferences.getInstance()).getBool('standalone_display'),
        false,
      );
      await tester.pumpWidget(const SizedBox());
      hid.dispose();
      bridge.dispose();
    });
  }

  for (final size in [const Size(800, 480), const Size(600, 1024)]) {
    testWidgets('ambient date fits in the header at $size', (tester) async {
      SharedPreferences.setMockInitialValues({'standalone_display': true});
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final hid = MonitorHid();
      final bridge = MonitorBridge()
        ..baseUrl = 'http://192.168.1.17:8765'
        ..status = 'Connected'
        ..connected = true
        ..lastUpdated = DateTime.now()
        ..snapshot = {
          'codex': {
            'usage': {
              'five_hour': {'used_percent': 20},
              'weekly': {'used_percent': 40},
            },
          },
          'agents': <dynamic>[],
        };
      await tester.pumpWidget(MicroTabletApp(hid: hid, bridge: bridge));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Show ambient display'));
      await tester.pumpAndSettle();
      expect(find.text('1 / 2'), findsOneWidget);
      final settings = find.byTooltip('Monitor source');
      final localizations = MaterialLocalizations.of(tester.element(settings));
      final date = localizations.formatMediumDate(DateTime.now().toLocal());
      final header = find
          .ancestor(of: settings, matching: find.byType(Row))
          .first;
      final clockAndDate = find.descendant(
        of: header,
        matching: find.textContaining(date),
      );
      expect(clockAndDate, findsOneWidget);
      expect(find.text('Agent Control'), findsNothing);
      expect(find.text('OpenRouter'), findsNothing);
      expect(
        tester.widget<Text>(clockAndDate).data,
        matches(RegExp(r'^\d{2}:\d{2} · ')),
      );
      expect(
        tester.widget<Text>(clockAndDate).style?.fontSize,
        lessThanOrEqualTo(14),
      );
      await tester.tap(find.byTooltip('Next ambient page'));
      await tester.pumpAndSettle();
      expect(find.text('80% remaining').hitTestable(), findsOneWidget);
      expect(find.text('60% remaining').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      hid.dispose();
      bridge.dispose();
    });
  }

  testWidgets('idle pages rotate, can pause, and yield to live activity', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'standalone_display': true});
    tester.view.physicalSize = const Size(800, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final now = DateTime.now();
    final observedAt = now.millisecondsSinceEpoch / 1000;
    final hid = MonitorHid();
    final bridge = MonitorBridge()
      ..kind = MonitorSourceKind.agentDeck
      ..baseUrl = 'https://agent-deck.lan'
      ..status = 'Connected'
      ..connected = true
      ..lastUpdated = now
      ..credits = OpenRouterCredits(
        remaining: -2.5,
        updatedAt: now,
        status: 'connected',
      )
      ..snapshot = {
        'activity_observations': {'codex': observedAt, 't3code': observedAt},
        'agents': <dynamic>[],
        'codex': {
          'usage': {
            'five_hour': {'used_percent': 20},
            'weekly': {'used_percent': 40},
          },
        },
      };
    await tester.pumpWidget(MicroTabletApp(hid: hid, bridge: bridge));
    await tester.pumpAndSettle();
    expect(find.text('1 / 3'), findsOneWidget);
    expect(find.text('Remaining credits · USD'), findsNothing);
    await tester.pump(const Duration(seconds: 15));
    expect(find.text('2 / 3'), findsOneWidget);
    expect(find.text('80% remaining').hitTestable(), findsOneWidget);
    expect(find.text('60% remaining').hitTestable(), findsOneWidget);
    await tester.pump(const Duration(seconds: 15));
    expect(find.text('Remaining credits · USD').hitTestable(), findsOneWidget);
    expect(find.text(r'-$2.50'), findsOneWidget);
    await tester.tap(find.byTooltip('Pause ambient rotation'));
    await tester.pump(const Duration(seconds: 30));
    expect(find.text(r'-$2.50'), findsOneWidget);
    await tester.tap(find.byTooltip('Next ambient page'));
    await tester.pumpAndSettle();
    expect(find.text('1 / 3'), findsOneWidget);
    await tester.tap(find.byTooltip('Next ambient page'));
    await tester.pumpAndSettle();
    expect(find.text('80% remaining'), findsOneWidget);
    await tester.tap(find.byTooltip('Resume ambient rotation'));
    await tester.pump(const Duration(seconds: 15));
    expect(find.text(r'-$2.50'), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 30));
    expect(find.text(r'-$2.50'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    bridge.credits = OpenRouterCredits(
      remaining: 0,
      updatedAt: now.subtract(const Duration(minutes: 3)),
      status: 'connected',
    );
    bridge.publish();
    await tester.pump();
    expect(find.text('1 / 3'), findsOneWidget);
    await tester.tap(find.byTooltip('Next ambient page'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Next ambient page'));
    await tester.pumpAndSettle();
    expect(find.text(r'$0.00'), findsOneWidget);
    expect(find.text('Last known balance · updates delayed'), findsOneWidget);

    bridge.snapshot!['agents'] = [
      {'id': 'codex:1', 'name': 'Review changes', 'status': 'needs_attention'},
    ];
    bridge.publish();
    await tester.pump();
    expect(find.text('Needs attention'), findsOneWidget);
    expect(find.text('Review changes'), findsOneWidget);
    expect(find.text('OpenRouter'), findsNothing);
    bridge.snapshot!['agents'] = <dynamic>[];
    bridge.snapshot!['activity_observations'] = {
      'codex': observedAt - 400,
      't3code': observedAt,
    };
    bridge.publish();
    await tester.pump(const Duration(seconds: 15));
    expect(find.text('Some activity unknown'), findsOneWidget);
    expect(find.text('Agent activity'), findsOneWidget);
    bridge.snapshot!['activity_observations'] = {
      'codex': observedAt,
      't3code': observedAt,
    };
    bridge.publish();
    await tester.pump();
    expect(find.text('1 / 3'), findsOneWidget);
    expect(find.text('80% remaining'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    hid.dispose();
    bridge.dispose();
  });

  testWidgets('front camera opt-in drives the foreground display only', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'standalone_display': true});
    final hid = MonitorHid();
    final bridge = MonitorBridge()
      ..baseUrl = 'http://localhost:1234'
      ..status = 'Connected'
      ..connected = true
      ..lastUpdated = DateTime.now()
      ..snapshot = {
        'agents': [
          {'name': 'Build app', 'status': 'running'},
          {'name': 'Review changes', 'status': 'needs_attention'},
        ],
      };
    const channel = MethodChannel('codex_micro/presence');
    const codec = StandardMethodCodec();
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <String>[];
    var generation = 0;
    String? permissionError = 'Camera permission was declined';
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'requestPermission') return permissionError;
      if (call.method == 'start') {
        generation = call.arguments['generation'] as int;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    Future<void> sample(bool present, {int? fromGeneration}) async {
      await messenger.handlePlatformMessage(
        channel.name,
        codec.encodeMethodCall(
          MethodCall('sample', {
            'generation': fromGeneration ?? generation,
            'present': present,
          }),
        ),
        (_) {},
      );
      await tester.pump();
    }

    Future<void> enable() async {
      await tester.tap(find.byTooltip('Camera switching'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enable camera switching'));
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(MicroTabletApp(hid: hid, bridge: bridge));
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    await enable();
    expect(calls, ['requestPermission']);
    expect(find.text('Camera permission was declined'), findsOneWidget);

    permissionError = null;
    await enable();
    expect(calls, ['requestPermission', 'requestPermission', 'start']);
    expect(find.text('Agent activity'), findsOneWidget);
    final initialGeneration = generation;
    await sample(false);
    expect(find.text('1 / 2'), findsOneWidget);
    expect(find.text('Review changes'), findsNothing);
    expect(find.textContaining('1 need attention'), findsOneWidget);
    await tester.tap(find.byTooltip('Next ambient page'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
    await tester.tap(find.byTooltip('Show dashboard'));
    await tester.pumpAndSettle();
    expect(find.text('Agent activity'), findsOneWidget);
    await tester.tap(find.byTooltip('Show ambient display'));
    await tester.pumpAndSettle();
    expect(find.text('1 / 2'), findsOneWidget);

    await sample(true);
    await tester.pump(const Duration(milliseconds: 500));
    await sample(false);
    await tester.pump(const Duration(milliseconds: 600));
    await sample(false);
    expect(find.text('Agent activity'), findsNothing);
    await sample(true);
    await tester.pump(const Duration(seconds: 1));
    await sample(true);
    expect(find.text('Agent activity'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Review changes')).dy,
      lessThan(tester.getTopLeft(find.text('Build app')).dy),
    );

    await sample(false);
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(seconds: 2));
      await sample(false);
    }
    expect(find.text('Agent activity'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await sample(false);
    expect(find.text('1 / 2'), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(calls.last, 'stop');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(calls.last, 'start');
    expect(generation, isNot(initialGeneration));
    await sample(false, fromGeneration: initialGeneration);
    expect(find.text('Agent activity'), findsOneWidget);
    await sample(false);
    expect(find.text('1 / 2'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    expect(calls.last, 'stop');
    expect(find.text('Agent activity'), findsOneWidget);

    expect(
      (await SharedPreferences.getInstance()).getBool(
        'standalone_camera_presence',
      ),
      true,
    );
    await tester.tap(find.byTooltip('Camera switching'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Front camera stopped responding'),
      findsOneWidget,
    );
    await tester.tap(find.text('Turn off'));
    await tester.pumpAndSettle();
    expect(
      (await SharedPreferences.getInstance()).getBool(
        'standalone_camera_presence',
      ),
      false,
    );
    await tester.pumpWidget(const SizedBox());
    hid.dispose();
    bridge.dispose();
  });

  testWidgets('a read-only source labels its own contract', (tester) async {
    SharedPreferences.setMockInitialValues({'standalone_display': true});
    final hid = MonitorHid();
    const detail =
        'The review is checking the integration tests. '
        'The agent will report findings after inspecting the results. '
        'The last test run finished successfully.';
    final bridge = MonitorBridge()
      ..kind = MonitorSourceKind.agentDeck
      ..baseUrl = 'https://agent-deck-lan.home.cmwen.dev:8444'
      ..status = 'Connected'
      ..connected = true
      ..lastUpdated = DateTime.now()
      ..snapshot = {
        'integration': 'connected',
        'agents': [
          {
            'id': 't3code:a',
            'name': 'Review PR',
            'status': 'running',
            'source': 't3code',
            'detail': detail,
          },
        ],
        'codex': {'usage': null},
      };
    await tester.pumpWidget(MicroTabletApp(hid: hid, bridge: bridge));
    await tester.pumpAndSettle();
    expect(find.text('Agent Deck · 1 visible chats'), findsOneWidget);
    await tester.tap(find.text('Review PR'));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    expect(dialog, findsOneWidget);
    expect(
      find.descendant(of: dialog, matching: find.text('Review PR')),
      findsOneWidget,
    );
    expect(find.text('T3 Code · Running'), findsOneWidget);
    final reportedDetail = find.descendant(
      of: dialog,
      matching: find.text(detail),
    );
    expect(tester.widget<Text>(reportedDetail).maxLines, isNull);
    await tester.tap(find.widgetWithText(TextButton, 'Close'));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(find.text('Review PR'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    hid.dispose();
    bridge.dispose();
  });
}
