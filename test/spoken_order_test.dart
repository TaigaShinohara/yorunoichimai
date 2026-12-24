import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yorunoichimai/data/journal.dart';
import 'package:yorunoichimai/ui/sheet_view.dart';

/// 1枚の文が、話した順に並ぶこと。
void main() {
  Future<List<PaperLine>> lines(WidgetTester tester, List<Fragment> all) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SheetView(sheet: DaySheet(dayKey: '2026-12-03', fragments: all)),
      ),
    ));
    await tester.pump();
    return tester.widgetList<PaperLine>(find.byType(PaperLine)).toList();
  }

  Fragment fragment(String id, int hour, String text, {List<int>? chosen}) =>
      Fragment(
        id: id,
        createdAt: DateTime(2026, 12, 3, hour),
        source: FragmentSource.voice,
        rawText: text,
        aiSummaryIndices: chosen,
      );

  testWidgets('気持ちや明日の話が混ざっても、話した順のまま', (tester) async {
    final shown = await lines(tester, [
      fragment('a', 21, '雨だった。会議で疲れた。でもカレーがおいしかった。'),
      fragment('b', 22, '明日は休み。本を読んだ。'),
    ]);
    expect(shown.map((l) => l.text), [
      '雨だった',
      '会議で疲れた。',
      'でもカレーがおいしかった。',
      '明日は休み。',
      '本を読んだ。',
    ]);
    for (final label in ['出来事', '気持ち', '明日へ一言']) {
      expect(find.text(label), findsNothing);
    }
  });

  testWidgets('要約に選ばれた文があっても同じ濃さで、題の文は繰り返さない', (tester) async {
    final shown = await lines(tester, [
      fragment('a', 21, '雨だった。会議で疲れた。でもカレーがおいしかった。寝る。',
          chosen: [2]),
    ]);
    expect(shown.map((l) => l.text),
        ['雨だった', '会議で疲れた。', 'でもカレーがおいしかった。', '寝る。']);
    final colors = {
      for (final line in shown)
        tester.widget<Text>(find.text(line.text)).style!.color,
    };
    expect(colors, hasLength(1));
  });
}
