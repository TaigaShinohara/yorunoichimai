/// 整形ロジック（コンセプト v1.6 柱2）。
/// - 補正は言い淀みを落とすことと、句読点の無い文に区切りを打つことだけ。
/// - 要約は抽出型のみ（発話の文を選ぶだけ。新しい文は生成しない）。
/// - タイトルは発話の言葉からの下書き。
library;

/// 言い淀みとして落としてよい「単独節」の一覧。
/// 節全体がこの語だけのときだけ落とすので、意味のある語は消えない。
const _fillers = {
  ..._plainFillers,
  'えー',
  'あの',
  'その',
  'まあ',
  'なんか',
};

/// 前後を見なくても、ほぼ言い淀みと分かる語（長い順）。
const _plainFillers = [
  'えーっと',
  'えーと',
  'えっと',
  'ええと',
  'あのー',
  'そのー',
  'うーん',
];

/// 句読点と空白。言葉の中身には数えない。
bool isPunctuation(String ch) => _punctuation.hasMatch(ch);
final _punctuation = RegExp(r'[\s、。，．,.！？!?「」『』…]');

/// 「あの店」「そのとき」のように、後ろの言葉を指しているか。
/// 指していないと言い切れる語が続くときだけ、言い淀みとみなす。
final _afterPointer = RegExp(
  r'(それ|そし|そう|そこ|これ|ここ|でも|だから|まあ|なんか|今日|明日|昨日)',
);

/// [text] の [at] から始まる言い淀みの長さ。無ければ 0。
/// 句読点が無くても、言い淀みと言い切れるものだけを数える。
int fillerLengthAt(String text, int at) {
  bool edge(int i) => i < 0 || i >= text.length || isPunctuation(text[i]);
  for (final f in _plainFillers) {
    if (!text.startsWith(f, at)) continue;
    // 「へえーと」「えーと言った」「うーんと伸びた」は言い淀みではない。
    if (at > 0 && 'へねえすめ'.contains(text[at - 1])) return 0;
    final rest = text.substring(at + f.length);
    if (RegExp(r'^(言|思|聞|いう|いっ|と)').hasMatch(rest)) return 0;
    return f.length;
  }
  for (final f in const ['えー', 'あの', 'その', 'まあ', 'なんか']) {
    if (!text.startsWith(f, at)) continue;
    final end = at + f.length;
    if (edge(at - 1) && edge(end)) return f.length;
    final next = _afterPointer.matchAsPrefix(text, end) != null;
    final ok = switch (f) {
      'あの' || 'その' => next,
      'まあ' => text.startsWith('なんか', end),
      // 「まあなんか」のように、言い淀みが続くときだけ。
      'なんか' => at >= 2 && text.startsWith('まあ', at - 2),
      _ => false,
    };
    return ok ? f.length : 0;
  }
  return 0;
}

/// 言い淀みを落とし、句読点の無い長い文には区切りを打つ補正。
/// 言葉そのもの・語順・語尾には一切触らない（原文が正本）。
String correctText(String raw) {
  final text = raw.replaceAll(RegExp(r'[ \t]+'), ' ').trim();
  final corrected = StringBuffer();
  for (final range in sentenceRanges(text)) {
    final fixed = _correctSentence(text.substring(range.start, range.end).trim());
    // 補正後に句読点だけになった文（「。。」の2つ目の「。」や、
    // 言い淀みだけの文「えーと。」）は内容を持たないので落とす。
    final body = fixed.replaceAll(RegExp(r'[。！？!?]+$'), '').trim();
    if (body.isEmpty) continue;
    corrected.write(fixed);
    // 改行だけで分けて書いた文は、つなげずに改行を残す。
    if (text[range.end - 1] == '\n' && !isSentenceEnd(fixed[fixed.length - 1])) {
      corrected.write('\n');
    }
  }
  // 記号の重なりを整えるだけ（内容は変えない）。
  return corrected
      .toString()
      .replaceAll('、、', '、')
      .replaceAll(RegExp(r'^、'), '')
      .trim();
}

String _correctSentence(String sentence) {
  // 末尾の句読点を分離してから節を処理する。
  final match = RegExp(r'^(.*?)([。！？!?]*)$', dotAll: true).firstMatch(sentence);
  if (match == null) return sentence;
  final tail = match.group(2)!;
  final kept = <String>[];
  for (final clause in match.group(1)!.split('、')) {
    final trimmed = clause.trim();
    if (trimmed.isEmpty || _fillers.contains(trimmed)) continue;
    final rest = _dropFillers(trimmed);
    if (rest.isNotEmpty) kept.add(rest);
  }
  final body = kept.join('、');
  // 読点を打って書かれた文は、本人の区切りをそのまま使う。
  if (body.contains('、') || body.length < _longSentence) return body + tail;
  final marked = _markBreaks(body);
  return marked + (tail.isEmpty && marked.contains('。') ? '。' : tail);
}

