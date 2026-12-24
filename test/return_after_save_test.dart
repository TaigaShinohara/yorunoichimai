import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:yorunoichimai/app_state.dart';
import 'package:yorunoichimai/data/journal.dart';
import 'package:yorunoichimai/data/weather.dart';
import 'package:yorunoichimai/main.dart';
import 'package:yorunoichimai/services/on_device_ai.dart';
import 'package:yorunoichimai/services/speech_service.dart';

/// 夜に保存した後、また話せる画面へ戻れること。
void main() {
  late DateTime now;
  late AppState state;

  Finder key(String k) => find.byKey(ValueKey(k));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> write(WidgetTester tester, String text) async {
    await tester.tap(key('quiet-button'));
    await settle(tester);
    await tester.enterText(key('quiet-field'), text);
    await tester.pump();
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(key('quiet-save-button'));
    await settle(tester);
    expect(find.text('今日は終わり'), findsOneWidget);
    expect(key('record-button'), findsNothing);
  }

  Future<void> open(WidgetTester tester) async {
    now = DateTime(2026, 12, 3, 22);
    state = AppState(
      store: JournalStore.inMemory(),
      speech: FakeSpeechService(),
      weather: WeatherService(
        client: MockClient((_) async => http.Response('error', 500)),
      ),
      clock: () => now,
      onDevice: OnDeviceAiBackend(
        client: FakeOnDeviceClient(status: OnDeviceStatus.unavailable),
      ),
    );
    await tester.pumpWidget(YorunoApp(state: state));
    await settle(tester);
  }

  Future<void> lifecycle(
    WidgetTester tester,
    List<AppLifecycleState> states,
  ) async {
    for (final s in states) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    await settle(tester);
  }

  const reopen = [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ];

  testWidgets('夜でも「今日」を押すと話す画面へ戻り、同じ1枚に足せる', (tester) async {
    await open(tester);
    await write(tester, '歩いた。');
    await save(tester);
    await tester.tap(find.text('今日'));
    await settle(tester);
    expect(key('record-button'), findsOneWidget);
    now = now.add(const Duration(minutes: 10));
    await write(tester, '本を読んだ。');
    await save(tester);
    expect(state.store.sheets.single.fragments.length, 2);
  });

  testWidgets('翌日の夜に開き直すと、話す画面から始まる', (tester) async {
    await open(tester);
    await write(tester, '歩いた。');
    await save(tester);
    now = DateTime(2026, 12, 4, 22);
    await lifecycle(tester, reopen);
    expect(find.text('今日は終わり'), findsNothing);
    expect(key('record-button'), findsOneWidget);
  });

  testWidgets('開いたままでも、朝6時を過ぎたら戻る', (tester) async {
    await open(tester);
    await write(tester, '歩いた。');
    await save(tester);
    now = DateTime(2026, 12, 4, 5, 59);
    state.touch();
    await settle(tester);
    expect(find.text('今日は終わり'), findsOneWidget);
    now = DateTime(2026, 12, 4, 6);
    state.touch();
    await settle(tester);
    expect(key('record-button'), findsOneWidget);
  });

  testWidgets('通知を見ただけでは、保存後の画面のまま', (tester) async {
    await open(tester);
    await write(tester, '歩いた。');
    await save(tester);
    await lifecycle(tester, [
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);
    expect(find.text('今日は終わり'), findsOneWidget);
  });

  testWidgets('書きかけは、開き直しても「今日」を押しても消えない', (tester) async {
    await open(tester);
    await write(tester, '書きかけ');
    await lifecycle(tester, reopen);
    await tester.tap(find.text('今日'));
    await settle(tester);
    expect(find.text('書きかけ'), findsOneWidget);
  });
}
