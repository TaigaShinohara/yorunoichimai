import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yorunoichimai/core/onboarding.dart';
import 'package:yorunoichimai/core/text_formatter.dart';
import 'package:yorunoichimai/data/journal.dart';
import 'package:yorunoichimai/main.dart';
import 'package:yorunoichimai/services/speech_service.dart';

import 'golden_test.dart' show loadBundledFont, usePortrait;
import 'onboarding_helpers.dart';

/// 初回の案内（docs/ONBOARDING_v1.md）。
double _headingY(WidgetTester tester, String text) =>
    tester.getTopLeft(find.text(text)).dy;

void main() {
  setUpAll(loadBundledFont);

  test('使い方はちょうど3つで、質問と結果は別のページにある', () {
    expect(OnboardingPage.values.where((p) => p.step != null).length, 3);
    for (final p in OnboardingPage.values.where((p) => p.isQuestion)) {
      expect(OnboardingPage.values[p.index + 1].isResult, isTrue);
    }
  });

  test('言葉：結果を約束せず、仕組みの言葉を出さない', () {
    for (final concern in [null, ...OnboardingConcern.values]) {
      for (final page in OnboardingPage.values) {
        for (final charging in [true, false]) {
          final c = onboardingCopy(
            page,
            concern: concern,
            nightStartHour: 21,
            needsCharging: charging,
          );
          expect(
            '${c.heading}${c.note ?? ''}',
            isNot(matches('必ず|絶対|誰でも|AI|モデル|音声認識|原文')),
          );
        }
      }
    }
  });

  test('整え方の例は、本体の整え方と同じ結果になる', () {
    final raw = rambleSample.map((e) => e.$1).join();
    final shown = rambleSample.where((e) => !e.$2).map((e) => e.$1).join();
    expect(correctText(raw), shown);
  });

  test('印の窓は5つまでで、1ページごとに今の印が1つ動く', () {
    const total = 13;
    for (var i = 0; i < total; i++) {
      final w = dotWindow(i, total);
      expect(w.count, 5);
      expect(i, inInclusiveRange(w.first, w.first + 4));
    }
    expect(dotWindow(0, total).first, 0);
    expect(dotWindow(6, total).first, 4);
    expect(dotWindow(12, total).first, 8);
    expect(dotWindow(1, 3), (first: 0, count: 3));
  });

  test('一言は続けて同じにならず、3通りある', () {
    String? last;
    final seen = <String>{};
    for (var i = 0; i < 6; i++) {
      final next = nextThanks(last);
      expect(next, isNot(last));
      seen.add(last = next);
    }
    expect(seen.length, 3);
  });

  testWidgets('最後の灯りで、そのまま最初の録音が始まり、保存まで進む', (tester) async {
    usePortrait(tester);
    final state = onboardingState(
      speech: FakeSpeechService(available: true, scriptedText: '駅前でカレーを食べた。'),
    );
    await tester.pumpWidget(YorunoApp(state: state));
    await walk(tester);
    await tapKey(tester, 'onboarding-speak');
    await settle(tester);
    expect(byKey('onboarding-pages'), findsNothing);
    expect(byKey('stop-button'), findsOneWidget);
    expect(state.store.onboarding.done, isTrue);
    expect(state.store.onboarding.skippedAt, isNull);
    expect(state.store.settings.nightStartHour, 20);
    await tapKey(tester, 'stop-button');
    await settle(tester);
    await tapKey(tester, 'save-button');
    await settle(tester);
    expect(find.text('はじめての1枚が、残りました。'), findsOneWidget);
  });

  testWidgets('答えで、宣言・価値の順・最後の見出し・録音の一言が変わる', (tester) async {
    usePortrait(tester);
    const expected = {
      'writing': ('書くのが面倒なあなたに\nぴったりです', '話さない夜が、あってもいい', '今日あったことを、ひとつ'),
      'thinking': ('つい考え続けるあなたに\nぴったりです', 'とりとめなく話して、いい', 'いま頭にあることを、そのまま'),
      'unsure': ('わからないままで、大丈夫', 'とりとめなく話して、いい', '話してみて'),
    };
    for (final MapEntry(key: concern, value: want) in expected.entries) {
      final state = onboardingState();
      await tester.pumpWidget(YorunoApp(key: ValueKey(concern), state: state));
      await walk(
        tester,
        concern: concern,
        bedtime: 'varies',
        onPage: (page) async {
          if (page == OnboardingPage.match) {
            expect(find.text(want.$1), findsOneWidget);
          }
          if (page == OnboardingPage.value1) {
            expect(find.text(want.$2), findsOneWidget);
          }
        },
      );
      await tapKey(tester, 'onboarding-speak');
      await settle(tester);
      expect(find.text(want.$3), findsOneWidget);
      expect(state.store.settings.nightStartHour, 21);
      await tapKey(tester, 'cancel-button');
      await settle(tester);
    }
  });

  testWidgets('答えるまで先へ送れず、反応→余韻→次のページの順に出る', (tester) async {
    usePortrait(tester);
    await tester.pumpWidget(YorunoApp(state: onboardingState()));
    await walk(tester, until: OnboardingPage.concern);
    await tester.drag(byKey('onboarding-pages'), const Offset(-300, 0));
    await settle(tester);
    expect(find.text('寝る前、近いのはどっち？'), findsOneWidget);
    expect(find.text('次へ'), findsNothing);

    await tapKey(tester, 'onboarding-writing');
    await tester.pump(const Duration(milliseconds: 800));
    expect(find.text('教えてくれて、ありがとう。'), findsOneWidget);
    expect(find.textContaining('ぴったり'), findsNothing);
    await tester.pump(const Duration(milliseconds: 400));
    await settle(tester);
    expect(find.textContaining('ぴったり'), findsOneWidget);
  });

  testWidgets('余韻は押せば打ち切れて、連打しても1ページだけ進む', (tester) async {
    usePortrait(tester);
    await tester.pumpWidget(YorunoApp(state: onboardingState()));
    await walk(tester, until: OnboardingPage.concern);
    final at = tester.getCenter(byKey('onboarding-writing'));
    for (var i = 0; i < 4; i++) {
      await tester.tapAt(at);
      await tester.pump(const Duration(milliseconds: 40));
    }
    await settle(tester);
    expect(find.textContaining('ぴったり'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.textContaining('ぴったり'), findsOneWidget);
  });

  testWidgets('戻って選び直せて、端末の戻る操作でも1ページ戻る', (tester) async {
    usePortrait(tester);
    await tester.pumpWidget(YorunoApp(state: onboardingState()));
    await walk(tester, until: OnboardingPage.match);
    await tapKey(tester, 'onboarding-back');
    await settle(tester);
    await answer(tester, 'thinking');
    expect(find.text('つい考え続けるあなたに\nぴったりです'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('寝る前、近いのはどっち？'), findsOneWidget);
  });

  testWidgets('スキップと「あとで」は本体へ渡し、「文字で書く」は入力から始まる', (tester) async {
    usePortrait(tester);
    final skipped = onboardingState();
    await tester.pumpWidget(YorunoApp(key: const ValueKey(1), state: skipped));
    await walk(tester, until: OnboardingPage.identity);
    await tapKey(tester, 'onboarding-skip');
    await settle(tester);
    expect(byKey('record-button'), findsOneWidget);
    expect(skipped.store.onboarding.skippedAt, OnboardingPage.identity);
    expect(skipped.store.onboarding.done, isTrue);
    expect(skipped.store.sheets, isEmpty);

    final later = onboardingState();
    await tester.pumpWidget(YorunoApp(key: const ValueKey(2), state: later));
    await walk(tester);
    expect(find.text('スキップ'), findsNothing);
    await tapKey(tester, 'onboarding-skip');
    await settle(tester);
    expect(byKey('record-button'), findsOneWidget);
    expect(later.store.onboarding.skippedAt, isNull);

    await tester.pumpWidget(
      YorunoApp(key: const ValueKey(3), state: onboardingState()),
    );
    await walk(tester);
    await tapKey(tester, 'onboarding-write');
    await settle(tester);
    expect(byKey('quiet-field'), findsOneWidget);
  });

  testWidgets('触覚は答えに成功、送りに軽い段階、戻るとスキップには無し', (tester) async {
    usePortrait(tester);
    final felt = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') felt.add(call.arguments);
        return null;
      },
    );
    await tester.pumpWidget(YorunoApp(state: onboardingState()));
    await walk(tester, until: OnboardingPage.match);
    expect(felt, [
      'HapticFeedbackType.selectionClick',
      'HapticFeedbackType.successNotification',
    ]);
    felt.clear();
    await tapKey(tester, 'onboarding-back');
    await settle(tester);
    await tapKey(tester, 'onboarding-skip');
    await settle(tester);
    expect(felt, isEmpty);
  });

  testWidgets('動きを減らす設定では、絵がはじめから最後の形で出る', (tester) async {
    usePortrait(tester);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(YorunoApp(state: onboardingState()));
    await walk(tester, until: OnboardingPage.identity);
    await tapKey(tester, 'onboarding-next-identity');
    await tester.pump();
    await tapKey(tester, 'onboarding-next-value1');
    await tester.pump();
    await tapKey(tester, 'onboarding-next-value2');
    await tester.pump();
    // 言葉が書かれていく途中を見せない。
    expect(find.text('今日は駅前でカレーを食べた。帰りに、母へ電話した。'), findsOneWidget);
  });

  testWidgets('読み上げ：見出し→補足→絵→操作の順で、総数は読まない', (tester) async {
    usePortrait(tester);
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(YorunoApp(state: onboardingState()));
    await walk(tester, until: OnboardingPage.stepSpeak);
    final labels = [
      for (final node in tester.semantics.simulatedAccessibilityTraversal())
        node.label,
    ];
    int at(String part) => labels.indexWhere((l) => l.contains(part));
    expect(at('使い方の1つめ'), greaterThanOrEqualTo(0), reason: '$labels');
    expect(at('使い方の1つめ'), lessThan(at('灯りを押して')), reason: '$labels');
    expect(at('灯りを押して'), lessThan(at('紙に書かれていく')), reason: '$labels');
    expect(at('紙に書かれていく'), lessThan(at('次へ')), reason: '$labels');
    expect(labels.join(), isNot(contains('13')));
    handle.dispose();
  });

  testWidgets('紙の位置と見出しの高さは、ページを進めても動かない', (tester) async {
    usePortrait(tester);
    await tester.pumpWidget(YorunoApp(state: onboardingState()));
    await walk(tester, until: OnboardingPage.identity);
    final y = _headingY(tester, '今日を、話して、\n置いて、眠る。');
    await nextPage(tester, OnboardingPage.identity);
    expect(_headingY(tester, '話さない夜が、あってもいい'), closeTo(y, 1));
  });

  for (final scale in [1.0, 1.6, 2.0]) {
    testWidgets('320×568・文字$scale倍でも、最後まで崩れずに進める', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpWidget(YorunoApp(state: onboardingState()));
      await walk(tester);
      await tapKey(tester, 'onboarding-speak');
      await settle(tester);
      expect(byKey('stop-button'), findsOneWidget);
    });
  }

  group('保存', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('yoruno'));
    tearDown(() => dir.deleteSync(recursive: true));

    Future<JournalStore> load(Map<String, dynamic>? data) async {
      final file = File('${dir.path}/journal.json');
      if (data != null) file.writeAsStringSync(jsonEncode(data));
      final store = JournalStore(file);
      await store.load();
      return store;
    }

    test('はじめての人には出し、終えたら次から出さない', () async {
      final store = await load(null);
      expect(store.onboarding.done, isFalse);
      store.onboarding
        ..version = onboardingVersion
        ..concern = OnboardingConcern.thinking
        ..reached = OnboardingPage.start;
      await store.save();
      final again = await load(null);
      expect(again.onboarding.done, isTrue);
      expect(again.onboarding.concern, OnboardingConcern.thinking);
      expect(again.onboarding.reached, OnboardingPage.start);
    });

    test('すでに記録がある人には出さない', () async {
      expect((await load({'sheets': []})).onboarding.done, isFalse);
      final used = await load({
        'sheets': [
          {'dayKey': '2026-12-01', 'fragments': []},
        ],
      });
      expect(used.onboarding.done, isTrue);
    });
  });
}