String _dropFillers(String clause) {
  final out = StringBuffer();
  for (var i = 0; i < clause.length;) {
    final length = fillerLengthAt(clause, i);
    if (length == 0) out.write(clause[i++]);
    i += length;
  }
  return out.toString().trim();
}

/// 区切りを補うのは、この長さ以上で句読点の無い文だけ。
const _longSentence = 25;

/// 新しい文の始まりと言い切れる言葉。
const _openers = 'それから|そして|そしたら|それで|だから|しかし|その後|そのあと|次に';
const _days = '今日は|明日は|昨日は';

/// 文の終わり。「また」「まだ」「ただ」「あなた」の「た・だ」は含めない。
const _past = '(?<![まな])た|(?<![またい])だ';

/// 丁寧な動詞の終わり。前が動詞の形のときだけ（「ますだくん」「冷ました」は違う）。
const _politeVerb =
    '(?<=[いきぎしじちにびみりえけげせぜてでねべめれ見出来寝着得])(?:ます|ました|ません|ませんでした)';

/// 「〜ないでもいい」「〜するでもなく」は続きの言葉なので、
/// 「でも」の前では「ない」「る」を文の終わりとみなさない。
final _endThenOpener = RegExp(
  '(?:$_past|です|$_politeVerb|ない|る)(?=$_openers)'
  '|(?:$_past|です|$_politeVerb)(?=でも)'
  '|(?:です|$_politeVerb)(?:よね|よ|ね)(?=でも|$_openers)',
);

/// 「待ちに待った今日は」「迎えた今日は」は、日を飾る言葉。
final _endThenDay = RegExp(
  '(?:(?<!待っ|迎え)(?:$_past)|です|$_politeVerb)(?=$_days)',
);

/// 丁寧な終わり方。後ろに「が・けど・から」などが続くときは文の途中。
/// 「駅ですごく」「電話ですぐ」のような「で＋す…」も除く。
final _politeEnd = RegExp(
  '(?:です(?!ぐ|ご[いくしさす]|み[まみ]|ま[せしす]|れ|べ|き[やよら]|てき|てる|こし|ず[しみ]|ぎ|る|む)'
  '|$_politeVerb)'
  '(?!と(?![てに])|で(?!も)|も(?!う)|た[めらり]|ます|[がけかしのよねらりわなはにをっ、。]|\$)',
);

/// 文の途中の息継ぎ。
final _pause = RegExp('(けれど|けど)(?![もね、。])|て(?=それから|そして|その後|そのあと)');

String _markBreaks(String body) {
  var text = body;
  for (final end in [_endThenOpener, _endThenDay, _politeEnd]) {
    text = text.replaceAllMapped(end, (m) => '${m[0]}。');
  }
  return text.replaceAllMapped(_pause, (m) => '${m[0]}、');
}

/// 文の範囲（句読点は各文の末尾に含める。中身の無い文は除く）。
List<({int start, int end})> sentenceRanges(String text) {
  final result = <({int start, int end})>[];
  var start = 0;
  for (var i = 0; i < text.length; i++) {
    if (!isSentenceEnd(text[i]) && i != text.length - 1) continue;
    if (text.substring(start, i + 1).trim().isNotEmpty) {
      result.add((start: start, end: i + 1));
    }
    start = i + 1;
  }
  return result;
}

bool isSentenceEnd(String ch) => '。！？!?\n'.contains(ch);

/// 文に分割する。
List<String> splitSentences(String text) => [
  for (final r in sentenceRanges(text)) text.substring(r.start, r.end).trim(),
];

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

/// タイトルの下書き：最初の文から作り、20字までに収める。
/// 長いときは、言葉の途中でなく息継ぎの所で切る。
String makeTitle(String correctedText) {
  final sentences = splitSentences(correctedText);
  if (sentences.isEmpty) return '無題';
  var title = sentences.first.replaceAll(RegExp(r'[。！？!?]+$'), '');
  if (title.length > 20) {
    final next = title[20];
    title = title.substring(0, 20);
    final breaks = RegExp(r'、|けど|(?<!はじめ|初め)て(?![いるもきくしみはかなたよねっ])')
        .allMatches(title + next)
        .where((m) => m.end >= 8 && m.end <= 20);
    if (breaks.isNotEmpty) {
      title = title.substring(0, breaks.last.end).replaceAll(RegExp(r'、$'), '');
    }
  }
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
