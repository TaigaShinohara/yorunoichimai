/// 整えた文と原文の突き合わせ。
/// 「言い淀みを抜いて句読点を打っただけ」で原文から作れる文だけが一致する。
/// 検査（AiFormatGate）と、押した文の元の言葉を光らせる表示の両方で使う。
library;

import 'text_formatter.dart';

typedef TextRange = ({int start, int end});

/// 全角の英数字と大文字は、同じ字として比べる。
String _normalize(String ch) {
  final c = ch.codeUnitAt(0);
  return (c >= 0xFF01 && c <= 0xFF5E ? String.fromCharCode(c - 0xFEE0) : ch)
      .toLowerCase();
}

/// [body] の句読点以外の字が、[raw] のどこから来たか（bodyの位置→rawの位置）。
/// 足した字・変えた字・言い淀み以外で消えた字が1つでもあれば null。
Map<int, int>? matchSource(String raw, String body) {
  List<int> words(String text) => [
    for (var i = 0; i < text.length; i++)
      if (!isPunctuation(text[i])) i,
  ];
  final from = words(raw);
  final to = words(body);
  // 言い淀みを「抜く」「残す」の両方がありうるので、行き止まりなら戻る。
  final width = to.length + 1;
  final cameFrom = <int, int>{0: -1};
  final stack = [0];
  final goal = from.length * width + to.length;
  while (stack.isNotEmpty && !cameFrom.containsKey(goal)) {
    final state = stack.removeLast();
    final i = state ~/ width;
    final j = state % width;
    if (i == from.length) continue;
    void go(int next) {
      if (cameFrom.containsKey(next)) return;
      cameFrom[next] = state;
      stack.add(next);
    }

    final filler = fillerLengthAt(raw, from[i]);
    if (filler > 0) go((i + filler) * width + j);
    if (j < to.length && _normalize(raw[from[i]]) == _normalize(body[to[j]])) {
      go((i + 1) * width + j + 1);
    }
  }
  if (!cameFrom.containsKey(goal)) return null;
  final result = <int, int>{};
  for (var state = goal; cameFrom[state]! >= 0; state = cameFrom[state]!) {
    final before = cameFrom[state]!;
    if (state % width != before % width) {
      result[to[before % width]] = from[before ~/ width];
    }
  }
  return result;
}

/// [body] の [index] 番目の文の、[raw] での範囲。分からなければ null。
TextRange? sourceRange(String raw, String body, int index) {
  final sentences = sentenceRanges(body);
  if (index < 0 || index >= sentences.length) return null;
  final sentence = sentences[index];
  final rawSentences = sentenceRanges(raw);
  final match = matchSource(raw, body);
  if (match == null) {
    // 本人が直した文や、以前の版で整えた文。
    final at = raw.indexOf(body.substring(sentence.start, sentence.end).trim());
    if (at >= 0) {
      return (start: at, end: at + body.substring(sentence.start, sentence.end).trim().length);
    }
    return null;
  }
  final own = [
    for (var i = sentence.start; i < sentence.end; i++) ?match[i],
  ];
  if (own.isEmpty) return null;
  int skipMarks(int at) {
    while (at < raw.length && isPunctuation(raw[at])) {
      at++;
    }
    return at;
  }

  // 前の文の続きから。原文にも区切りがあれば、その文の頭から。
  var start = rawSentences.lastWhere((r) => r.start <= own.first).start;
  for (var i = sentence.start - 1; i >= 0; i--) {
    final before = match[i];
    if (before == null) continue;
    final next = skipMarks(before + 1);
    if (next > start) start = next;
    break;
  }
  return (start: start, end: skipMarks(own.last + 1));
}
