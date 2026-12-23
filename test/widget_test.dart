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
import 'package:yorunoichimai/ui/kami_to_akari.dart';
import 'package:yorunoichimai/ui/review_screen.dart';
import 'package:yorunoichimai/ui/sheet_view.dart';

WeatherService failingWeather() => WeatherService(
      client: MockClient((_) async => http.Response('error', 500)),
    );

Future<AppState> makeState(
  WidgetTester tester, {
  SpeechService? speech,
  DateTime? fixedNow,
  WeatherService? weather,
}) async {
  final store = JournalStore.inMemory();
  return AppState(
    store: store,
    speech: speech ?? FakeSpeechService(available: false),
    weather: weather ?? failingWeather(),
    clock: () => fixedNow ?? DateTime(2026, 12, 3, 22, 0),
    // 画面テストでは端末AIを使えない状態にし、即ルール整形へ倒す
    // （実プラグインを呼ぶと fake async で整形フェーズが終わらないため）。
    onDevice: OnDeviceAiBackend(
      client: FakeOnDeviceClient(status: OnDeviceStatus.unavailable),
    ),
  );
}

WeatherService okWeather() => WeatherService(
      client: MockClient((_) async => http.Response(
          '{"current":{"weather_code":61,"surface_pressure":1013}}', 200)),
    );

