import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'package:yorunoichimai/ui/settings_screen.dart';
import 'package:yorunoichimai/ui/sheet_view.dart';

Future<AppState> goldenState(
  DateTime fixedNow, {
  bool manualNight = false,
  SpeechService? speech,
}) async {
  final store = JournalStore.inMemory();
  if (manualNight) {
    store.manualNightOverride = true;
    store.manualNightSetAt = fixedNow;
  }
  return AppState(
    store: store,
    speech: speech ?? FakeSpeechService(available: false),
    weather: WeatherService(client: MockClient((_) async => http.Response('e', 500))),
    clock: () => fixedNow,
    // 画面テストでは端末AIを使えない状態にし、即ルール整形へ倒す。
    onDevice: OnDeviceAiBackend(
      client: FakeOnDeviceClient(status: OnDeviceStatus.unavailable),
    ),
  );
}

/// golden はスマホ縦長（390×844）で撮る（M-15）。
/// 従来の 800×600 横長では実機のリズム・余白が検証できなかった。
void usePortrait(WidgetTester tester) {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() => tester.view.reset());
}

Future<void> addSheetFragment(AppState state, {DateTime? at}) async {
  await state.store.addFragment(
    Fragment(
      id: 'a-${at?.day ?? 3}',
      createdAt: at ?? DateTime(2026, 12, 3, 21, 30),
      source: FragmentSource.voice,
      rawText: '買い物に行った。料理を作った。明日は早起きする。',
    ),
    chips: const ['晴れ', '気圧 1013 hPa', '出典：Open-Meteo'],
  );
}

