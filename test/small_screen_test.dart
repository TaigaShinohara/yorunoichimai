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

/// 小さな画面・大きな文字でも、紙からはみ出さず最後まで進めること。
/// はみ出しは描画時の例外になり、そのままテストの失敗になる。
void main() {
  for (final scale in [1.0, 1.6]) {
    testWidgets('320×568・文字$scale倍で、話す→直す→保存→1枚→設定まで崩れない',
        (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final state = AppState(
        store: JournalStore.inMemory(),
        speech: FakeSpeechService(
          available: true,
          scriptedText: '今日は朝からずっと雨だった。${'駅前でカレーを食べて帰りに母へ電話した。' * 8}',
        ),
        weather: WeatherService(
          client: MockClient((_) async => http.Response('e', 500)),
        ),
        clock: () => DateTime(2026, 12, 3, 14, 0),
        onDevice: OnDeviceAiBackend(
          client: FakeOnDeviceClient(status: OnDeviceStatus.unavailable),
        ),
      );
      Future<void> tap(String key) async {
        final target = find.byKey(ValueKey(key));
        await tester.ensureVisible(target);
        await tester.pump();
        await tester.tap(target);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      await tester.pumpWidget(YorunoApp(state: state));
      await tester.pump();
      await tap('record-button');
      await tap('stop-button');
      await tap('edit-toggle');
      expect(find.byKey(const ValueKey('review-field')), findsOneWidget);
      await tap('edit-toggle');
      await tap('save-button');
      expect(find.text('今日は終わり'), findsOneWidget);
      await tester.tap(find.text('今日の1枚'));
      await tester.pump(const Duration(milliseconds: 500));
      await tap('flip-to-original');
      await tap('flip-to-summary');
      await tester.tap(find.text('振り返り'));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('open-settings')),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tap('open-settings');
      await tester.pump(const Duration(milliseconds: 500));
      await tap('setting-formatting');
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('この端末では使えません'), findsOneWidget);
    });
  }
}