void main() {
  testWidgets('今日画面：大きな録音ボタンと静かモードの入口がある', (tester) async {
    final state = await makeState(tester);
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    expect(find.byKey(const ValueKey('record-button')), findsOneWidget);
    expect(find.byKey(const ValueKey('quiet-button')), findsOneWidget);
    expect(find.text('話す'), findsOneWidget);
  });

  testWidgets('録音ボタンにボタンセマンティクスがある（M-01）', (tester) async {
    final state = await makeState(tester);
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    final semantics = find.byWidgetPredicate((w) =>
        w is Semantics &&
        w.properties.button == true &&
        w.properties.label == '話す' &&
        w.properties.onTap != null);
    expect(semantics, findsOneWidget);
  });

  testWidgets('録音中のキャンセル文言は「やめる」だけ（M-11）', (tester) async {
    final state = await makeState(
      tester,
      speech: FakeSpeechService(available: true, scriptedText: '今日の話。'),
    );
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await tester.pump();
    expect(find.text('やめる'), findsOneWidget);
    expect(find.textContaining('大きなボタン'), findsNothing);
  });

  testWidgets('出典はチップでなく小さな注記で出る（M-04）', (tester) async {
    final state = await makeState(
      tester,
      fixedNow: DateTime(2026, 12, 3, 14, 0),
      weather: okWeather(),
    );
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.widgetWithText(Chip, '雨'), findsOneWidget);
    expect(find.widgetWithText(Chip, '出典：Open-Meteo'), findsNothing);
    expect(find.text('出典：Open-Meteo'), findsOneWidget);
  });

  testWidgets('1枚の要約・本文の行は48dp以上のタップ領域がある（M-05）', (tester) async {
    final state = await makeState(tester);
    await state.store.addFragment(Fragment(
      id: 'a',
      createdAt: DateTime(2026, 12, 3, 21, 30),
      source: FragmentSource.voice,
      // 要約は3文まで。それより多い文が「出来事」欄に出る。
      rawText: '買い物に行った。料理を作った。洗濯をした。掃除。',
    ));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: SheetView(sheet: state.store.sheets.single))));
    await tester.pump();
    expect(
        tester.getSize(find.byKey(const ValueKey('summary-a-0'))).height,
        greaterThanOrEqualTo(48));
    expect(
        tester.getSize(find.byKey(const ValueKey('section-出来事-a-3'))).height,
        greaterThanOrEqualTo(48));
  });

  testWidgets('reduce motion では灯りの明滅が止まる（M-07）', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: Scaffold(
          body: Center(
            child: LanternRecordButton(
              onTap: null,
              recording: true,
              size: 128,
              label: null,
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final transform = tester.widget<Transform>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('lantern-button-face')),
            matching: find.byType(Transform),
          )
          .first,
    );
    expect(transform.transform.getMaxScaleOnAxis(), 1.0);
  });

  testWidgets('振り返りから開く1枚のタイトルは日付表記に統一（M-12）', (tester) async {
    final state = await makeState(tester);
    await state.store.addFragment(Fragment(
      id: 'a',
      createdAt: DateTime(2026, 12, 3, 21, 30),
      source: FragmentSource.voice,
      rawText: '昨日の話をした。',
    ));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ReviewScreen(sheets: state.store.sheets, now: DateTime(2026, 12, 3, 22, 0)),
      ),
    ));
    await tester.pump();
    await tester.scrollUntilVisible(
        find.byKey(const ValueKey('review-2026-12-03')), 120,
        scrollable: find.byType(Scrollable).first);
    // カレンダーに月移動の段が増えてレイアウトが落ち着くまで1フレーム待つ
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('review-2026-12-03')));
    await tester.pumpAndSettle();
    // AppBar は年だけ、月日は紙の頭に出る（生の日付文字列でない・同じ日付を2度出さない）
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.text('2026年'),
      ),
      findsOneWidget,
    );
    expect(find.text('2026-12-03'), findsNothing);
  });

  testWidgets('音声が使えない環境では静かモードへ案内する', (tester) async {
    final state = await makeState(tester, speech: FakeSpeechService(available: false));
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await tester.pump();
    expect(find.textContaining('聞き取りが使えなかった'), findsOneWidget);
  });

  testWidgets('静かモード：書いて保存すると1枚ができる', (tester) async {
    final state = await makeState(tester);
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('quiet-button')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('quiet-field')),
      '静かモードで書いた今日のこと。',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('quiet-save-button')));
    await tester.pump();
    expect(find.text('今日は終わり'), findsOneWidget);
    expect(state.store.sheets.length, 1);
    expect(state.store.sheets.single.fragments.single.source, FragmentSource.quiet);
  });

  testWidgets('音声フロー：録音→確認→保存で完走率が付く／原文はそのまま残る（I-01）', (tester) async {
    const scripted = 'えーと、今日は買い物に行った。楽しかった。';
    final state = await makeState(
      tester,
      speech: FakeSpeechService(available: true, scriptedText: scripted),
    );
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await tester.pump();
    expect(find.byKey(const ValueKey('stop-button')), findsOneWidget);
    // 開始直後は大きなキャンセルボタンが出る
    expect(find.byKey(const ValueKey('cancel-button')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('stop-button')));
    await tester.pump();
    // 確認画面の主役は保存ボタン。編集欄は折りたたみの中（I-05）
    expect(find.byKey(const ValueKey('save-button')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edit-toggle')));
    await tester.pump(const Duration(milliseconds: 300));
    final field = tester.widget<TextField>(find.byKey(const ValueKey('review-field')));
    // 編集欄の初期値は整えた文（原文ではない）
    expect(field.controller?.text, '今日は買い物に行った。楽しかった。');
    await tester.tap(find.byKey(const ValueKey('save-button')));
    await tester.pump();
    expect(find.text('今日は終わり'), findsOneWidget);
    expect(state.store.metrics.mainStarts, 1);
    expect(state.store.metrics.mainSaved, 1);
    final fragment = state.store.sheets.single.fragments.single;
    // 認識した原文が一字も変わらず保存されている（I-01 回帰）
    expect(fragment.rawText, scripted);
    expect(fragment.correctedText, '今日は買い物に行った。楽しかった。');
    expect(fragment.editedText, isNull);
  });

  testWidgets('確認画面で編集しても原文は上書きされない（I-01）', (tester) async {
    const scripted = '今日は買い物に行った。';
    final state = await makeState(
      tester,
      speech: FakeSpeechService(available: true, scriptedText: scripted),
    );
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('stop-button')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('edit-toggle')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(
      find.byKey(const ValueKey('review-field')),
      '今日は買い物に行った。すごく楽しかった。',
    );
    await tester.tap(find.byKey(const ValueKey('save-button')));
    await tester.pump();
    final fragment = state.store.sheets.single.fragments.single;
    expect(fragment.rawText, scripted);
    expect(fragment.editedText, '今日は買い物に行った。すごく楽しかった。');
    expect(fragment.bodyText, '今日は買い物に行った。すごく楽しかった。');
  });

  testWidgets('認識結果が空なら、無言で戻らず失敗を伝えて静かモードへ誘導する（I-02）', (tester) async {
    final state = await makeState(
      tester,
      speech: FakeSpeechService(available: true, scriptedText: ''),
    );
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('stop-button')));
    await tester.pump();
    expect(find.byKey(const ValueKey('speech-notice')), findsOneWidget);
    expect(find.textContaining('聞き取れなかった'), findsOneWidget);
    // 静かモードへの導線がその場にある
    expect(find.byKey(const ValueKey('quiet-button')), findsOneWidget);
  });

  testWidgets('認識エラーでも、無言で戻らず失敗を伝える（I-02）', (tester) async {
    final state = await makeState(
      tester,
      speech: FakeSpeechService(available: true, failWithError: 'error_no_match'),
    );
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await tester.pump();
    expect(find.byKey(const ValueKey('speech-notice')), findsOneWidget);
    expect(find.textContaining('聞き取れなかった'), findsOneWidget);
  });

  testWidgets('認識エラー時は認識エンジンを明示的に止める（N-03）', (tester) async {
    final fake = FakeSpeechService(available: true, failWithError: 'error_no_match');
    final state = await makeState(tester, speech: fake);
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await tester.pump();
    // エラー処理で cancel() が呼ばれ、エンジンが止められている
    expect(fake.cancelCalls, greaterThanOrEqualTo(1));
    expect(fake.isListening, isFalse);
    expect(find.byKey(const ValueKey('speech-notice')), findsOneWidget);
  });

  testWidgets('初期化失敗時も同じ失敗通知文が出る（N-03）', (tester) async {
    final state = await makeState(tester, speech: FakeSpeechService(available: false));
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await tester.pump();
    // 静かモードへの案内に加えて、録音中エラーと同じ失敗通知文が出る
    expect(find.textContaining('聞き取りが使えなかった'), findsOneWidget);
    expect(find.byKey(const ValueKey('speech-notice')), findsOneWidget);
    expect(find.textContaining('聞き取れなかった'), findsOneWidget);
  });

  testWidgets('夜仕様では下部ナビから振り返りが消え、今日の1枚への入口も出ない（I-03）', (tester) async {
    final state = await makeState(tester, fixedNow: DateTime(2026, 12, 3, 23, 0));
    await state.store.addFragment(Fragment(
      id: 'n',
      createdAt: DateTime(2026, 12, 3, 22, 30),
      source: FragmentSource.voice,
      rawText: '夜の話。',
    ));
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    expect(state.isNight(), isTrue);
    expect(find.text('振り返り'), findsNothing);
    expect(find.text('今日の1枚を見る'), findsNothing);
  });

  testWidgets('今日の1枚：表は要約層、めくると原文層（デザインB）', (tester) async {
    final state = await makeState(tester);
    await state.store.addFragment(Fragment(
      id: 'a',
      createdAt: DateTime(2026, 12, 3, 21, 30),
      source: FragmentSource.voice,
      rawText: '買い物に行った。料理を作った。映画を見た。早めに寝る。',
    ));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SheetView(sheet: state.store.sheets.single))));
    await tester.pump();
    // 表は要約層。「原文」はまだ見えない。
    expect(find.byKey(const ValueKey('flip-to-original')), findsOneWidget);
    expect(find.text('話したまま'), findsNothing);
    expect(find.textContaining('買い物に行った'), findsWidgets);
    // めくると原文層になる。
    await tester.tap(find.byKey(const ValueKey('flip-to-original')));
    await tester.pumpAndSettle();
    expect(find.text('話したまま'), findsOneWidget);
    expect(find.textContaining('買い物に行った'), findsWidgets);
    // 戻ると表に戻る。
    await tester.tap(find.byKey(const ValueKey('flip-to-summary')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('flip-to-original')), findsOneWidget);
    expect(find.text('話したまま'), findsNothing);
  });

  testWidgets('今日の1枚：原文層には整形前の原文そのままが出る／出来事欄がある（I-01/I-06）', (tester) async {
    final state = await makeState(tester);
    await state.store.addFragment(Fragment(
      id: 'a',
      createdAt: DateTime(2026, 12, 3, 21, 30),
      source: FragmentSource.voice,
      rawText: 'えーと、買い物に行った。料理を作った。洗濯をした。掃除。',
    ));
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SheetView(sheet: state.store.sheets.single))));
    await tester.pump();
    // 表に「出来事」欄がある
    expect(find.text('出来事'), findsOneWidget);
    // 本文の行もタップできる（I-07）。タップで裏へめくって原文へ飛ぶ
    expect(find.byKey(const ValueKey('section-出来事-a-3')), findsOneWidget);
    // 題と要約に出ている文は、欄で繰り返さない
    expect(find.byKey(const ValueKey('section-出来事-a-0')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('section-出来事-a-3')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('話したまま'), findsOneWidget);
    // 原文層は言い淀みを含んだ原文そのまま（整形文ではない）
    expect(find.textContaining('えーと、買い物に行った。'), findsOneWidget);
  });

  testWidgets('振り返り：記録のある日だけ並び、週要約は開くまで出ない', (tester) async {
    final state = await makeState(tester);
    await state.store.addFragment(Fragment(
      id: 'a',
      createdAt: DateTime(2026, 12, 3, 21, 30),
      source: FragmentSource.voice,
      rawText: '昨日の話をした。',
    ));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ReviewScreen(sheets: state.store.sheets, now: DateTime(2026, 12, 3, 22, 0)),
      ),
    ));
    await tester.pump();
    // カレンダーにも記録のある日だけ印が付く（I-10）
    expect(find.byKey(const ValueKey('calendar-2026-12-03')), findsOneWidget);
    expect(find.byKey(const ValueKey('calendar-2026-12-04')), findsNothing);
    // 一覧はカレンダーの下にあるのでスクロールして出す
    await tester.scrollUntilVisible(find.byKey(const ValueKey('review-2026-12-03')), 120, scrollable: find.byType(Scrollable).first);
    await tester.pump();
    expect(find.byKey(const ValueKey('review-2026-12-03')), findsOneWidget);
    expect(find.byKey(const ValueKey('week-summary')), findsNothing);
    await tester.scrollUntilVisible(find.byKey(const ValueKey('week-summary-button')), 120, scrollable: find.byType(Scrollable).first);
    await tester.tap(find.byKey(const ValueKey('week-summary-button')));
    await tester.pump();
    expect(find.byKey(const ValueKey('week-summary')), findsOneWidget);
  });
}
