import 'package:flutter/material.dart';

import '../core/text_formatter.dart';
import '../data/journal.dart';
import '../services/audio_service.dart';
import 'kami_to_akari.dart';

/// 「1枚」の日付表記（例：2026年12月3日（木））。
/// SheetView の表と、振り返りから開く詳細の AppBar で同じ表記を使う（M-12）。
String formatSheetDateLabel(DateTime d) {
  const weekdays = ['月', '火', '水', '木', '金', '土', '日'];
  return '${d.year}年${d.month}月${d.day}日（${weekdays[d.weekday - 1]}）';
}

/// 「1枚」の表示。紙のカードとして見せる。
/// 表＝要約層（最初に見える面）、裏＝原文層。「めくる」導線で行き来する。
/// 要約・本文の行をタップすると、裏へめくって材料になった原文の文へ飛んで光らせる（出所照合）。
/// 原文層には、整形も編集もされていない原文（rawText）そのものを出す（I-01）。
class SheetView extends StatefulWidget {
  const SheetView({super.key, required this.sheet, this.audioService, this.audioPathFor});

  final DaySheet sheet;

  /// 音声の再生に使うサービス（U3-06）。無い場合は再生ボタンを出さない。
  final AudioService? audioService;

  /// 音声ファイル名→絶対パスの解決。無い場合は再生ボタンを出さない。
  final String? Function(String fileName)? audioPathFor;

  @override
  State<SheetView> createState() => _SheetViewState();
}

class _SheetViewState extends State<SheetView> {
  final _frontScrollController = ScrollController();
  final _backScrollController = ScrollController();
  final _fragmentKeys = <String, GlobalKey>{};
  String? _highlightFragmentId;

  /// ハイライトする原文の文番号。null のときは断片全体を光らせる
  /// （編集後の文で原文と1対1に対応づけられない場合）。
  int? _highlightRawSentence;

  /// 表（要約層）が見えている間は false。裏（原文層）で true。
  bool _showOriginal = false;

  /// 再生中の音声ファイル名（U3-06）。
  String? _playingFileName;

  @override
  void initState() {
    super.initState();
    widget.audioService?.onPlaybackEnded = () {
      if (!mounted) return;
      setState(() => _playingFileName = null);
    };
  }

  @override
  void dispose() {
    _frontScrollController.dispose();
    _backScrollController.dispose();
    super.dispose();
  }

  Future<void> _togglePlayback(String fileName) async {
    final audio = widget.audioService;
    final path = widget.audioPathFor?.call(fileName);
    if (audio == null || path == null) return;
    if (_playingFileName == fileName) {
      await audio.stopPlayback();
      if (!mounted) return;
      setState(() => _playingFileName = null);
      return;
    }
    await audio.play(path);
    if (!mounted) return;
    setState(() => _playingFileName = fileName);
  }

  Fragment? _fragmentById(String id) {
    for (final f in widget.sheet.fragments) {
      if (f.id == id) return f;
    }
    return null;
  }

  /// 本文（bodyText）の文番号から、原文（rawText）の文番号へ対応づける。
  /// 対応づけられない場合は null（断片全体をハイライト）。
  int? _rawSentenceIndex(Fragment fragment, int bodySentenceIndex) {
    final rawSentences = splitSentences(fragment.rawText);
    if (fragment.editedText == null && fragment.aiFormattedText != null) {
      // AI整形文は恒等対応（U3-03）：検証ゲートが「文の数＝原文と一致＋
      // 文ごとの照合」を採用条件にしているため、AI文 i は原文 i に対応する。
      // ルール補正の対応表（言い淀みだけの文を落とす）で引くとずれる。
      if (bodySentenceIndex < 0 || bodySentenceIndex >= rawSentences.length) {
        return null;
      }
      return bodySentenceIndex;
    }
    if (fragment.editedText == null) {
      // 未編集なら本文＝補正文。補正は文単位なので対応表で引ける。
      final mapping = correctedSentenceSourceIndices(fragment.rawText);
      if (bodySentenceIndex < 0 || bodySentenceIndex >= mapping.length) {
        return null;
      }
      return mapping[bodySentenceIndex];
    }
    // 編集後の文は、原文に同じ文があればそこへ、なければ断片全体へ。
    final bodySentences = splitSentences(fragment.bodyText);
    if (bodySentenceIndex < 0 || bodySentenceIndex >= bodySentences.length) {
      return null;
    }
    final idx = rawSentences.indexOf(bodySentences[bodySentenceIndex]);
    return idx >= 0 ? idx : null;
  }

