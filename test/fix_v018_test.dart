import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:yorunoichimai/app_state.dart';
import 'package:yorunoichimai/data/journal.dart';
import 'package:yorunoichimai/data/weather.dart';
import 'package:yorunoichimai/main.dart';
import 'package:yorunoichimai/services/audio_service.dart';
import 'package:yorunoichimai/services/on_device_ai.dart';
import 'package:yorunoichimai/services/speech_service.dart';
import 'package:yorunoichimai/ui/review_screen.dart';
import 'package:yorunoichimai/ui/sheet_view.dart';

WeatherService failingWeather() => WeatherService(
      client: MockClient((_) async => http.Response('error', 500)),
    );

Future<AppState> makeState({
  SpeechService? speech,
  OnDeviceAiBackend? onDevice,
  AudioService? audio,
  String? audioDirectoryPath,
  DateTime Function()? clock,
  JournalStore? store,
}) async {
  return AppState(
    store: store ?? JournalStore.inMemory(),
    speech: speech ?? FakeSpeechService(available: false),
    weather: failingWeather(),
    clock: clock ?? () => DateTime(2026, 12, 3, 22, 0),
    onDevice: onDevice ??
        OnDeviceAiBackend(
          client: FakeOnDeviceClient(status: OnDeviceStatus.unavailable),
        ),
    audio: audio ?? FakeAudioService(),
    audioDirectoryPath: audioDirectoryPath,
  );
}

Future<void> settle(WidgetTester tester, [int times = 6]) async {
  for (var i = 0; i < times; i++) {
    await tester.pump();
  }
}

/// 実機に近い縦長にして、今日画面の導線が画面内に収まるようにする。
void usePortrait(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() => tester.view.reset());
}

