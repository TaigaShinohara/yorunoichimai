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

/// 紙の頭に書く日付（例：12月3日（木））。
String formatPaperDate(DateTime d) => formatSheetDateLabel(d).split('年').last;

/// 1枚の題と、その下に並べる要約の行。
/// 題は最初の一文から作るため、要約にも同じ文があると2回並んでしまう。
/// 同じ文なら題に一本化し、[source] に出所を持たせる。
({String title, SheetSummaryLine? source, List<SheetSummaryLine> rest})
    sheetWords(DaySheet sheet) {
  final lines = sheet.summaryLines();
  final title = sheet.title;
  final same = lines.indexWhere(
    (l) => l.text.replaceAll(RegExp(r'[。！？!?]+$'), '') == title,
  );
  return (
    title: title,
    source: same < 0 ? null : lines[same],
    rest: [
      for (var i = 0; i < lines.length; i++)
        if (i != same) lines[i],
    ],
  );
}

/// 紙に残る自分の言葉：題と要約。確認画面と「今日の1枚」で同じものを使う。
/// [onTapLine] を渡すと、押した文の出所へ飛べる。
class SheetWords extends StatelessWidget {
  const SheetWords({super.key, required this.sheet, this.onTapLine});

  final DaySheet sheet;
  final void Function(SheetSummaryLine line)? onTapLine;

  @override
  Widget build(BuildContext context) {
    final words = sheetWords(sheet);
    final source = words.source;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (source == null)
          Text(words.title, style: handStyle(context, size: 28))
        else
          PaperLine(
            key: ValueKey('summary-${source.fragmentId}-${source.sentenceIndex}'),
            text: words.title,
            size: 28,
            onTap: onTapLine == null ? null : () => onTapLine!(source),
          ),
        if (words.rest.isNotEmpty) const SizedBox(height: YorunoSpace.s),
        for (final line in words.rest)
          PaperLine(
            key: ValueKey('summary-${line.fragmentId}-${line.sentenceIndex}'),
            text: line.text,
            onTap: onTapLine == null ? null : () => onTapLine!(line),
          ),
      ],
    );
  }
}

/// 紙の上の一文。押せる行として48dpの高さを確保する（M-05）。
class PaperLine extends StatelessWidget {
  const PaperLine({super.key, required this.text, this.size = 20, this.onTap});

