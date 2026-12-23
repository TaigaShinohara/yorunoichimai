import 'package:flutter/foundation.dart';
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
import 'package:yorunoichimai/ui/settings_screen.dart';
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

/// 確認画面に出ている要約行を表示順に拾う。
/// 題になった一文は末尾の句点を落として出るので、補って比べる。
List<String> shownSummaryLines(WidgetTester tester) {
  final lines = <String>[];
  for (final line in tester.widgetList<PaperLine>(find.byType(PaperLine))) {
    lines.add(line.text.endsWith('。') ? line.text : '${line.text}。');
  }
  return lines;
}

void main() {
  testWidgets('R-01：AI選択済み断片がある日の追記でも、確認画面の要約と保存後の1枚が一致する',
      (tester) async {
    final state = await makeState(
      speech: FakeSpeechService(
        available: true,
        scriptedText: '二つ目の話。今日は図書館で本を借りた。',
      ),
    );
    // その日の1件目：端末AIが文番号0を選んだ断片（再審査の実測再現ケース）。
    await state.store.addFragment(Fragment(
      id: 'first',
      createdAt: DateTime(2026, 12, 3, 21, 30),
      source: FragmentSource.voice,
      rawText: '朝は散歩に行った。昼は買い物をした。夜は本を読んだ。',
      aiSummaryIndices: [0],
    ));
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('stop-button')));
    await settle(tester);
    expect(find.byKey(const ValueKey('save-button')), findsOneWidget);
    // プレビューは保存後の実シートと同じ組み立て（全断片プール＋AI選択優先）
    // なので、2件目の文ではなく1件目のAI選択行が要約として見える。
    final shown = shownSummaryLines(tester);
    expect(shown, ['朝は散歩に行った。']);
    await tester.tap(find.byKey(const ValueKey('save-button')));
    await settle(tester);
    final sheet = state.store.sheets.single;
    expect(sheet.fragments.length, 2);
    expect(sheet.summaryLines().map((l) => l.text).toList(), shown);
  });

  testWidgets('R-01：AI選択が無い日の追記でも、確認画面の要約と保存後の1枚が一致する',
      (tester) async {
    final state = await makeState(
      speech: FakeSpeechService(
        available: true,
        scriptedText: '五文目の話。六文目は短い。',
      ),
    );
    await state.store.addFragment(Fragment(
      id: 'first',
      createdAt: DateTime(2026, 12, 3, 21, 30),
      source: FragmentSource.voice,
      rawText: '一文目は短い。二文目も短い。三文目はとても長くて、今日いちばんの出来事をくわしく話した文。四文目も短い。',
    ));
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('stop-button')));
    await settle(tester);
    expect(find.byKey(const ValueKey('save-button')), findsOneWidget);
    // 全断片プールでの抽出（最大3行）になっている
    // （新しい断片だけで組むと、その2文だけが要約になってしまう）。
    final shown = shownSummaryLines(tester);
    expect(shown.length, 3);
    expect(shown.first, '一文目は短い。');
    await tester.tap(find.byKey(const ValueKey('save-button')));
    await settle(tester);
    final sheet = state.store.sheets.single;
    expect(sheet.summaryLines().map((l) => l.text).toList(), shown);
  });

  testWidgets('R-02：何も聞き取れずに止めただけでは、適応は発動せず音声だけ断片も残らない',
      (tester) async {
    final audio = FakeAudioService();
    final fake = FakeSpeechService(
      available: true,
      segments: const [],
      doneWhenExhausted: false,
    );
    final state = await makeState(
      speech: fake,
      audio: audio,
      audioDirectoryPath: '/tmp/yoruno-test',
    );
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await settle(tester);
    expect(find.byKey(const ValueKey('stop-button')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('stop-button')));
    await settle(tester);
    // 失敗通知と「音声だけでも残す」導線は出る
    expect(find.byKey(const ValueKey('speech-notice')), findsOneWidget);
    expect(find.byKey(const ValueKey('audio-fallback-button')), findsOneWidget);
    // 無音の「音声だけの断片」は自動保存されず、完走率にも数えない
    expect(state.store.sheets, isEmpty);
    expect(state.store.metrics.mainSaved, 0);
    // 端末適応は発動しない（次回も同時録音が行われる）
    expect(state.store.parallelAudioOk, isTrue);
    expect(state.store.parallelAudioNoticePending, isFalse);
    // 併用録音は破棄された
    expect(audio.cancelCalls, 1);
  });

  testWidgets('R-02：error_no_match では適応は発動しないが、音声だけの1枚は成立する',
      (tester) async {
    final audio = FakeAudioService();
    final state = await makeState(
      speech: FakeSpeechService(available: true, failWithError: 'error_no_match'),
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
    // 聞き取り自体は動いていたエラーなので、同時利用の競合とはみなさない
    expect(state.store.parallelAudioOk, isTrue);
    expect(state.store.parallelAudioNoticePending, isFalse);
  });

  testWidgets('R-02：競合と判断できるエラーでは適応が発動し、次回に知らせが出る',
      (tester) async {
    final store = JournalStore.inMemory();
    final audio = FakeAudioService();
    final state = await makeState(
      speech: FakeSpeechService(available: true, failWithError: 'error_client'),
      audio: audio,
      audioDirectoryPath: '/tmp/yoruno-test',
      store: store,
    );
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await settle(tester);
    // その夜は音声だけの1枚として成立し、適応が発動して知らせが保留される
    expect(find.text('声を残したよ'), findsOneWidget);
    expect(store.parallelAudioOk, isFalse);
    expect(store.parallelAudioNoticePending, isTrue);

    // 次にアプリを開いたとき、今日画面で一度だけ知らせが出て、保留は下りる
    // （State を作り直すため、いったん空のツリーを挟んで起動し直しを再現する）
    final state2 = await makeState(store: store);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await tester.pumpWidget(YorunoApp(state: state2));
    await settle(tester);
    expect(find.byKey(const ValueKey('parallel-audio-off-note')), findsOneWidget);
    expect(store.parallelAudioNoticePending, isFalse);
  });

  testWidgets('R-02：振り返りの設定節から同時録音に戻せる', (tester) async {
    final store = JournalStore.inMemory()..parallelAudioOk = false;
    final state = await makeState(store: store);
    await tester.pumpWidget(MaterialApp(
      home: SettingsScreen(state: state),
    ));
    await settle(tester);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('setting-parallel-audio-restore')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump();
    expect(find.textContaining('聞き取りを優先しています'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('setting-parallel-audio-restore')));
    await tester.pump();
    expect(store.parallelAudioOk, isTrue);
    // 戻すと、状態表示も同時録音ありに戻る
    expect(find.text('オン'), findsOneWidget);
    expect(find.textContaining('聞き取りを優先しています'), findsNothing);
  });

  testWidgets('声を残せない iPhone では「声も残す」を出さない', (tester) async {
    final store = JournalStore.inMemory()..parallelAudioOk = false;
    final state = await makeState(store: store);
    await tester.pumpWidget(MaterialApp(home: SettingsScreen(state: state)));
    await settle(tester);
    expect(find.byKey(const ValueKey('setting-weather-place')), findsOneWidget);
    expect(find.byKey(const ValueKey('setting-parallel-audio')), findsNothing);
    expect(find.byKey(const ValueKey('setting-parallel-audio-restore')),
        findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('R-03：静かモードの整形中は「待たずに保存する」と出て、取消でそのまま保存される',
      (tester) async {
    final backend = OnDeviceAiBackend(
      client: FakeOnDeviceClient(
        status: OnDeviceStatus.available,
        responses: const ['{"text": "買い物に行った。", "sentences": [0]}'],
        responseDelay: const Duration(seconds: 5),
      ),
    );
    final state = await makeState(onDevice: backend);
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('quiet-button')));
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('quiet-field')),
      '買い物に行った。',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('quiet-save-button')));
    await tester.pump();
    await tester.pump();
    // 整形中：静かモードには確認画面がないので、文言は実態どおり「保存」
    expect(find.byKey(const ValueKey('processing-label')), findsOneWidget);
    expect(find.text('待たずに保存する'), findsOneWidget);
    expect(find.text('待たずに確認へ進む'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('processing-cancel')));
    await tester.pump(const Duration(seconds: 6));
    await settle(tester);
    // 取消しても保存は止まらず、ルール整形でそのまま保存される
    expect(find.text('今日は終わり'), findsOneWidget);
    final fragment = state.store.sheets.single.fragments.single;
    expect(fragment.source, FragmentSource.quiet);
    expect(fragment.rawText, '買い物に行った。');
  });
}
