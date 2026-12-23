import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:yorunoichimai/app_state.dart';
import 'package:yorunoichimai/core/onboarding.dart';
import 'package:yorunoichimai/data/journal.dart';
import 'package:yorunoichimai/data/weather.dart';
import 'package:yorunoichimai/services/on_device_ai.dart';
import 'package:yorunoichimai/services/speech_service.dart';

/// 初回の案内のテストで共用する手順。
AppState onboardingState({bool night = false, SpeechService? speech}) {
  final now = DateTime(2026, 12, 3, 14, 0);
  final store = JournalStore.inMemory(onboarded: false);
  if (night) {
    store
      ..manualNightOverride = true
      ..manualNightSetAt = now;
  }
  return AppState(
    store: store,
    speech: speech ?? FakeSpeechService(available: true, scriptedText: ''),
    weather: WeatherService(
      client: MockClient((_) async => http.Response('e', 500)),
    ),
    clock: () => now,
    onDevice: OnDeviceAiBackend(
      client: FakeOnDeviceClient(status: OnDeviceStatus.unavailable),
    ),
  );
}

Finder byKey(String key) => find.byKey(ValueKey(key));

/// ページの切り替わりと、入ってきた絵の動きが終わるまで進める。
Future<void> settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 1100));
  await tester.pump();
}

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(byKey(key));
  await tester.pump();
  await tester.tap(byKey(key));
  await tester.pump();
}

Future<void> nextPage(WidgetTester tester, OnboardingPage page) async {
  await tapKey(tester, 'onboarding-next-${page.name}');
  await settle(tester);
}

Future<void> answer(WidgetTester tester, String name) async {
  await tapKey(tester, 'onboarding-$name');
  await tester.pump(const Duration(milliseconds: 1100));
  await settle(tester);
}

/// 指定したページまで進める。着いたページごとに [onPage] を呼ぶ。
Future<void> walk(
  WidgetTester tester, {
  String concern = 'writing',
  String bedtime = 'early',
  OnboardingPage until = OnboardingPage.start,
  Future<void> Function(OnboardingPage page)? onPage,
}) async {
  await settle(tester);
  for (final page in OnboardingPage.values) {
    await onPage?.call(page);
    if (page == until) return;
    switch (page) {
      case OnboardingPage.concern:
        await answer(tester, concern);
      case OnboardingPage.bedtime:
        await answer(tester, bedtime);
      default:
        await nextPage(tester, page);
    }
  }
}
