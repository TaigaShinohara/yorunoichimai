import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/day_boundary.dart';
import '../data/journal.dart';
import 'kami_to_akari.dart';
import 'settings_screen.dart';
import 'sheet_view.dart';

/// 振り返り画面。記録のある日だけを並べる（未記録日は何も出さない）。
/// 週の要約は、本人が開いたときだけ表示する。設定への入口は末尾に1つだけ置く。
class ReviewScreen extends StatefulWidget {
  const ReviewScreen({
    super.key,
    required this.sheets,
    required this.now,
    this.state,
  });

  final List<DaySheet> sheets;
  final DateTime now;

  /// 設定と声の再生に使うアプリ状態。無い場合は設定への入口を出さない。
  final AppState? state;

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  bool _weekOpen = false;

  /// カレンダーの表示月（今月からの月数オフセット。U3-09）。
  int _monthOffset = 0;

  List<DaySheet> get _recorded =>
      widget.sheets.where((s) => s.fragments.isNotEmpty).toList();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final recorded = _recorded;
    return ListView(
      padding: const EdgeInsets.fromLTRB(
          YorunoSpace.l, YorunoSpace.m, YorunoSpace.l, YorunoSpace.l),
      children: [
        if (recorded.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 96),
            child: Text(
              'まだ記録はありません。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge,
            ),
          )
        else ...[
          _calendar(context),
          const SizedBox(height: YorunoSpace.m),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('week-summary-button'),
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: () => setState(() => _weekOpen = !_weekOpen),
              icon: Icon(_weekOpen ? Icons.expand_less : Icons.expand_more),
              label: const Text('今週のまとめ'),
            ),
          ),
          if (_weekOpen) _weekSummary(context),
          for (final sheet in recorded)
            PaperRow(
              key: ValueKey('review-${sheet.dayKey}'),
              onTap: () => _openSheet(context, sheet),
              leading: Text(
                sheet.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: handStyle(context, size: 18),
              ),
              trailing: Text(
                _shortDate(sheet.dayDate),
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: quietInk(context)),
              ),
            ),
        ],
        // 設定は末尾から別の画面で開く。毎日見る画面には広げない。
        if (widget.state != null) ...[
          const SizedBox(height: YorunoSpace.l),
          Center(
            child: TextButton.icon(
              key: const ValueKey('open-settings'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => SettingsScreen(state: widget.state!),
                ),
              ),
              icon: const Icon(Icons.settings_outlined),
              label: const Text('設定'),
            ),
          ),
        ],
      ],
    );
  }

  String _shortDate(DateTime d) =>
      '${d.month}/${d.day} ${'月火水木金土日'[d.weekday - 1]}';

  void _openSheet(BuildContext context, DaySheet sheet) {
    final state = widget.state;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PaperPage(
          // タイトルは生の日付文字列でなく、年まで入れた日付にする（M-12）。
          title: formatSheetDateLabel(sheet.dayDate),
          child: SheetView(
            sheet: sheet,
            audioService: state?.audio,
            audioPathFor: state?.audioPathFor,
          ),
        ),
      ),
    );
  }

  /// 月カレンダー。印が付くのは記録のある日だけ。
  /// 未記録日はただの日付として並び、欠落として見せない（I-10）。
  /// 月は前後に移動できる（U3-09。未来の月へは進めない）。
  Widget _calendar(BuildContext context) {
    final theme = Theme.of(context);
    final nowDay = journalDayFor(widget.now);
    final base = DateTime(nowDay.year, nowDay.month + _monthOffset, 1);
    final first = DateTime(base.year, base.month, 1);
    final daysInMonth = DateTime(base.year, base.month + 1, 0).day;
    final offset = first.weekday - 1; // 月曜始まり
    final recordedByKey = {for (final s in _recorded) s.dayKey: s};
    final cells = <Widget>[];
    for (var i = 0; i < offset; i++) {
      cells.add(const SizedBox.shrink());
    }
    for (var d = 1; d <= daysInMonth; d++) {
      final key = dayKeyOf(DateTime(base.year, base.month, d, 12));
      final sheet = recordedByKey[key];
      if (sheet == null) {
        cells.add(FittedBox(
          fit: BoxFit.scaleDown,
          child: Text('$d',
              style: theme.textTheme.bodyLarge?.copyWith(color: quietInk(context))),
        ));
      } else {
        // 記録のある日だけ、小さな紙とハンコの印が付く。
        // 未記録日はただの日付として並び、欠落として見せない（I-10）。
        cells.add(Padding(
          padding: const EdgeInsets.all(2),
          child: Material(
            color: theme.colorScheme.surface,
            shape: RoundedRectangleBorder(
              borderRadius: yorunoRadius,
              side: BorderSide(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.14),
              ),
            ),
            child: InkWell(
              key: ValueKey('calendar-$key'),
              borderRadius: yorunoRadius,
              onTap: () => _openSheet(context, sheet),
              child: Semantics(
                button: true,
                label: '${base.month}月$d日の1枚',
                excludeSemantics: true,
                // 小さな画面で文字を大きくしても、升目に収める。
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                  children: [
                    Text(
                      '$d',
                      style: theme.textTheme.bodyLarge
                          ?.copyWith(fontWeight: FontWeight.bold, height: 1.2),
                    ),
                    const SizedBox(height: 2),
                    Container(
                      key: ValueKey('seal-$key'),
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primary,
                        borderRadius: BorderRadius.circular(1),
                      ),
                    ),
                  ],
                ),
                ),
              ),
            ),
          ),
        ));
      }
    }
    const weekdays = ['月', '火', '水', '木', '金', '土', '日'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${base.year}年${base.month}月',
                style: theme.textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
            ),
            IconButton(
              key: const ValueKey('calendar-prev'),
              tooltip: '前の月',
              icon: const Icon(Icons.chevron_left),
              onPressed: () => setState(() => _monthOffset--),
            ),
            IconButton(
              key: const ValueKey('calendar-next'),
              tooltip: '次の月',
              icon: const Icon(Icons.chevron_right),
              onPressed: _monthOffset >= 0
                  ? null
                  : () => setState(() => _monthOffset++),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            for (final w in weekdays)
              Expanded(
                child: Center(
                  child: Text(w,
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: quietInk(context))),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        GridView.count(
          crossAxisCount: 7,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          children: cells,
        ),
      ],
    );
  }

  /// この7日の題と要約。一覧より一段くわしく、本人が開いたときだけ出す。
  Widget _weekSummary(BuildContext context) {
    final theme = Theme.of(context);
    final today = journalDayFor(widget.now);
    final weekSheets = _recorded.where((s) {
      final diff = today.difference(s.dayDate).inDays;
      return diff >= 0 && diff < 7;
    }).toList();
    return Padding(
      key: const ValueKey('week-summary'),
      padding: const EdgeInsets.only(bottom: YorunoSpace.l),
      child: PaperCard(
        padding: const EdgeInsets.all(YorunoSpace.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (weekSheets.isEmpty)
              Text('今週の記録はまだありません。', style: theme.textTheme.bodyLarge),
            for (final (i, sheet) in weekSheets.indexed) ...[
              if (i > 0) const SizedBox(height: YorunoSpace.m),
              Text(
                _shortDate(sheet.dayDate),
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: quietInk(context)),
              ),
              Text(
                [
                  sheet.title,
                  for (final l in sheetWords(sheet).rest)
                    l.text.replaceAll(RegExp(r'。$'), ''),
                ].join('。'),
                style: handStyle(context, size: 18),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
