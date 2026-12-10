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

/// 競合と判断できるエラーで録音し、端末適応を発動させる（R-02 の経路）。
Future<void> triggerAdaptation(WidgetTester tester, JournalStore store) async {
  final state = await makeState(
    speech: FakeSpeechService(available: true, failWithError: 'error_client'),
    audio: FakeAudioService(),
    audioDirectoryPath: '/tmp/yoruno-test',
    store: store,
  );
  await tester.pumpWidget(YorunoApp(state: state));
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('record-button')));
  await settle(tester);
  expect(store.parallelAudioOk, isFalse);
  expect(store.parallelAudioNoticePending, isTrue);
}

/// 振り返りの設定節（単体）から同時録音に戻す。
Future<void> restoreFromSettings(WidgetTester tester, JournalStore store) async {
  final state = await makeState(store: store);
  await tester.pumpWidget(const SizedBox());
  await tester.pump();
  await tester.pumpWidget(MaterialApp(
    home: Scaffold(
      body: ReviewScreen(
        sheets: store.sheets,
        now: DateTime(2026, 12, 3, 22, 0),
        state: state,
      ),
    ),
  ));
  await settle(tester);
  await tester.scrollUntilVisible(
    find.byKey(const ValueKey('setting-parallel-audio-restore')),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pump();
  await tester.tap(find.byKey(const ValueKey('setting-parallel-audio-restore')));
  await tester.pump();
}

void main() {
  testWidgets(
      'R2-01：適応発動→同じセッションで設定から復帰→再起動相当でも知らせが出ない',
      (tester) async {
    final store = JournalStore.inMemory();
    // 適応を発動させる（知らせはまだ出ていない＝保留が立った状態）。
    await triggerAdaptation(tester, store);
    // 知らせが出る前に、設定節から同時録音へ戻す。
    await restoreFromSettings(tester, store);
    expect(store.parallelAudioOk, isTrue);
    // 復帰した時点で、知らせ保留も下りていること。
    expect(store.parallelAudioNoticePending, isFalse);

    // 再起動相当（State を作り直して起動し直す）でも、実態と違う
    // 「次からは聞き取りを優先します」の知らせは出ない。
    final state3 = await makeState(store: store);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await tester.pumpWidget(YorunoApp(state: state3));
    await settle(tester);
    expect(find.byKey(const ValueKey('parallel-audio-off-note')), findsNothing);
    expect(store.parallelAudioNoticePending, isFalse);
  });

  testWidgets('R2-01：知らせ表示中のセッションで設定から戻すと、今日画面の知らせが消える',
      (tester) async {
    final store = JournalStore.inMemory()
      ..parallelAudioOk = false
      ..parallelAudioNoticePending = true;
    // 昼の時刻で開く（夜仕様では振り返りタブが出ないため）。
    final state = await makeState(
      store: store,
      clock: () => DateTime(2026, 12, 3, 14, 0),
    );
    await tester.pumpWidget(YorunoApp(state: state));
    await settle(tester);
    // 起動時に知らせが出て、保留は下りる。
    expect(find.byKey(const ValueKey('parallel-audio-off-note')), findsOneWidget);
    expect(store.parallelAudioNoticePending, isFalse);

    // 振り返りの設定節へ行き、同時録音に戻す。
    await tester.tap(find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text('振り返り'),
    ));
    await settle(tester);
    final reviewScrollable = find
        .descendant(of: find.byType(ReviewScreen), matching: find.byType(Scrollable))
        .first;
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('setting-parallel-audio-restore')),
      200,
      scrollable: reviewScrollable,
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('setting-parallel-audio-restore')));
    await settle(tester);
    expect(store.parallelAudioOk, isTrue);
    expect(store.parallelAudioNoticePending, isFalse);

    // 今日画面に戻ると、知らせは消えている（実態と説明が一致する）。
    await tester.tap(find.descendant(
      of: find.byType(NavigationBar),
      matching: find.text('今日'),
    ));
    await settle(tester);
    expect(find.byKey(const ValueKey('parallel-audio-off-note')), findsNothing);
  });

  testWidgets('R2-01：復帰後に適応が再発動したら、知らせ保留は再び立つ', (tester) async {
    final store = JournalStore.inMemory();
    await triggerAdaptation(tester, store);
    await restoreFromSettings(tester, store);
    expect(store.parallelAudioOk, isTrue);
    expect(store.parallelAudioNoticePending, isFalse);

    // 同時録音を試し直して、また競合エラーになったら適応は再発動し、
    // 知らせ保留も改めて立つ（知らせの再設定が効いていることの確認）。
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await triggerAdaptation(tester, store);
  });
}