void main() {
  testWidgets('U3-01：確認画面の要約と保存される1枚の要約が一致する（AI選択時）',
      (tester) async {
    const raw =
        '短い一文目。短い二文目。今日は駅前のパン屋で季節限定のパンを買って、帰りに図書館にも寄った。四文目は短い。';
    final backend = OnDeviceAiBackend(
      client: FakeOnDeviceClient(
        status: OnDeviceStatus.available,
        responses: ['{"text": "$raw", "sentences": [3]}'],
      ),
    );
    final state = await makeState(
      speech: FakeSpeechService(available: true, scriptedText: raw),
      onDevice: backend,
    );
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('stop-button')));
    await settle(tester);
    // 確認画面の要約はAIが選んだ文（保存後の1枚と同一経路）だけになる
    expect(find.byKey(const ValueKey('save-button')), findsOneWidget);
    expect(find.text('・四文目は短い。'), findsOneWidget);
    expect(find.text('・短い一文目。'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('save-button')));
    await settle(tester);
    final sheet = state.store.sheets.single;
    final lines = sheet.summaryLines();
    expect(lines.length, 1);
    expect(lines.single.text, '四文目は短い。');
    expect(sheet.fragments.single.aiSummaryIndices, [3]);
  });

  testWidgets('U3-02：途中まで話した後に認識エラーでも、積んだ文で確認へ進める',
      (tester) async {
    final fake = FakeSpeechService(
      available: true,
      segments: ['一文目。', '二文目。'],
      errorAfterSegments: 1,
    );
    final state = await makeState(speech: fake);
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await settle(tester);
    // エラーで破棄されず、確認画面へ進み、その旨が添えられる
    expect(find.byKey(const ValueKey('save-button')), findsOneWidget);
    expect(find.byKey(const ValueKey('review-error-note')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('save-button')));
    await settle(tester);
    final fragment = state.store.sheets.single.fragments.single;
    expect(fragment.rawText, '一文目。');
  });

  testWidgets('U3-03：AI整形断片の出所タップは恒等対応で正しい原文文を指す',
      (tester) async {
    final state = await makeState();
    final fragment = Fragment(
      id: 'ai1',
      createdAt: DateTime(2026, 12, 3, 21, 30),
      source: FragmentSource.voice,
      rawText: 'えーと。買い物に行った。料理を作った。映画を見た。',
      aiFormattedText: '買い物へ行った。料理を作った。映画を見た。楽しかった。',
    );
    await state.store.addFragment(fragment);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SheetView(sheet: state.store.sheets.single)),
    ));
    await tester.pump();
    // 本文1文目（AI整形文）をタップ → 原文の1文目「えーと。」が光る
    // （ルール補正の対応表で引くと、言い淀み文が落ちて1つずれてしまう）
    await tester.tap(find.byKey(const ValueKey('summary-ai1-0')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('原文'), findsOneWidget);
    final highlighted = <String>[];
    for (final e in find.byType(RichText).evaluate()) {
      final rt = e.widget as RichText;
      void walk(InlineSpan span) {
        if (span is TextSpan) {
          if (span.style?.backgroundColor != null && span.text != null) {
            highlighted.add(span.text!);
          }
          span.children?.forEach(walk);
        }
      }

      walk(rt.text);
    }
    expect(highlighted, ['えーと。']);
  });

  testWidgets('U3-04：整形中は原文が先行保存され、取消でルール整形の確認へ進める',
      (tester) async {
    final backend = OnDeviceAiBackend(
      client: FakeOnDeviceClient(
        status: OnDeviceStatus.available,
        responses: const ['{"text": "買い物に行った。", "sentences": [0]}'],
        responseDelay: const Duration(seconds: 5),
      ),
    );
    final state = await makeState(
      speech: FakeSpeechService(available: true, scriptedText: '買い物に行った。'),
      onDevice: backend,
    );
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('stop-button')));
    await tester.pump();
    await tester.pump();
    // 整形中画面：経過と取消がある
    expect(find.byKey(const ValueKey('processing-label')), findsOneWidget);
    expect(find.byKey(const ValueKey('processing-cancel')), findsOneWidget);
    // 原文はこの時点で端末内（ストアの下書き）に保存されている
    expect(state.store.pendingDraft?.rawText, '買い物に行った。');
    await tester.tap(find.byKey(const ValueKey('processing-cancel')));
    await tester.pump(const Duration(seconds: 6));
    await settle(tester);
    // 取消後はルール整形で確認画面へ進む
    expect(find.byKey(const ValueKey('save-button')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('save-button')));
    await settle(tester);
    expect(state.store.pendingDraft, isNull);
    expect(state.store.sheets.single.fragments.single.rawText, '買い物に行った。');
  });

  testWidgets('U3-04：起動時に整形中の下書きが残っていたら確認画面へ戻す',
      (tester) async {
    final store = JournalStore.inMemory();
    store.pendingDraft = PendingDraft(
      rawText: 'えーと、昨日の話。',
      startedAt: DateTime(2026, 12, 3, 21, 58),
      source: FragmentSource.voice,
    );
    final state = await makeState(store: store);
    await tester.pumpWidget(YorunoApp(state: state));
    await settle(tester);
    expect(find.byKey(const ValueKey('save-button')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('edit-toggle')));
    await tester.pump(const Duration(milliseconds: 300));
    final field =
        tester.widget<TextField>(find.byKey(const ValueKey('review-field')));
    expect(field.controller?.text, '昨日の話。');
  });

  testWidgets('U3-05：モデル未準備なら今日画面に一回だけ小さな案内が出る',
      (tester) async {
    final backend = OnDeviceAiBackend(
      client: FakeOnDeviceClient(status: OnDeviceStatus.needsDownload),
    );
    final state = await makeState(onDevice: backend);
    await tester.pumpWidget(YorunoApp(state: state));
    await settle(tester);
    expect(find.byKey(const ValueKey('ai-prepare-hint')), findsOneWidget);
    expect(state.store.aiPrepareHintShown, isTrue);
  });

  testWidgets('U3-06：認識が全面的に失敗しても、併用録音の音声だけで1枚が成立する',
      (tester) async {
    final audio = FakeAudioService();
    final state = await makeState(
      // 競合と判断できる種別のエラー（R-02 で発動条件を限定したため、
      // 適応の確認はこの種別で行う。error_no_match では発動しないことは
      // fix_v019_test の R-02 テストで検証する）。
      speech: FakeSpeechService(available: true, failWithError: 'error_audio_error'),
      audio: audio,
      audioDirectoryPath: '/tmp/yoruno-test',
    );
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await settle(tester);
    expect(find.text('声を残したよ'), findsOneWidget);
    final fragment = state.store.sheets.single.fragments.single;
    expect(fragment.isAudioOnly, isTrue);
    expect(fragment.audioFileName, isNotNull);
    expect(audio.startCalls, 1);
    // 同時利用が競合したとみなし、次回からは同時録音をしない
    expect(state.store.parallelAudioOk, isFalse);
  });

  testWidgets('U3-06：音声が無い失敗では「音声だけでも残す」導線から声だけ残せる',
      (tester) async {
    usePortrait(tester);
    final store = JournalStore.inMemory()..parallelAudioOk = false;
    final audio = FakeAudioService();
    final state = await makeState(
      speech: FakeSpeechService(available: true, failWithError: 'error_no_match'),
      audio: audio,
      audioDirectoryPath: '/tmp/yoruno-test',
      store: store,
    );
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await settle(tester);
    expect(find.byKey(const ValueKey('audio-fallback-button')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('audio-fallback-button')));
    await settle(tester);
    expect(find.byKey(const ValueKey('stop-button')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('stop-button')));
    await settle(tester);
    expect(find.text('声を残したよ'), findsOneWidget);
    expect(state.store.sheets.single.fragments.single.isAudioOnly, isTrue);
  });

  testWidgets('U3-06：原文層で音声を再生／停止できる', (tester) async {
    final audio = FakeAudioService();
    final state = await makeState(audio: audio);
    await state.store.addFragment(Fragment(
      id: 'af',
      createdAt: DateTime(2026, 12, 3, 21, 30),
      source: FragmentSource.voice,
      rawText: '',
      audioFileName: 'v-1.m4a',
    ));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SheetView(
          sheet: state.store.sheets.single,
          audioService: audio,
          audioPathFor: (name) => '/data/audio/$name',
        ),
      ),
    ));
    await tester.pump();
    // 表には音声だけの記録である旨が出る
    expect(find.byKey(const ValueKey('audio-only-note')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('flip-to-original')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('audio-play-af')));
    await tester.pump();
    expect(audio.playCalls, 1);
    expect(audio.lastPlayPath, '/data/audio/v-1.m4a');
    await tester.tap(find.byKey(const ValueKey('audio-play-af')));
    await tester.pump();
    expect(audio.isPlaying, isFalse);
  });

  testWidgets('U3-07：設定節で夜のはじまりと天気の場所を変えられる', (tester) async {
    final state = await makeState();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ReviewScreen(
          sheets: state.store.sheets,
          now: DateTime(2026, 12, 3, 22, 0),
          state: state,
        ),
      ),
    ));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('setting-night-start')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    await tester.tap(find.text('22時から'));
    await tester.pump();
    expect(state.store.settings.nightStartHour, 22);
    // 21:30 はまだ夜仕様にならず、22:30 はなる（充電状態が取れない端末の代替規定）
    expect(state.isNight(DateTime(2026, 12, 3, 21, 30)), isFalse);
    expect(state.isNight(DateTime(2026, 12, 3, 22, 30)), isTrue);
    await tester.tap(find.text('東京'));
    await tester.pump();
    expect(state.store.settings.weatherPlaceName, '東京');
  });

  test('U3-08：あとで整える—保存済み断片を端末AIで整え直せる', () async {
    final backend = OnDeviceAiBackend(
      client: FakeOnDeviceClient(
        status: OnDeviceStatus.available,
        responses: const [
          '{"text": "今日は買い物に行った。楽しかった。", "sentences": [0]}',
        ],
      ),
    );
    final state = await makeState(onDevice: backend);
    await state.store.addFragment(Fragment(
      id: 'r1',
      createdAt: DateTime(2026, 12, 3, 21, 30),
      source: FragmentSource.voice,
      rawText: 'えーと、今日は買い物に行った。楽しかった。',
    ));
    final message = await state.reformatLatestPendingFragment();
    expect(message, contains('整え直した'));
    final fragment = state.store.sheets.single.fragments.single;
    expect(fragment.aiFormattedText, '今日は買い物に行った。楽しかった。');
    expect(fragment.bodyText, '今日は買い物に行った。楽しかった。');
    // 整え直せるものが無ければ、その旨が返る
    final message2 = await state.reformatLatestPendingFragment();
    expect(message2, contains('ありません'));
  });

  testWidgets('U3-09：振り返りのカレンダーは月を移動できる', (tester) async {
    final state = await makeState();
    await state.store.addFragment(Fragment(
      id: 'nov',
      createdAt: DateTime(2026, 11, 15, 21, 30),
      source: FragmentSource.voice,
      rawText: '11月の話。',
    ));
    await state.store.addFragment(Fragment(
      id: 'dec',
      createdAt: DateTime(2026, 12, 3, 21, 30),
      source: FragmentSource.voice,
      rawText: '12月の話。',
    ));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ReviewScreen(sheets: state.store.sheets, now: DateTime(2026, 12, 3, 22, 0)),
      ),
    ));
    await tester.pump();
    expect(find.text('2026年12月'), findsOneWidget);
    expect(find.byKey(const ValueKey('calendar-2026-12-03')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('calendar-prev')));
    await tester.pump();
    expect(find.text('2026年11月'), findsOneWidget);
    expect(find.byKey(const ValueKey('calendar-2026-11-15')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('calendar-next')));
    await tester.pump();
    expect(find.text('2026年12月'), findsOneWidget);
  });

  testWidgets('U3-10：「今日の1枚」タブを開いたら表示は今日に戻る', (tester) async {
    usePortrait(tester);
    final state = await makeState(
      clock: () => DateTime(2026, 12, 3, 14, 0),
    );
    await state.store.addFragment(Fragment(
      id: 'y',
      createdAt: DateTime(2026, 12, 2, 21, 30),
      source: FragmentSource.voice,
      rawText: '昨日の話。',
    ));
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('yesterday-button')));
    await tester.pump();
    // 昨日の1枚が開く（日付は1枚自身に明示される）
    expect(find.textContaining('2026年12月2日'), findsWidgets);
    // タブを押し直すと「今日」に戻る
    await tester.tap(find.text('今日の1枚'));
    await tester.pump();
    expect(find.text('今日はまだ何も話していないよ。'), findsOneWidget);
  });

  testWidgets('U3-11：6:00を跨いで保存しても、断片は話し始めた日の1枚に入る',
      (tester) async {
    var now = DateTime(2026, 12, 4, 5, 58);
    final state = await makeState(
      speech: FakeSpeechService(available: true, scriptedText: '深夜の話。'),
      clock: () => now,
    );
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await tester.pump();
    // 処理・確認の間に6:00を跨ぐ
    now = DateTime(2026, 12, 4, 6, 2);
    await tester.tap(find.byKey(const ValueKey('stop-button')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('save-button')));
    await settle(tester);
    final sheet = state.store.sheets.single;
    expect(sheet.dayKey, '2026-12-03');
    expect(sheet.fragments.single.createdAt, DateTime(2026, 12, 4, 5, 58));
  });

  testWidgets('U3-12：1枚に文脈チップの取得時刻が小さく添えられる', (tester) async {
    final state = await makeState();
    await state.store.addFragment(
      Fragment(
        id: 'c1',
        createdAt: DateTime(2026, 12, 3, 21, 30),
        source: FragmentSource.voice,
        rawText: '買い物に行った。',
      ),
      chips: const ['晴れ', '出典：Open-Meteo'],
      chipsFetchedAt: DateTime(2026, 12, 3, 21, 32),
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SheetView(sheet: state.store.sheets.single)),
    ));
    await tester.pump();
    expect(find.byKey(const ValueKey('chips-fetched-at')), findsOneWidget);
    expect(find.textContaining('21:32ごろの様子'), findsOneWidget);
  });

  testWidgets('U3-13：自動再開の継ぎ目が小さく見える', (tester) async {
    final fake = FakeSpeechService(
      available: true,
      segments: ['一文目。'],
    );
    final state = await makeState(speech: fake);
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await settle(tester);
    // エンジンが自動停止→再開した直後は、続けている旨が見える
    expect(find.byKey(const ValueKey('stop-button')), findsOneWidget);
    expect(find.byKey(const ValueKey('restart-note')), findsOneWidget);
  });

  testWidgets('U3-14：診断節に現在の状態が常時表示される', (tester) async {
    final backend = OnDeviceAiBackend(
      client: FakeOnDeviceClient(status: OnDeviceStatus.needsDownload),
    );
    final state = await makeState(onDevice: backend);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ReviewScreen(
          sheets: state.store.sheets,
          now: DateTime(2026, 12, 3, 22, 0),
          state: state,
        ),
      ),
    ));
    await settle(tester);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('ai-status-line')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.textContaining('モデルの準備が必要です'), findsWidgets);
    // 準備の事前説明（時間・Wi-Fi）も出る
    expect(find.byKey(const ValueKey('ai-prepare-note')), findsOneWidget);
  });

  testWidgets('U3-15：初回はマイク許可の一文が出て、使えない時は復帰導線が出る',
      (tester) async {
    final state = await makeState(speech: FakeSpeechService(available: false));
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    expect(find.byKey(const ValueKey('mic-intro')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await tester.pump();
    expect(find.byKey(const ValueKey('speech-notice')), findsOneWidget);
    expect(find.byKey(const ValueKey('permission-hint')), findsOneWidget);
  });
}
