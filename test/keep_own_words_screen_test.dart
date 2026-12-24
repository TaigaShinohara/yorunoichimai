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

/// 句読点の無い言葉を残すと、1枚に分かれて並び、元の言葉へ戻れること。
void main() {
  const raw = 'えーと今日は朝から雨が降っていて会社に行くのが大変だった'
      'それから午後は会議が三つもあって疲れたでも夜ごはんのカレーがおいしかった';

  Future<void> run(WidgetTester tester, FakeOnDeviceClient client) async {
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    final state = AppState(
      store: JournalStore.inMemory(),
      speech: FakeSpeechService(),
      weather: WeatherService(
        client: MockClient((_) async => http.Response('error', 500)),
      ),
      clock: () => DateTime(2026, 12, 3, 22),
      onDevice: OnDeviceAiBackend(client: client),
    );
    await tester.pumpWidget(YorunoApp(state: state));
    await settle();
    await tester.tap(find.byKey(const ValueKey('quiet-button')));
    await settle();
    await tester.enterText(find.byKey(const ValueKey('quiet-field')), raw);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('quiet-save-button')));
    await settle();
    final fragment = state.store.sheets.single.fragments.single;
    expect(fragment.rawText, raw);
    expect(
      fragment.bodyText,
      '今日は朝から雨が降っていて会社に行くのが大変だった。'
      'それから午後は会議が三つもあって疲れた。でも夜ごはんのカレーがおいしかった。',
    );

    await tester.tap(find.text('今日の1枚'));
    await settle();
    final second = find.byKey(ValueKey('summary-${fragment.id}-1'));
    await tester.ensureVisible(second);
    await tester.tap(second);
    await settle();
    final lit = <String>[];
    for (final e in find.byType(RichText).evaluate()) {
      (e.widget as RichText).text.visitChildren((span) {
        if (span is TextSpan &&
            span.style?.backgroundColor != null &&
            span.text != null) {
          lit.add(span.text!);
        }
        return true;
      });
    }
    expect(lit, ['それから午後は会議が三つもあって疲れた']);
  }

  testWidgets('端末AIが使えないとき', (tester) =>
      run(tester, FakeOnDeviceClient(status: OnDeviceStatus.unavailable)));

  testWidgets('端末AIが言葉を足したら、その文は使わない', (tester) => run(
        tester,
        FakeOnDeviceClient(responses: [
          '{"text": "今日は朝から雨が降っていて、会社に行くのがとても大変だった。'
              'それから午後は会議が三つもあって疲れた。'
              'でも夜ごはんのカレーがおいしかった。よい一日だった。", "sentences": [0, 3]}',
        ]),
      ));
}
