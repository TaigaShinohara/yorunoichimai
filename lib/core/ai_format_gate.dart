/// 端末AI整形の検証ゲート（コンセプト柱2「自分の言葉が正本」の担保）。
///
/// 端末AIが返した文は、原文から次の2つだけで作れる場合に限って採用する：
/// - 言い淀みを抜く
/// - 句読点と改行を整える（句点の無い文を分けるのも含む）
/// 足した言葉・言い換え・消えた言葉が1字でもあれば、全体を採用せず
/// ルール整形へ倒す。原文にあった文の区切りも消させない。
library;

import 'source_match.dart';
import 'text_formatter.dart';

class GateResult {
  const GateResult.ok() : ok = true, reason = null;
  const GateResult.reject(this.reason) : ok = false;

  final bool ok;

  /// 不採用の理由（診断記録用。画面には出さない）。
  final String? reason;
}

/// 全角数字を半角へ寄せる（「３時」と「3時」を同じ数値として比べるため）。
String _normalizeDigits(String s) => s.replaceAllMapped(
      RegExp(r'[０-９]'),
      (m) => String.fromCharCode(m.group(0)!.codeUnitAt(0) - 0xFEE0),
    );

/// 数値トークン（数字＋任意の単位）を出現順に取り出す。
List<String> _numberTokens(String sentence) {
  final normalized = _normalizeDigits(sentence);
  final pattern = RegExp(
    r'[0-9]+(?:[.,][0-9]+)?\s*'
    r'(?:円|％|%|時|分|秒|月|日|年|人|回|本|冊|個|歳|才|件|台|杯|キロ|メートル|グラム|kg|km|cm|mm|g|m)?',
  );
  return [
    for (final m in pattern.allMatches(normalized)) m.group(0)!.replaceAll(' ', ''),
  ];
}

/// 否定表現の出現回数。
int _negationCount(String sentence) {
  return RegExp(r'(ない|なかった|なく|なけれ|ず|ぬ|ません|じゃない|ではない)')
      .allMatches(sentence)
      .length;
}

bool _sameMultiset(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  final counts = <String, int>{};
  for (final v in a) {
    counts[v] = (counts[v] ?? 0) + 1;
  }
  for (final v in b) {
    final c = counts[v];
    if (c == null || c == 0) return false;
    counts[v] = c - 1;
  }
  return true;
}

/// 「！」「？」の並び。足されると、言い方や意味が変わる。
String _tones(String text) => text
    .replaceAll('!', '！')
    .replaceAll('?', '？')
    .replaceAll(RegExp(r'[^！？]'), '');

/// 検証ゲート本体。
class AiFormatGate {
  static GateResult check({
    required String original,
    required String candidate,
  }) {
    final cand = candidate.trim();
    if (cand.isEmpty) {
      return const GateResult.reject('整形結果が空');
    }
    final origSentences = sentenceRanges(original);
    if (origSentences.isEmpty) {
      return const GateResult.reject('原文に文がない');
    }
    if (!_sameMultiset(_numberTokens(original), _numberTokens(cand))) {
      return const GateResult.reject('数値が原文と不一致');
    }
    if (_negationCount(original) != _negationCount(cand)) {
      return const GateResult.reject('否定表現が原文と不一致');
    }
    final match = matchSource(original, cand);
    if (match == null) {
      return const GateResult.reject('原文にない言葉、または消えた言葉がある');
    }
    if (_tones(original) != _tones(cand)) {
      return const GateResult.reject('「！」「？」が原文と不一致');
    }
    // 原文の文の区切りは、整えた文でも区切りのまま残っていること。
    final kept = match.keys.toList()..sort();
    for (var k = 1; k < kept.length; k++) {
      final before = match[kept[k - 1]]!;
      final after = match[kept[k]]!;
      final split = origSentences.any((r) => r.end > before && r.end <= after);
      final gap = cand.substring(kept[k - 1] + 1, kept[k]);
      if (split && !gap.split('').any(isSentenceEnd)) {
        return const GateResult.reject('原文の文の区切りが消えた');
      }
    }
    return const GateResult.ok();
  }
}
