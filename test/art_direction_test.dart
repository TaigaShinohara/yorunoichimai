import 'dart:io';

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
import 'package:yorunoichimai/ui/settings_screen.dart';

/// アート方針（design/DESIGN_B_KAMI_TO_AKARI.md）から外れていないことの確認。
AppState _state({SpeechService? speech}) => AppState(
      store: JournalStore.inMemory(),
      speech: speech ?? FakeSpeechService(available: false),
      weather: WeatherService(
        client: MockClient((_) async => http.Response('e', 500)),
      ),
      clock: () => DateTime(2026, 12, 3, 14, 0),
      onDevice: OnDeviceAiBackend(
        client: FakeOnDeviceClient(status: OnDeviceStatus.unavailable),
      ),
    );

class _DownloadFails extends FakeOnDeviceClient {
  _DownloadFails() : super(status: OnDeviceStatus.needsDownload);

  @override
  Future<void> downloadModel() async =>
      throw const OnDeviceException('モデルを取得できませんでした。');
}

String? _family(WidgetTester tester, Finder text) => tester
    .widget<RichText>(find.descendant(of: text, matching: find.byType(RichText)))
    .text
    .style
    ?.fontFamily;

void main() {
  final ui = Directory('lib/ui')
      .listSync()
      .whereType<File>()
      // 引退したアイコン描画（アプリからは使わない）は除く。
      .where((f) => !f.path.endsWith('lantern_icon.dart'))
      .toList();

  test('月・星・太陽と、丸い絵を使わない', () {
    final banned = RegExp(
        r'Icons\.\w*(night|moon|star|sunny|bedtime|dark_mode|light_mode|circle)\w*');
    for (final f in ui) {
      expect(banned.allMatches(f.readAsStringSync()).map((m) => m[0]), isEmpty,
          reason: f.path);
    }
  });

  test('余白・角丸・色は決めた値だけを使う（共通部品の外に数値を書かない）', () {
    final banned = RegExp(
        r'SizedBox\((height|width): [\d.]+\)|EdgeInsets\.\w+\([^)]*\d|BorderRadius\.circular|Radius\.circular|Color\(0x|(?<!Yoruno)Colors\.');
    for (final f in ui.where((f) => !f.path.endsWith('kami_to_akari.dart'))) {
      expect(banned.allMatches(f.readAsStringSync()).map((m) => m[0]), isEmpty,
          reason: f.path);
    }
  });

  for (final night in [false, true]) {
    test('押した反応・開閉・選択肢も紙と墨だけ（${night ? '夜' : '昼'}）', () {
      final t = buildKamiToAkariTheme(night: night);
      const square = RoundedRectangleBorder(borderRadius: yorunoRadius);
      expect(t.splashFactory, InkRipple.splashFactory);
      expect(t.navigationBarTheme.indicatorShape, square);
      expect(t.iconButtonTheme.style?.shape?.resolve({}), square);
      expect(t.expansionTileTheme.iconColor, t.colorScheme.onSurface);
      expect(t.bottomSheetTheme.backgroundColor, t.scaffoldBackgroundColor);
      expect(t.bottomSheetTheme.modalElevation, 0);
    });
  }

  testWidgets('案内はゴシック、話した文と日付は手書き', (tester) async {
    await tester.pumpWidget(YorunoApp(
      state: _state(
        speech: FakeSpeechService(available: true, scriptedText: ''),
      ),
    ));
    await tester.pump();
    expect(_family(tester, find.text('12月3日（木）').first), 'KleeOne');
    await tester.tap(find.byKey(const ValueKey('record-button')));
    await tester.pump();
    expect(_family(tester, find.text('話してみて')), isNot('KleeOne'));
    await tester.tap(find.byKey(const ValueKey('cancel-button')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('quiet-button')));
    await tester.pump();
    expect(_family(tester, find.text('今日のこと')), isNot('KleeOne'));
  });

  testWidgets('整える機能が使えなくても、仕組みの言葉を出さない', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildKamiToAkariTheme(night: false),
      home: FormattingScreen(state: _state()),
    ));
    await tester.pumpAndSettle();
    for (final key in ['ai-prepare-button', 'ai-verify-button', 'ai-diagnose-button']) {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('ai-message')), findsOneWidget);
      expect(
        find.textContaining(RegExp('AI|モデル|Gemini|Apple|音声認識')),
        findsNothing,
        reason: key,
      );
    }
  });

  testWidgets('準備に失敗したら、もう一度「準備する」へ誘導しない', (tester) async {
    final state = AppState(
      store: JournalStore.inMemory(),
      speech: FakeSpeechService(available: false),
      weather: WeatherService(
        client: MockClient((_) async => http.Response('e', 500)),
      ),
      onDevice: OnDeviceAiBackend(client: _DownloadFails()),
    );
    await tester.pumpWidget(MaterialApp(
      theme: buildKamiToAkariTheme(night: false),
      home: FormattingScreen(state: state),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ai-prepare-button')));
    await tester.pumpAndSettle();
    expect(find.textContaining('うまくいかなかったよ'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('ai-verify-button')));
    await tester.pumpAndSettle();
    expect(find.textContaining('先に「準備する」'), findsOneWidget);
  });

  test('起動画面の地はアプリの地と同じ', () {
    String hex(Color c) =>
        '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';
    const res = 'android/app/src/main/res';
    expect(File('$res/values/colors.xml').readAsStringSync(),
        contains(hex(YorunoColors.washi)));
    expect(File('$res/values-night/colors.xml').readAsStringSync(),
        contains(hex(YorunoColors.nightPaper)));
    for (final name in ['LaunchScreen', 'Main']) {
      expect(
          File('ios/Runner/Base.lproj/$name.storyboard').readAsStringSync(),
          contains('<color key="backgroundColor" name="Paper"/>'));
    }
  });
}