  void _jumpToSource(String fragmentId, int bodySentenceIndex) {
    final fragment = _fragmentById(fragmentId);
    if (fragment == null) return;
    setState(() {
      _highlightFragmentId = fragmentId;
      _highlightRawSentence = _rawSentenceIndex(fragment, bodySentenceIndex);
      // 表から呼んだ場合は裏へめくってから飛ぶ。
      _showOriginal = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final key = _fragmentKeys[fragmentId];
      final ctx = key?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          // 動きを減らす設定のときは即時に飛ぶ（M-07）。
          duration: MediaQuery.of(context).disableAnimations
              ? Duration.zero
              : const Duration(milliseconds: 350),
          alignment: 0.25,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      child: PaperCard(
        child: AnimatedSwitcher(
          // 動きを減らす設定のときはめくりも即時切替にする（M-07）。
          duration: MediaQuery.of(context).disableAnimations
              ? Duration.zero
              : const Duration(milliseconds: 300),
          // めくる感覚：少し横から滑り込みながら切り替わる。
          transitionBuilder: (child, animation) => SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0.08, 0),
              end: Offset.zero,
            ).animate(animation),
            child: FadeTransition(opacity: animation, child: child),
          ),
          child: _showOriginal ? _buildOriginalSide(context) : _buildFrontSide(context),
        ),
      ),
    );
  }

  /// 表：要約層。日付は朱、要約・本文が紙の上に並ぶ。
  Widget _buildFrontSide(BuildContext context) {
    final sheet = widget.sheet;
    final theme = Theme.of(context);
    final summary = sheet.summaryLines();
    final vermilion = theme.colorScheme.primary;
    return ListView(
      key: const ValueKey('sheet-front'),
      controller: _frontScrollController,
      children: [
        Text(
          _dateLabel(sheet.dayDate),
          style: theme.textTheme.titleSmall
              ?.copyWith(color: vermilion, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        Text(sheet.title,
            style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
        if (sheet.contextChips.isNotEmpty) ...[
          const SizedBox(height: 12),
          // 出典はチップと同格にせず、小さな注記へ弱める（M-04）。
          ContextChips(chips: sheet.contextChips),
          // 対象日（取得した時刻）を小さく添える（U3-12：柱3の成立条件）。
          if (sheet.chipsFetchedAt != null) ...[
            const SizedBox(height: 4),
            Text(
              '${sheet.chipsFetchedAt!.month}/${sheet.chipsFetchedAt!.day} '
              '${sheet.chipsFetchedAt!.hour.toString().padLeft(2, '0')}:'
              '${sheet.chipsFetchedAt!.minute.toString().padLeft(2, '0')}ごろの様子',
              key: const ValueKey('chips-fetched-at'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.75),
              ),
            ),
          ],
        ],
        // 音声だけの記録（認識は失敗したが声は残った夜。U3-06）。
        if (summary.isEmpty && sheet.fragments.any((f) => f.isAudioOnly)) ...[
          const SizedBox(height: 16),
          Text(
            '声だけの記録です。原文をめくると、声を聞けます。',
            key: const ValueKey('audio-only-note'),
            style: theme.textTheme.bodyMedium,
          ),
        ],
        const SizedBox(height: 16),
        // 要約層。出所タップは柱2の核の操作なので、行の高さは48dpを確保する（M-05）。
        for (final line in summary)
          InkWell(
            key: ValueKey('summary-${line.fragmentId}-${line.sentenceIndex}'),
            onTap: () => _jumpToSource(line.fragmentId, line.sentenceIndex),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(Icons.circle, size: 8, color: vermilion),
                  const SizedBox(width: 10),
                  Expanded(child: Text(line.text, style: theme.textTheme.bodyLarge)),
                ],
              ),
            ),
          ),
        // 本文（出来事／気持ち／明日へ一言）。行タップで原文へ飛べる（I-06/I-07）。
        ..._sectionWidgets(context),
        const SizedBox(height: 20),
        const Divider(),
        // めくる導線：原文層へ。
        TextButton.icon(
          key: const ValueKey('flip-to-original'),
          onPressed: () => setState(() => _showOriginal = true),
          icon: Icon(Icons.menu_book_outlined, color: vermilion),
          label: Text(
            '原文をめくる',
            style: TextStyle(color: vermilion, fontWeight: FontWeight.bold),
          ),
        ),
        Center(
          child: Text(
            // 案内は発見可能性のために残すが、短く弱める（M-13）。
            '行を押すと、原文の文が光ります。',
            style: theme.textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
  }

  /// 裏：原文層。話した言葉そのものが正本。
  Widget _buildOriginalSide(BuildContext context) {
    final sheet = widget.sheet;
    final theme = Theme.of(context);
    final vermilion = theme.colorScheme.primary;
    return ListView(
      key: const ValueKey('sheet-back'),
      controller: _backScrollController,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('原文',
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
            TextButton.icon(
              key: const ValueKey('flip-to-summary'),
              onPressed: () => setState(() => _showOriginal = false),
              icon: Icon(Icons.undo_outlined, color: vermilion),
              label: Text('要約に戻る', style: TextStyle(color: vermilion)),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          '話した言葉そのものが正本です。要約・本文の行を押すと、ここで材料になった文が光ります。',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        // 原文層（rawText そのまま）
        for (final fragment in sheet.fragments) _fragmentBlock(context, fragment),
      ],
    );
  }

  /// 断片ごとに欄分けし、欄（出来事→気持ち→明日へ一言）の順に並べる。
  List<Widget> _sectionWidgets(BuildContext context) {
    final events = <SheetSummaryLine>[];
    final feelings = <SheetSummaryLine>[];
    final tomorrow = <SheetSummaryLine>[];
    for (final f in widget.sheet.fragments) {
      final sections = extractSections(f.bodyText);
      SheetSummaryLine conv(SummaryLine l) => SheetSummaryLine(
            text: l.text,
            fragmentId: f.id,
            sentenceIndex: l.sentenceIndex,
          );
      events.addAll(sections.events.map(conv));
      feelings.addAll(sections.feelings.map(conv));
      tomorrow.addAll(sections.tomorrow.map(conv));
    }
    if (events.isEmpty && feelings.isEmpty && tomorrow.isEmpty) {
      return const [];
    }
    return [
      const SizedBox(height: 12),
      _section(context, '出来事', events),
      _section(context, '気持ち', feelings),
      _section(context, '明日へ一言', tomorrow),
    ];
  }

  Widget _section(BuildContext context, String label, List<SheetSummaryLine> lines) {
    if (lines.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary)),
          for (final line in lines)
            InkWell(
              key: ValueKey('section-$label-${line.fragmentId}-${line.sentenceIndex}'),
              onTap: () => _jumpToSource(line.fragmentId, line.sentenceIndex),
              // 本文行も出所タップの対象。タップ領域は48dpを確保する（M-05）。
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(line.text, style: theme.textTheme.bodyMedium),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _fragmentBlock(BuildContext context, Fragment fragment) {
    final key = _fragmentKeys.putIfAbsent(fragment.id, () => GlobalKey());
    final theme = Theme.of(context);
    // 原文層は rawText（認識・入力そのまま）を表示する（I-01）。
    final sentences = splitSentences(fragment.rawText);
    final isTargetFragment = fragment.id == _highlightFragmentId;
    final time =
        '${fragment.createdAt.hour.toString().padLeft(2, '0')}:${fragment.createdAt.minute.toString().padLeft(2, '0')}';
    final spans = <TextSpan>[];
    for (var i = 0; i < sentences.length; i++) {
      final highlighted = isTargetFragment &&
          (_highlightRawSentence == null || i == _highlightRawSentence);
      spans.add(TextSpan(
        text: sentences[i],
        style: TextStyle(
          // 光るのは灯りの橙。原文の文が灯った印になる。
          backgroundColor: highlighted
              ? YorunoColors.lanternLight.withValues(alpha: 0.45)
              : null,
          fontWeight: highlighted ? FontWeight.bold : null,
        ),
      ));
    }
    final night = theme.brightness == Brightness.dark;
    return Container(
      key: key,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: night ? YorunoColors.fragmentNight : YorunoColors.fragmentDay,
        borderRadius: BorderRadius.circular(4),
        border: isTargetFragment && _highlightRawSentence == null
            ? Border.all(color: theme.colorScheme.primary, width: 2)
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$time ・ ${fragment.source == FragmentSource.voice ? '声' : '静かモード'}',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 6),
          if (spans.isNotEmpty)
            Text.rich(TextSpan(children: spans), style: theme.textTheme.bodyMedium),
          // 音声が残っている断片は、ここで聞ける（U3-06：再生／停止だけ）。
          if (fragment.audioFileName != null &&
              widget.audioService != null &&
              widget.audioPathFor != null) ...[
            if (spans.isNotEmpty) const SizedBox(height: 8),
            Row(
              children: [
                IconButton(
                  key: ValueKey('audio-play-${fragment.id}'),
                  onPressed: () => _togglePlayback(fragment.audioFileName!),
                  icon: Icon(
                    _playingFileName == fragment.audioFileName
                        ? Icons.stop_circle_outlined
                        : Icons.play_circle_outline,
                    color: theme.colorScheme.primary,
                  ),
                ),
                Text(
                  _playingFileName == fragment.audioFileName ? '再生中…' : '声を聞く',
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  String _dateLabel(DateTime d) => formatSheetDateLabel(d);
}
