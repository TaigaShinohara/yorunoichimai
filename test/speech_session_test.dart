import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:yorunoichimai/app_state.dart';
import 'package:yorunoichimai/core/transcript_buffer.dart';
import 'package:yorunoichimai/data/journal.dart';
import 'package:yorunoichimai/data/weather.dart';
import 'package:yorunoichimai/main.dart';
import 'package:yorunoichimai/services/on_device_ai.dart';
import 'package:yorunoichimai/services/speech_service.dart';

Future<AppState> makeState(
  WidgetTester tester, {
  required SpeechService speech,
}) async {
  final store = JournalStore.inMemory();
  return AppState(
    store: store,
    speech: speech,
    weather: WeatherService(
      client: MockClient((_) async => http.Response('error', 500)),
    ),
    clock: () => DateTime(2026, 12, 3, 22, 0),
    onDevice: OnDeviceAiBackend(
      client: FakeOnDeviceClient(status: OnDeviceStatus.unavailable),
    ),
  );
}

/// 再開チェーン（マイクロタスクの連鎖）を落ち着かせる。
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump();
  }
}

void main() {
  group('TranscriptBuffer（確定セグメントの積み上げ）', () {
    test('最終結果が積み上がり、前の文が消えない', () {
      final b = TranscriptBuffer();
      b.add('今日は買い物に行った', isFinal: false);
      expect(b.text, '今日は買い物に行った');
      b.add('今日は買い物に行った。', isFinal: true);
      expect(b.committed, '今日は買い物に行った。');
      // 次のセッション（再開後）の結果は新しい文だけが届く
      b.add('それから料理を作った。', isFinal: true);
      expect(b.text, '今日は買い物に行った。それから料理を作った。');
    });

    test('途中結果は確定済みに足して表示される', () {
      final b = TranscriptBuffer();
      b.add('一文目。', isFinal: true);
      b.add('二文目の途中', isFinal: false);
      expect(b.text, '一文目。二文目の途中');
      expect(b.committed, '一文目。');
    });

    test('同じ文の再送（最終結果の重複）は二重にならない', () {
      final b = TranscriptBuffer();
      b.add('今日は買い物に行った。', isFinal: true);
      b.add('今日は買い物に行った。', isFinal: true);
      expect(b.text, '今日は買い物に行った。');
    });

    test('累積再送（前の文を含む全文）は差分だけ積む', () {
      final b = TranscriptBuffer();
      b.add('今日は買い物に行った。', isFinal: true);
      b.add('今日は買い物に行った。それから料理を作った。', isFinal: true);
      expect(b.text, '今日は買い物に行った。それから料理を作った。');
    });

    test('空の結果で確定済みは消えない', () {
      final b = TranscriptBuffer();
      b.add('残る文。', isFinal: true);
      b.add('', isFinal: true);
      b.add('', isFinal: false);
      expect(b.text, '残る文。');
    });

    test('英数字同士の境界では空白を挟む', () {
      final b = TranscriptBuffer();
      b.add('abc', isFinal: true);
      b.add('def', isFinal: true);
      expect(b.text, 'abc def');
    });
  });

  testWidgets('複数セグメント＋自動停止→自動再開で全文が残る（v0.1.7）', (tester) async {
    final fake = FakeSpeechService(
      available: true,
      segments: ['今日は買い物に行った。', 'それから料理を作った。'],
    );
    final state = await makeState(tester, speech: fake);
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await settle(tester);
    // エンジンが2回自動停止しても、録音は終わらず続きを聞いている
    expect(find.byKey(const ValueKey('stop-button')), findsOneWidget);
    expect(fake.listenCalls, greaterThanOrEqualTo(3));
    // 画面には両セグメントが積み上がって見える
    expect(find.textContaining('今日は買い物に行った。それから料理を作った。'),
        findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('stop-button')));
    await settle(tester);
    expect(find.byKey(const ValueKey('save-button')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('save-button')));
    await settle(tester);
    expect(find.text('今日は終わり'), findsOneWidget);
    final fragment = state.store.sheets.single.fragments.single;
    expect(fragment.rawText, '今日は買い物に行った。それから料理を作った。');
  });

  testWidgets('再開しても進展がなければ上限で打ち切り、積んだ文で確認へ進む（v0.1.7）',
      (tester) async {
    final fake = FakeSpeechService(
      available: true,
      segments: ['最初の文。'],
      doneWhenExhausted: true,
    );
    final state = await makeState(tester, speech: fake);
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await settle(tester);
    // 無限ループせず、有限回の再開で止まって確認画面へ進む
    expect(fake.listenCalls, lessThanOrEqualTo(10));
    expect(find.byKey(const ValueKey('save-button')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('save-button')));
    await settle(tester);
    final fragment = state.store.sheets.single.fragments.single;
    expect(fragment.rawText, '最初の文。');
  });

  testWidgets('何も聞き取れないまま再開が続くと上限で失敗通知へ倒す（v0.1.7）',
      (tester) async {
    final fake = FakeSpeechService(
      available: true,
      segments: const [],
      doneWhenExhausted: true,
    );
    final state = await makeState(tester, speech: fake);
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await settle(tester);
    expect(fake.listenCalls, lessThanOrEqualTo(10));
    expect(find.byKey(const ValueKey('speech-notice')), findsOneWidget);
    expect(find.textContaining('聞き取れなかった'), findsOneWidget);
    // 静かモードへの導線がその場にある（最低保証）
    expect(find.byKey(const ValueKey('quiet-button')), findsOneWidget);
  });

  testWidgets('再開のたびに残り時間と pauseFor が渡される（v0.1.7）', (tester) async {
    final fake = FakeSpeechService(
      available: true,
      segments: ['一文だけ。'],
    );
    final state = await makeState(tester, speech: fake);
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await settle(tester);
    expect(fake.lastPauseFor, const Duration(seconds: 10));
    expect(fake.lastListenFor, isNotNull);
    expect(fake.lastListenFor!, lessThanOrEqualTo(const Duration(minutes: 3)));
    await tester.tap(find.byKey(const ValueKey('stop-button')));
    await settle(tester);
  });
}
