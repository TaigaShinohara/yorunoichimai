import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/day_boundary.dart';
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
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            isToday ? '今日はまだ何も話していないよ。' : 'この日の1枚はまだありません。',
            textAlign: TextAlign.center,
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