  final String text;
  final double size;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: yorunoRadius,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Align(
          alignment: Alignment.centerLeft,
          heightFactor: 1,
          child: Text(text, style: handStyle(context, size: size)),
        ),
      ),
    );
  }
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
      padding: const EdgeInsets.all(YorunoSpace.m),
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

  /// 表：要約層。題・要約・欄が、自分の言葉として紙に並ぶ。
  Widget _buildFrontSide(BuildContext context) {
    final sheet = widget.sheet;
    final audioOnly =
        sheet.summaryLines().isEmpty && sheet.fragments.any((f) => f.isAudioOnly);
    return Column(
      key: const ValueKey('sheet-front'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 書き終えた1枚の印は、右上に小さく押す。
        PaperHead(
          date: formatPaperDate(sheet.dayDate),
          trailing: const Hanko(size: 36),
        ),
        const SizedBox(height: YorunoSpace.m),
        Expanded(
          child: ListView(
            controller: _frontScrollController,
            children: [
              // 出所タップは柱2の核の操作（M-05）。
              SheetWords(
                sheet: sheet,
                onTapLine: (l) => _jumpToSource(l.fragmentId, l.sentenceIndex),
              ),
              ..._sectionWidgets(context),
              // 声だけの記録（認識は失敗したが声は残った夜。U3-06）。
              if (audioOnly) ...[
                const SizedBox(height: YorunoSpace.m),
                Text(
                  '「話したまま」で声を聞けます。',
                  key: const ValueKey('audio-only-note'),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ],
              if (sheet.contextChips.isNotEmpty) ...[
                const SizedBox(height: YorunoSpace.l),
                // 出典はチップと同格にせず、小さな注記へ弱める（M-04）。
                // 取得した時刻も添える（U3-12：柱3の成立条件）。
                ContextChips(
                  chips: sheet.contextChips,
                  fetchedAt: sheet.chipsFetchedAt,
                ),
              ],
              const SizedBox(height: YorunoSpace.m),
            ],
          ),
        ),
        // めくる導線：原文層へ。
        TextButton.icon(
          key: const ValueKey('flip-to-original'),
          onPressed: () => setState(() {
            _highlightFragmentId = null;
            _showOriginal = true;
          }),
          icon: const Icon(Icons.article_outlined),
          label: Text(audioOnly ? '話したままを聞く' : '話したままを読む'),
        ),
      ],
    );
  }

  /// 裏：原文層。話した言葉そのもの。
  Widget _buildOriginalSide(BuildContext context) {
    final sheet = widget.sheet;
    final theme = Theme.of(context);
    return Column(
      key: const ValueKey('sheet-back'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PaperHead(date: formatPaperDate(sheet.dayDate)),
        const SizedBox(height: YorunoSpace.m),
        Expanded(
          child: ListView(
            controller: _backScrollController,
            children: [
              Text(
                '話したまま',
                style: theme.textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: YorunoSpace.s),
              Text(
                '1枚の文を押すと、元の言葉がここで光ります。',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: quietInk(context)),
              ),
              const SizedBox(height: YorunoSpace.m),
              // 原文層（rawText そのまま）
              for (final fragment in sheet.fragments)
                _fragmentBlock(context, fragment),
            ],
          ),
        ),
        TextButton.icon(
          key: const ValueKey('flip-to-summary'),
          onPressed: () => setState(() => _showOriginal = false),
          icon: const Icon(Icons.undo_outlined),
          label: const Text('1枚に戻る'),
        ),
      ],
    );
  }

  /// 断片ごとに欄分けし、欄（出来事→気持ち→明日へ一言）の順に並べる。
  /// 題と要約にもう出ている文は繰り返さない。
  List<Widget> _sectionWidgets(BuildContext context) {
    final shown = {
      for (final l in widget.sheet.summaryLines()) (l.fragmentId, l.sentenceIndex),
    };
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
      Iterable<SheetSummaryLine> fresh(List<SummaryLine> lines) =>
          lines.map(conv).where((l) => !shown.contains((l.fragmentId, l.sentenceIndex)));
      events.addAll(fresh(sections.events));
      feelings.addAll(fresh(sections.feelings));
      tomorrow.addAll(fresh(sections.tomorrow));
    }
    if (events.isEmpty && feelings.isEmpty && tomorrow.isEmpty) {
      return const [];
    }
    return [
      _section(context, '出来事', events),
      _section(context, '気持ち', feelings),
      _section(context, '明日へ一言', tomorrow),
    ];
  }

  Widget _section(BuildContext context, String label, List<SheetSummaryLine> lines) {
    if (lines.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: YorunoSpace.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(color: quietInk(context)),
          ),
          for (final line in lines)
            PaperLine(
              key: ValueKey('section-$label-${line.fragmentId}-${line.sentenceIndex}'),
              text: line.text,
              onTap: () => _jumpToSource(line.fragmentId, line.sentenceIndex),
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
        ),
      ));
    }
    final night = theme.brightness == Brightness.dark;
    return Container(
      key: key,
      margin: const EdgeInsets.only(bottom: YorunoSpace.m),
      padding: const EdgeInsets.all(YorunoSpace.m),
      decoration: BoxDecoration(
        color: night ? YorunoColors.fragmentNight : YorunoColors.fragmentDay,
        borderRadius: yorunoRadius,
        border: isTargetFragment && _highlightRawSentence == null
            ? Border.all(color: YorunoColors.lanternDeep, width: 2)
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$time ・ ${fragment.source == FragmentSource.voice ? '声' : '文字'}',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: YorunoSpace.s),
          if (spans.isNotEmpty)
            Text.rich(TextSpan(children: spans), style: handStyle(context, size: 18)),
          // 音声が残っている断片は、ここで聞ける（U3-06：再生／停止だけ）。
          if (fragment.audioFileName != null &&
              widget.audioService != null &&
              widget.audioPathFor != null) ...[
            if (spans.isNotEmpty) const SizedBox(height: 8),
            TextButton.icon(
              key: ValueKey('audio-play-${fragment.id}'),
              onPressed: () => _togglePlayback(fragment.audioFileName!),
              icon: Icon(
                _playingFileName == fragment.audioFileName
                    ? Icons.stop_circle_outlined
                    : Icons.play_circle_outline,
              ),
              label: Text(
                _playingFileName == fragment.audioFileName ? '止める' : '声を聞く',
              ),
            ),
          ],
        ],
      ),
    );
  }
}
