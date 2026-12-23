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

WeatherService _failingWeather() => WeatherService(
      client: MockClient((_) async => http.Response('error', 500)),
    );

Future<AppState> _state(DateTime fixedNow, {bool manualNight = false}) async {
  final store = JournalStore.inMemory();
  if (manualNight) {
    store.manualNightOverride = true;
    store.manualNightSetAt = fixedNow;
  }
  return AppState(
    store: store,
    speech: FakeSpeechService(available: false),
    weather: _failingWeather(),
    clock: () => fixedNow,
    // 画面テストでは端末AIを使えない状態にし、即ルール整形へ倒す。
    onDevice: OnDeviceAiBackend(
      client: FakeOnDeviceClient(status: OnDeviceStatus.unavailable),
    ),
  );
}

double contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  group('meaningful監査 v0.1.5：下限まわりの是正', () {
    test('M-02：灯りの上の墨は上下とも 4.5:1 以上', () {
      expect(contrastRatio(YorunoColors.ink, YorunoColors.lanternLight),
          greaterThanOrEqualTo(4.5));
      expect(contrastRatio(YorunoColors.ink, YorunoColors.lanternDeep),
          greaterThanOrEqualTo(4.5));
    });

    test('M-08：夜朱は夜カード・夜の紙の上で 4.5:1 以上', () {
      expect(
          contrastRatio(YorunoColors.vermilionNight, YorunoColors.paperCardNight),
          greaterThanOrEqualTo(4.5));
      expect(contrastRatio(YorunoColors.vermilionNight, YorunoColors.nightPaper),
          greaterThanOrEqualTo(4.5));
    });

    test('M-03：失敗通知の地はテーマ側で紙系に定義されている', () {
      final day = buildKamiToAkariTheme(night: false);
      final night = buildKamiToAkariTheme(night: true);
      expect(day.colorScheme.errorContainer, YorunoColors.errorPaperDay);
      expect(day.colorScheme.onErrorContainer, YorunoColors.ink);
      expect(night.colorScheme.errorContainer, YorunoColors.errorPaperNight);
      expect(night.colorScheme.onErrorContainer, YorunoColors.nightInk);
      expect(
          contrastRatio(YorunoColors.ink, YorunoColors.errorPaperDay),
          greaterThanOrEqualTo(4.5));
      expect(
          contrastRatio(YorunoColors.nightInk, YorunoColors.errorPaperNight),
          greaterThanOrEqualTo(4.5));
    });

    test('M-09：未選択ナビの不透明度は 0.75 で 4.5:1 以上', () {
      final theme = buildKamiToAkariTheme(night: false);
      final style = theme.navigationBarTheme.labelTextStyle!.resolve({});
      expect(style?.color, YorunoColors.ink.withValues(alpha: 0.75));
      final blended = Color.alphaBlend(
          YorunoColors.ink.withValues(alpha: 0.75), YorunoColors.washi);
      expect(contrastRatio(blended, YorunoColors.washi),
          greaterThanOrEqualTo(4.5));
    });

    testWidgets('M-10：今日画面の言葉は昼も夜も一言だけ', (tester) async {
      final day = await _state(DateTime(2026, 12, 3, 14, 0));
      await tester.pumpWidget(YorunoApp(state: day));
      await tester.pump();
      expect(find.text('書かなくていい。話せば今日は終わる'), findsNothing);
      expect(find.text('今日のことを、声で'), findsOneWidget);

      final night = await _state(DateTime(2026, 12, 3, 23, 0), manualNight: true);
      await tester.pumpWidget(YorunoApp(state: night));
      await tester.pump();
      expect(find.text('今日を終わらせる'), findsOneWidget);
      expect(find.text('書かなくていい。話せば今日は終わる'), findsNothing);
    });

    testWidgets('M-14：夜の保存完了では戻るボタンを出さない', (tester) async {
      final night = await _state(DateTime(2026, 12, 3, 23, 0), manualNight: true);
      await tester.pumpWidget(YorunoApp(state: night));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('quiet-button')));
      await tester.pump();
      await tester.enterText(
          find.byKey(const ValueKey('quiet-field')), '夜に静かに書いた。');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('quiet-save-button')));
      await tester.pump();
      expect(find.text('今日は終わり'), findsOneWidget);
      expect(find.text('今日の画面に戻る'), findsNothing);
      expect(find.text('今日の1枚を見る'), findsNothing);
    });

    testWidgets('M-14：昼の保存完了では戻るボタンを出す', (tester) async {
      final day = await _state(DateTime(2026, 12, 3, 14, 0));
      await tester.pumpWidget(YorunoApp(state: day));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('quiet-button')));
      await tester.pump();
      await tester.enterText(
          find.byKey(const ValueKey('quiet-field')), '昼に書いた。');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('quiet-save-button')));
      await tester.pump();
      expect(find.text('今日は終わり'), findsOneWidget);
      expect(find.text('今日の画面に戻る'), findsOneWidget);
    });
  });

  group('1枚の紙：色と形の役割', () {
    for (final night in [false, true]) {
      test('灯りの橙は部品の既定色へ漏れない（夜=$night）', () {
        final c = buildKamiToAkariTheme(night: night).colorScheme;
        const lantern = [YorunoColors.lanternLight, YorunoColors.lanternDeep];
        for (final color in [c.primary, c.secondary, c.secondaryContainer]) {
          expect(lantern, isNot(contains(color)));
        }
      });

      test('保存ボタンの文字は朱の上で 4.5:1 以上（夜=$night）', () {
        final c = buildKamiToAkariTheme(night: night).colorScheme;
        expect(contrastRatio(c.onPrimary, c.primary), greaterThanOrEqualTo(4.5));
      });

      test('補助の文字は紙の上で 4.5:1 以上（夜=$night）', () {
        final c = buildKamiToAkariTheme(night: night).colorScheme;
        final quiet =
            Color.alphaBlend(c.onSurface.withValues(alpha: 0.75), c.surface);
        expect(contrastRatio(quiet, c.surface), greaterThanOrEqualTo(4.5));
      });
    }

    testWidgets('同じ文は題と要約に2回並ばず、題から出所へ飛べる', (tester) async {
      final state = await _state(DateTime(2026, 12, 3, 14, 0));
      await state.store.addFragment(Fragment(
        id: 'a',
        createdAt: DateTime(2026, 12, 3, 13, 30),
        source: FragmentSource.voice,
        rawText: '買い物に行った。',
      ));
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: SheetView(sheet: state.store.sheets.single)),
      ));
      await tester.pump();
      expect(find.textContaining('買い物に行った'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('summary-a-0')));
      await tester.pumpAndSettle();
      expect(find.text('話したまま'), findsOneWidget);
    });
  });

  group('デザインB「紙と明かり」：色システム', () {
    test('正本の色と一致する', () {
      expect(YorunoColors.washi, const Color(0xFFFAF5EA));
      expect(YorunoColors.nightPaper, const Color(0xFF2E2A26));
      expect(YorunoColors.ink, const Color(0xFF33302B));
      expect(YorunoColors.lanternLight, const Color(0xFFF2A950));
      expect(YorunoColors.lanternDeep, const Color(0xFFE8813A));
      expect(YorunoColors.vermilion, const Color(0xFFC73E2C));
    });

    test('昼テーマ：地は和紙クリーム、文字は墨、朱が選択色', () {
      final theme = buildKamiToAkariTheme(night: false);
      expect(theme.scaffoldBackgroundColor, YorunoColors.washi);
      expect(theme.colorScheme.onSurface, YorunoColors.ink);
      expect(theme.colorScheme.primary, YorunoColors.vermilion);
      expect(theme.colorScheme.surface, YorunoColors.paperCardDay);
    });

    test('夜テーマ：地は夜の紙、文字は暖かい紙白', () {
      final theme = buildKamiToAkariTheme(night: true);
      expect(theme.scaffoldBackgroundColor, YorunoColors.nightPaper);
      expect(theme.colorScheme.onSurface, YorunoColors.nightInk);
      expect(theme.colorScheme.primary, YorunoColors.vermilionNight);
      expect(theme.colorScheme.surface, YorunoColors.paperCardNight);
    });
  });

  group('デザインB：今日画面', () {
    testWidgets('昼は和紙クリームの地に、灯りの録音ボタンが1つ', (tester) async {
      final state = await _state(DateTime(2026, 12, 3, 14, 0));
      await tester.pumpWidget(YorunoApp(state: state));
      await tester.pump();
      final app =
          tester.widget<MaterialApp>(find.byType(MaterialApp).first);
      expect(app.theme?.scaffoldBackgroundColor, YorunoColors.washi);
      // 録音ボタンは灯りのグラデーション（橙→深い橙）。
      final face = tester.widget<Container>(
        find.byKey(const ValueKey('lantern-button-face')),
      );
      final decoration = face.decoration as BoxDecoration;
      final gradient = decoration.gradient as LinearGradient;
      expect(
        gradient.colors,
        [YorunoColors.lanternLight, YorunoColors.lanternDeep],
      );
      expect(find.text('話す'), findsOneWidget);
    });

    testWidgets('夜仕様は夜の紙の地になり、灯りは残る', (tester) async {
      final state =
          await _state(DateTime(2026, 12, 3, 23, 0), manualNight: true);
      await tester.pumpWidget(YorunoApp(state: state));
      await tester.pump();
      expect(state.isNight(), isTrue);
      final app =
          tester.widget<MaterialApp>(find.byType(MaterialApp).first);
      expect(app.theme?.scaffoldBackgroundColor, YorunoColors.nightPaper);
      expect(
        find.byKey(const ValueKey('lantern-button-face')),
        findsOneWidget,
      );
    });
  });

  group('デザインB：振り返り', () {
    testWidgets('記録のある日だけ朱の印が付き、未記録日には付かない', (tester) async {
      final state = await _state(DateTime(2026, 12, 3, 14, 0));
      await state.store.addFragment(Fragment(
        id: 'a',
        createdAt: DateTime(2026, 12, 3, 21, 30),
        source: FragmentSource.voice,
        rawText: '昨日の話をした。',
      ));
      await tester.pumpWidget(MaterialApp(
        theme: buildKamiToAkariTheme(night: false),
        home: Scaffold(
          body: ReviewScreen(
            sheets: state.store.sheets,
            now: DateTime(2026, 12, 3, 22, 0),
          ),
        ),
      ));
      await tester.pump();
      expect(find.byKey(const ValueKey('calendar-2026-12-03')), findsOneWidget);
      expect(find.byKey(const ValueKey('calendar-2026-12-04')), findsNothing);
      // 朱の印は小さな朱の丸。
      final seal = tester.widget<Container>(
        find.byKey(const ValueKey('seal-2026-12-03')),
      );
      final decoration = seal.decoration as BoxDecoration;
      expect(decoration.color, YorunoColors.vermilion);
      expect(find.byKey(const ValueKey('seal-2026-12-04')), findsNothing);
    });
  });
}
