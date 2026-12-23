import 'package:flutter_test/flutter_test.dart';
import 'package:yorunoichimai/core/onboarding.dart';
import 'package:yorunoichimai/main.dart';

import 'golden_test.dart' show loadBundledFont, usePortrait;
import 'onboarding_helpers.dart';

void main() {
  setUpAll(loadBundledFont);

  for (final night in [false, true]) {
    testWidgets('golden: 案内の全ページ（${night ? '夜' : '昼'}）', (tester) async {
      usePortrait(tester);
      await tester.pumpWidget(YorunoApp(state: onboardingState(night: night)));
      await walk(
        tester,
        onPage: (page) async {
          final n = '${page.index + 1}'.padLeft(2, '0');
          await expectLater(
            find.byType(YorunoApp),
            matchesGoldenFile(
              'goldens/onboarding_${night ? 'night' : 'day'}_$n.png',
            ),
          );
        },
      );
    });
  }

  for (final concern in [
    OnboardingConcern.thinking,
    OnboardingConcern.unsure,
  ]) {
    testWidgets('golden: ほかの答えの宣言（${concern.name}）', (tester) async {
      usePortrait(tester);
      await tester.pumpWidget(YorunoApp(state: onboardingState()));
      await walk(tester, concern: concern.name, until: OnboardingPage.match);
      await expectLater(
        find.byType(YorunoApp),
        matchesGoldenFile('goldens/onboarding_match_${concern.name}.png'),
      );
    });
  }
}