/// 同梱の書体で描く。読める文字で確認でき、どのPCでも同じ絵になる。
/// アプリの言葉は実機では端末のゴシックだが、ここでは同じ書体で代用する。
Future<void> loadBundledFont() async {
  final data = rootBundle.load('assets/fonts/KleeOne-SemiBold.ttf');
  for (final family in ['KleeOne', 'Roboto', 'FlutterTest', 'Ahem']) {
    await (FontLoader(family)..addFont(data)).load();
  }
  await (FontLoader('MaterialIcons')
        ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
      .load();
}

void main() {
  setUpAll(loadBundledFont);

  testWidgets('golden: 今日画面（昼）', (tester) async {
    usePortrait(tester);
    final state = await goldenState(DateTime(2026, 12, 3, 14, 0));
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await expectLater(find.byType(YorunoApp), matchesGoldenFile('goldens/today_day.png'));
  });

  testWidgets('golden: 今日画面（夜仕様）', (tester) async {
    usePortrait(tester);
    final state = await goldenState(DateTime(2026, 12, 3, 23, 0), manualNight: true);
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await expectLater(find.byType(YorunoApp), matchesGoldenFile('goldens/today_night.png'));
  });

  testWidgets('golden: 今日画面（録音中）', (tester) async {
    usePortrait(tester);
    final state = await goldenState(
      DateTime(2026, 12, 3, 14, 0),
      speech: FakeSpeechService(available: true, scriptedText: '買い物に行った。'),
    );
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await expectLater(find.byType(YorunoApp), matchesGoldenFile('goldens/today_recording.png'));
  });

  testWidgets('golden: 今日画面（確認）', (tester) async {
    usePortrait(tester);
    final state = await goldenState(
      DateTime(2026, 12, 3, 14, 0),
      speech: FakeSpeechService(available: true, scriptedText: '買い物に行った。料理を作った。'),
    );
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('stop-button')));
    await tester.pump();
    await tester.pump();
    await expectLater(find.byType(YorunoApp), matchesGoldenFile('goldens/today_review.png'));
  });

  testWidgets('golden: 今日画面（整形中）', (tester) async {
    usePortrait(tester);
    final store = JournalStore.inMemory();
    final state = AppState(
      store: store,
      speech: FakeSpeechService(available: true, scriptedText: '買い物に行った。'),
      weather: WeatherService(client: MockClient((_) async => http.Response('e', 500))),
      clock: () => DateTime(2026, 12, 3, 14, 0),
      // 生成を遅らせて、整形中画面を写す（U3-04）。
      onDevice: OnDeviceAiBackend(
        client: FakeOnDeviceClient(
          status: OnDeviceStatus.available,
          responses: const ['{"text": "買い物に行った。", "sentences": [0]}'],
          responseDelay: const Duration(minutes: 5),
        ),
      ),
    );
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('stop-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await expectLater(find.byType(YorunoApp), matchesGoldenFile('goldens/today_processing.png'));
    // 遅延生成とタイムアウトのタイマーを流し切ってから終える
    await tester.pump(const Duration(minutes: 6));
    await tester.pump();
  });

  testWidgets('golden: 今日画面（静かモード）', (tester) async {
    usePortrait(tester);
    final state = await goldenState(DateTime(2026, 12, 3, 14, 0));
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('quiet-button')));
    await tester.pump();
    await expectLater(find.byType(YorunoApp), matchesGoldenFile('goldens/today_quiet.png'));
  });

  testWidgets('golden: 今日画面（保存完了）', (tester) async {
    usePortrait(tester);
    final state = await goldenState(DateTime(2026, 12, 3, 14, 0));
    await tester.pumpWidget(YorunoApp(state: state));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('quiet-button')));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('quiet-field')), '静かに書いた今日。');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('quiet-save-button')));
    await tester.pump();
    // ハンコが押し終わるまで待つ
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await expectLater(find.byType(YorunoApp), matchesGoldenFile('goldens/today_saved.png'));
  });

  testWidgets('golden: 今日の1枚', (tester) async {
    usePortrait(tester);
    final state = await goldenState(DateTime(2026, 12, 3, 14, 0));
    await addSheetFragment(state);
    await tester.pumpWidget(MaterialApp(
      theme: buildKamiToAkariTheme(night: false),
      home: Scaffold(body: SheetView(sheet: state.store.sheets.single)),
    ));
    await tester.pump();
    await expectLater(find.byType(SheetView), matchesGoldenFile('goldens/sheet.png'));
  });

  testWidgets('golden: 今日の1枚（文が多い日は話した順）', (tester) async {
    usePortrait(tester);
    final state = await goldenState(DateTime(2026, 12, 3, 23, 0), manualNight: true);
    await state.store.addFragment(Fragment(
      id: 'long',
      createdAt: DateTime(2026, 12, 3, 21, 30),
      source: FragmentSource.voice,
      rawText: '今日は朝から雨だった。会社に行くのが大変だった。午後は会議で疲れた。'
          'でも夜ごはんのカレーがおいしかった。明日は休み。',
    ));
    await tester.pumpWidget(MaterialApp(
      theme: buildKamiToAkariTheme(night: true),
      home: Scaffold(body: SheetView(sheet: state.store.sheets.single)),
    ));
    await tester.pump();
    await expectLater(find.byType(SheetView), matchesGoldenFile('goldens/sheet_long_night.png'));
  });

  testWidgets('golden: 今日の1枚（夜仕様）', (tester) async {
    usePortrait(tester);
    final state = await goldenState(DateTime(2026, 12, 3, 23, 0), manualNight: true);
    await addSheetFragment(state);
    await tester.pumpWidget(MaterialApp(
      theme: buildKamiToAkariTheme(night: true),
      home: Scaffold(body: SheetView(sheet: state.store.sheets.single)),
    ));
    await tester.pump();
    await expectLater(find.byType(SheetView), matchesGoldenFile('goldens/sheet_night.png'));
  });

  testWidgets('golden: 振り返り（記録あり）', (tester) async {
    usePortrait(tester);
    final state = await goldenState(DateTime(2026, 12, 3, 14, 0));
    await addSheetFragment(state, at: DateTime(2026, 12, 2, 21, 30));
    await addSheetFragment(state, at: DateTime(2026, 12, 3, 21, 30));
    await tester.pumpWidget(MaterialApp(
      theme: buildKamiToAkariTheme(night: false),
      home: Scaffold(
        body: ReviewScreen(sheets: state.store.sheets, now: DateTime(2026, 12, 3, 22, 0)),
      ),
    ));
    await tester.pump();
    await expectLater(find.byType(ReviewScreen), matchesGoldenFile('goldens/review.png'));
  });

  testWidgets('golden: 振り返り（空）', (tester) async {
    usePortrait(tester);
    final state = await goldenState(DateTime(2026, 12, 3, 14, 0));
    await tester.pumpWidget(MaterialApp(
      theme: buildKamiToAkariTheme(night: false),
      home: Scaffold(
        body: ReviewScreen(sheets: state.store.sheets, now: DateTime(2026, 12, 3, 22, 0)),
      ),
    ));
    await tester.pump();
    await expectLater(find.byType(ReviewScreen), matchesGoldenFile('goldens/review_empty.png'));
  });

  testWidgets('golden: 振り返り（夜仕様）', (tester) async {
    usePortrait(tester);
    final state = await goldenState(DateTime(2026, 12, 3, 23, 0), manualNight: true);
    await addSheetFragment(state, at: DateTime(2026, 12, 3, 21, 30));
    await tester.pumpWidget(MaterialApp(
      theme: buildKamiToAkariTheme(night: true),
      home: Scaffold(
        body: ReviewScreen(sheets: state.store.sheets, now: DateTime(2026, 12, 3, 23, 0)),
      ),
    ));
    await tester.pump();
    await expectLater(find.byType(ReviewScreen), matchesGoldenFile('goldens/review_night.png'));
  });

  testWidgets('golden: 設定', (tester) async {
    usePortrait(tester);
    final state = await goldenState(DateTime(2026, 12, 3, 14, 0));
    await tester.pumpWidget(MaterialApp(
      theme: buildKamiToAkariTheme(night: false),
      home: SettingsScreen(state: state),
    ));
    await tester.pump();
    await expectLater(find.byType(SettingsScreen), matchesGoldenFile('goldens/settings.png'));
  });
}
