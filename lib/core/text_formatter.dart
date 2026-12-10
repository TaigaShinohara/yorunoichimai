/// 整形ロジック（コンセプト v1.6 柱2）。
/// - 補正は言い淀み除去だけ。否定・数値・日付・固有名詞は変更しない。
/// - 要約は抽出型のみ（発話の文を選ぶだけ。新しい文は生成しない）。
/// - タイトルは発話の言葉からの下書き。
library;

/// 言い淀みとして落としてよい「単独節」の一覧。
/// 節全体がこの語だけのときだけ落とすので、意味のある語は消えない。
const _fillers = {
  'えーと',
  'えっと',
  'えー',
  'あのー',
  'あの',
  'そのー',
  'その',
  'うーん',
  'まあ',
  'なんか',
};

/// 安全条件：数字・日付・否定を含む節は補正対象にしない。
bool _isProtectedClause(String clause) {
  if (RegExp(r'[0-9０-９]').hasMatch(clause)) return true;
  if (clause.contains('ない') || clause.contains('ず') || clause.contains('ぬ')) {
    return true;
  }
  if (RegExp(r'(月|日|時|分|円|人|年)').hasMatch(clause)) return true;
  return false;
}

/// 言い淀み除去の補正。
/// 「、」で区切られた節が言い淀み単独の場合だけ落とす。
/// それ以外の語順・語尾・内容には一切触らない（原文が正本）。
String correctText(String raw) {
  var text = raw.replaceAll(RegExp(r'[ \t]+'), ' ').trim();
  // 文ごとに処理する（文末記号は保持）。
  // 句読点だけの文（「。。」の2つ目の「。」など）は内容を持たないので
  // ここで落とす。文単位で処理するため、補正後に文が潰れて
  // 「。。」→「。」のように2文が1文に畳まれることはない（N-02）。
  // そのため全体への '。。' 畳み込みは行わない（行うと対応表の文番号がずれる）。
  final sentences = splitSentences(text);
  final corrected = <String>[];
  for (final sentence in sentences) {
    final fixed = _correctSentence(sentence);
    // 補正後に句読点だけになった文（「。。」の2つ目の「。」や、
    // 言い淀みだけの文「えーと。」）は内容を持たないので落とす。
    final body = fixed.replaceAll(RegExp(r'[。！？!?]+$'), '').trim();
    if (body.isEmpty) continue;
    corrected.add(fixed);
  }
  text = corrected.join();
  // 記号の重なりを整えるだけ（内容は変えない）。
  text = text.replaceAll('、、', '、');
  text = text.replaceAll(RegExp(r'^、'), '');
  return text.trim();
}

String _correctSentence(String sentence) {
  // 末尾の句読点を分離してから節を処理する。
  final match = RegExp(r'^(.*?)([。！？!?]*)$', dotAll: true).firstMatch(sentence);
  if (match == null) return sentence;
  var body = match.group(1)!;
  final tail = match.group(2)!;
  final clauses = body.split('、');
  final kept = <String>[];
  for (final clause in clauses) {
    final trimmed = clause.trim();
    if (trimmed.isEmpty) continue;
    if (_fillers.contains(trimmed) && !_isProtectedClause(trimmed)) {
      continue; // 言い淀み単独の節だけ落とす
    }
    kept.add(clause);
  }
  body = kept.join('、');
  return body + tail;
}

/// 補正後の各文が、原文の何番目の文に対応するかの対応表。
/// 補正は文単位で処理され文の順序は変わらないため、原文を文ごとに補正して
/// 空にならなかった文の原文インデックスを集めれば、補正後テキストの文番号と
/// 対応づけられる（出所照合 I-01/I-07 の土台）。
List<int> correctedSentenceSourceIndices(String rawText) {
  final rawSentences = splitSentences(rawText);
  final result = <int>[];
  for (var i = 0; i < rawSentences.length; i++) {
    if (splitSentences(correctText(rawSentences[i])).isNotEmpty) {
      result.add(i);
    }
  }
  return result;
}

/// 文に分割する（句読点は各文の末尾に残す）。
List<String> splitSentences(String text) {
  final result = <String>[];
  final buffer = StringBuffer();
  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    buffer.write(ch);
    if (ch == '。' || ch == '！' || ch == '？' || ch == '!' || ch == '?' || ch == '\n') {
      final s = buffer.toString().trim();
      if (s.isNotEmpty) result.add(s);
      buffer.clear();
    }
  }
  final rest = buffer.toString().trim();
  if (rest.isNotEmpty) result.add(rest);
  return result;
}

/// 抽出型要約の1行。出所（何番目の文か）を必ず持つ。
class SummaryLine {
  const SummaryLine({required this.text, required this.sentenceIndex});
  final String text;
  final int sentenceIndex;
}

/// 抽出型要約：文を選んで最大 [maxLines] 行まで。生成はしない。
/// 選び方：最初の文は必ず入れ、残りは長い文（情報量が多い）から選ぶ。
/// 並びは元の順序を保つ。
List<SummaryLine> extractSummary(String correctedText, {int maxLines = 3}) {
  final sentences = splitSentences(correctedText);
  if (sentences.isEmpty) return const [];
  if (sentences.length <= maxLines) {
    return [
      for (var i = 0; i < sentences.length; i++)
        SummaryLine(text: sentences[i], sentenceIndex: i),
    ];
  }
  final chosen = <int>{0};
  final rest = [for (var i = 1; i < sentences.length; i++) i]
    ..sort((a, b) => sentences[b].length.compareTo(sentences[a].length));
  for (final i in rest) {
    if (chosen.length >= maxLines) break;
    chosen.add(i);
  }
  final ordered = chosen.toList()..sort();
  return [for (final i in ordered) SummaryLine(text: sentences[i], sentenceIndex: i)];
}

/// タイトルの下書き：最初の文から作り、20字程度に収める。
String makeTitle(String correctedText) {
  final sentences = splitSentences(correctedText);
  if (sentences.isEmpty) return '無題';
  var title = sentences.first.replaceAll(RegExp(r'[。！？!?]+$'), '');
  if (title.length > 20) title = title.substring(0, 20);
  return title;
}

/// 本文の欄分け（すべて発話からの抽出のみ。欄が空なら出さない）。
class TextSections {
  const TextSections({this.events = const [], this.feelings = const [], this.tomorrow = const []});
  final List<SummaryLine> events;
  final List<SummaryLine> feelings;
  final List<SummaryLine> tomorrow;

  bool get isEmpty => events.isEmpty && feelings.isEmpty && tomorrow.isEmpty;
}

const _feelingMarkers = [
  '疲れ', 'うれし', '嬉し', 'しんど', 'つら', '辛か', '楽しか', '悲し',
  '不安', 'ほっと', 'すっきり', '眠', 'だる', '重か', '軽くな',
];

/// 文を「出来事／気持ち／明日へ一言」に振り分ける（キーワードによる抽出）。
TextSections extractSections(String correctedText) {
  final sentences = splitSentences(correctedText);
  final events = <SummaryLine>[];
  final feelings = <SummaryLine>[];
  final tomorrow = <SummaryLine>[];
  for (var i = 0; i < sentences.length; i++) {
    final s = sentences[i];
    final line = SummaryLine(text: s, sentenceIndex: i);
    if (s.contains('明日')) {
      tomorrow.add(line);
    } else if (_feelingMarkers.any(s.contains)) {
      feelings.add(line);
    } else {
      events.add(line);
    }
  }
  return TextSections(events: events, feelings: feelings, tomorrow: tomorrow);
}
