import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xiaoyu/app/app.dart';
import 'package:xiaoyu/application/call_coordinator.dart';
import 'package:xiaoyu/domain/call_ports.dart';
import 'package:xiaoyu/domain/models.dart';
import 'package:xiaoyu/ui/integrations/rtc_video_surface.dart';

import '../application/call_coordinator_test.dart' as fake;
import '../support/fixture.dart';

void main() {
  Future<
    ({
      Fixture fixture,
      fake.FakeApi api,
      fake.FakeRtc rtc,
      fake.FakeSignal signal,
      CallCoordinator calls,
    })
  >
  open(WidgetTester tester, {bool creating = false}) async {
    final api = fake.FakeApi();
    if (creating) api.pending = Completer();
    final rtc = fake.FakeRtc();
    final signal = fake.FakeSignal();
    final calls = CallCoordinator(
      api: api,
      store: fake.FakeStore(),
      signalFactory: (_, _) => signal,
      rtcFactory: () => rtc,
      microphonePermission: () async => true,
      queryDelays: [],
    );
    final fixture = Fixture(callsOverride: calls);
    await fixture.open();
    addTearDown(() async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      if (api.pending != null && !api.pending!.isCompleted) {
        api.pending!.complete(fake.created);
      }
      final ending = calls.end();
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await ending;
      await tester.pumpWidget(const SizedBox());
      await fixture.close();
    });
    final starting = calls.start(
      companion,
      const Credential('offline-account', 'test-only-key'),
      'offline-profile',
    );
    if (creating) {
      unawaited(starting);
    } else {
      await starting;
      rtc.controller.add(
        const RtcUpdate(video: RemoteVideo('offline-room', 7)),
      );
    }
    await fixture.pump(tester, route: '/call');
    await tester.pumpAndSettle();
    return (fixture: fixture, api: api, rtc: rtc, signal: signal, calls: calls);
  }

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    for (final creating in [true, false]) {
      testWidgets('$platform has no minimize button while creating=$creating', (
        tester,
      ) async {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final data = await open(tester, creating: creating);
        expect(find.byKey(const Key('call-minimize')), findsNothing);
        expect(find.byKey(const Key('call-page')), findsOneWidget);
        expect(
          data.fixture.container.read(routerProvider).state.uri.path,
          '/call',
        );
        expect(
          find.byKey(const Key('call-loading')),
          creating ? findsOneWidget : findsNothing,
        );
        // Complete cancellation inside the widget-test zone, including the
        // late POST response, rather than leave it for asynchronous teardown.
        final ending = data.calls.end();
        if (creating) data.api.pending!.complete(fake.created);
        for (var i = 0; i < 8 && data.calls.snapshot.active; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
        await ending;
      });
    }
    testWidgets('$platform return, restore and hangup reuse a single live', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final data = await open(tester);
      final router = data.fixture.container.read(routerProvider);
      final id = data.calls.snapshot.callId;
      final live = data.calls.snapshot.liveId;
      expect(find.byKey(const Key('call-mini-window')), findsNothing);
      expect(find.byType(RtcVideoSurface), findsOneWidget);
      for (var i = 0; i < 4; i++) {
        if (i == 0 && platform == TargetPlatform.android) {
          await tester.binding.handlePopRoute();
        } else if (i == 0) {
          expect(
            ModalRoute.of(tester.element(find.byKey(const Key('call-page'))))!
                .popGestureEnabled,
            isTrue,
          );
          await tester.dragFrom(const Offset(1, 250), const Offset(650, 0));
        } else {
          await tester.binding.handlePopRoute();
        }
        await tester.pumpAndSettle();
        expect(router.state.uri.path, '/');
        expect(find.byKey(const Key('call-mini-window')), findsOneWidget);
        expect(find.byType(RtcVideoSurface), findsOneWidget);
        expect(data.calls.snapshot.callId, id);
        expect(data.calls.snapshot.liveId, live);
        expect(data.rtc.disposals, 0);
        expect(data.signal.sent, isNot(contains(5)));
        await tester.tap(find.byKey(const Key('call-mini-restore')));
        await tester.pumpAndSettle();
        expect(router.state.uri.path, '/call');
        expect(find.byKey(const Key('call-mini-window')), findsNothing);
        expect(find.byType(RtcVideoSurface), findsOneWidget);
      }
      expect(data.api.creates, 1);
      expect(data.rtc.joins, 1);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('call-mini-end')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('call-mini-window')), findsNothing);
      for (var i = 0; i < 8 && data.calls.snapshot.active; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(data.calls.snapshot.phase, CallPhase.ended);
      expect(data.rtc.disposals, 1);
      expect(data.signal.sent.where((type) => type == 5), hasLength(1));
    });
  }

  testWidgets('media fills the window behind the bottom call controls', (
    tester,
  ) async {
    final data = await open(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    final window = tester.getRect(find.byKey(const Key('call-mini-window')));
    final media = tester.getRect(find.byType(RtcVideoSurface));
    final footer = tester.getRect(find.byKey(const Key('call-mini-footer')));
    final end = tester.getRect(find.byKey(const Key('call-mini-end')));
    expect(media, window);
    expect(footer.bottom, window.bottom - 8);
    expect(end.bottom, window.bottom - 8);
    expect(footer.top, greaterThan(window.center.dy));
    expect(media.contains(end.center), isTrue);
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('call-mini-footer')),
        matching: find.text(companion.name),
      ),
    );
    await tester.pumpAndSettle();
    expect(data.fixture.container.read(routerProvider).state.uri.path, '/call');
    expect(data.api.creates, 1);
    expect(data.rtc.joins, 1);
  });

  testWidgets('window stays on other pages, snaps and clamps above keyboard', (
    tester,
  ) async {
    final data = await open(tester);
    final router = data.fixture.container.read(routerProvider);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    unawaited(router.push('/settings'));
    await tester.pumpAndSettle();
    final window = find.byKey(const Key('call-mini-window'));
    final media = tester.view;
    await tester.drag(window, const Offset(-900, 900));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(window).dx, 12);
    expect(
      tester.getRect(window).bottom,
      lessThanOrEqualTo(
        media.physicalSize.height / media.devicePixelRatio - 12,
      ),
    );
    final videoState = tester.state(find.byType(RtcVideoSurface));
    final counts = <String, int>{};
    final previous = debugOnRebuildDirtyWidget;
    debugOnRebuildDirtyWidget = (element, _) {
      counts.update(
        element.widget.runtimeType.toString(),
        (n) => n + 1,
        ifAbsent: () => 1,
      );
    };
    try {
      await tester.drag(window, const Offset(80, -60));
      await tester.pump();
    } finally {
      debugOnRebuildDirtyWidget = previous;
    }
    expect(counts['RtcVideoSurface'] ?? 0, 0);
    expect(counts['SettingsScreen'] ?? 0, 0);
    expect(tester.state(find.byType(RtcVideoSurface)), same(videoState));
    media.viewInsets = FakeViewPadding(bottom: 240 * media.devicePixelRatio);
    addTearDown(media.resetViewInsets);
    await tester.pumpAndSettle();
    expect(
      tester.getRect(window).bottom,
      lessThanOrEqualTo(
        media.physicalSize.height / media.devicePixelRatio - 240 - 12,
      ),
    );
    expect(tester.takeException(), isNull);
    final ending = data.calls.end();
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await ending;
    await tester.pumpAndSettle();
    expect(window, findsNothing);
  });

  testWidgets('minimized call still ends on background', (tester) async {
    final data = await open(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(data.calls.snapshot.phase, CallPhase.ending);
    // Paused applications do not render. Resume before pumping the UI.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    for (var i = 0; i < 8 && data.calls.snapshot.active; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.pumpAndSettle();
    expect(data.rtc.disposals, 1);
    expect(find.byKey(const Key('call-mini-window')), findsNothing);
  });

  testWidgets('creating window cancels once and cleans up late live response', (
    tester,
  ) async {
    final data = await open(tester, creating: true);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('call-mini-window')), findsOneWidget);
    await tester.tap(find.byKey(const Key('call-mini-end')));
    await tester.pump();
    expect(find.byKey(const Key('call-mini-window')), findsNothing);
    data.api.pending!.complete(fake.created);
    for (var i = 0; i < 8 && data.calls.snapshot.active; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    await tester.pumpAndSettle();
    expect(data.api.creates, 1);
    expect(data.rtc.joins, 0);
    expect(data.signal.sent.where((type) => type == 5), hasLength(1));
    expect(data.calls.snapshot.phase, CallPhase.ended);
  });

  testWidgets(
    'root call system back returns home and restores without duplicating routes',
    (tester) async {
      final data = await open(tester);
      final router = data.fixture.container.read(routerProvider);
      router.go('/call');
      await tester.pumpAndSettle();
      expect(router.canPop(), isFalse);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/');
      await tester.tap(find.byKey(const Key('call-mini-restore')));
      await tester.pumpAndSettle();
      router.pop();
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/');
      expect(router.canPop(), isFalse);
      expect(data.api.creates, 1);
      expect(data.rtc.joins, 1);
    },
  );

  testWidgets('input sheet does not unmount the full-screen video', (
    tester,
  ) async {
    await open(tester);
    final video = tester.state(find.byType(RtcVideoSurface));
    await tester.tap(find.byKey(const Key('open-call-composer')));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.byKey(const Key('call-mini-window')), findsNothing);
    expect(tester.state(find.byType(RtcVideoSurface)), same(video));
    await tester.tap(find.byKey(const Key('close-call-composer')));
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(RtcVideoSurface)), same(video));
  });

  testWidgets('cancelled iOS swipe keeps full screen and original video', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final data = await open(tester);
    final video = tester.state(find.byType(RtcVideoSurface));
    final gesture = await tester.startGesture(const Offset(1, 250));
    await gesture.moveBy(const Offset(90, 0));
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.moveBy(const Offset(-80, 0));
    await tester.pump(const Duration(milliseconds: 500));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(data.fixture.container.read(routerProvider).state.uri.path, '/call');
    expect(find.byKey(const Key('call-mini-window')), findsNothing);
    expect(tester.state(find.byType(RtcVideoSurface)), same(video));
    expect(data.rtc.disposals, 0);
  });

  for (final size in [const Size(320, 568), const Size(568, 320)]) {
    testWidgets('mini window fits $size with large text', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });
      await open(tester);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final end = find.byKey(const Key('call-mini-end'));
      expect(end.hitTestable(), findsOneWidget);
      expect(tester.getSize(end).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(end).height, greaterThanOrEqualTo(48));
      final rect = tester.getRect(find.byKey(const Key('call-mini-window')));
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(size.width));
      expect(rect.bottom, lessThanOrEqualTo(size.height));
    });
  }
}
