import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/day_boundary.dart';
import 'kami_to_akari.dart';
import 'sheet_view.dart';

/// 今日の1枚画面。対象日のシートを2層で見せる。
class SheetScreen extends StatelessWidget {
  const SheetScreen({super.key, required this.state, required this.dayKey});

  final AppState state;
  final String dayKey;

  @override
  Widget build(BuildContext context) {
    final sheet = state.store.sheetFor(dayKey);
    if (sheet == null || sheet.fragments.isEmpty) {
      final isToday = dayKey == dayKeyFor(state.clock());
      // まだ書かれていない紙。欠けとしては見せない。
      return Padding(
        padding: const EdgeInsets.all(YorunoSpace.m),
        child: PaperCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PaperHead(date: formatPaperDate(DateTime.parse(dayKey))),
              Expanded(
                child: Center(
                  child: Text(
                    isToday ? '今日はまだ何も話していないよ。' : 'この日の1枚はまだありません。',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return SheetView(
      sheet: sheet,
      audioService: state.audio,
      audioPathFor: state.audioPathFor,
    );
  }
}
