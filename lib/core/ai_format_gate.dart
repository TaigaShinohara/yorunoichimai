/// 端末AI整形の検証ゲート（コンセプト柱2「自分の言葉が正本」の担保）。
///
/// 端末AIが返した整形文は、このゲートを通った場合だけ採用する。
/// 照合は文単位の機械チェックに留める（意味の書き換え検出まではしない）：
/// - 文の数が原文と一致すること（分けたりまとめたりした整形は採用しない）
/// - 文ごとに対応づけ、次が原文と多重集合として一致すること
///   - 数値（単位つきを含む。例：3時、2冊、500円、12月3日）
///   - 否定表現の出現回数（ない／なかった／ず／ぬ／ません 等）
///   - 固有名詞の近似としてのカタカナ連続と英字連続
/// 1つでも食い違えば整形文全体を採用せず、ルール整形へ倒す。
/// 句読点・改行・フィラー除去だけの変更は、対象語に触れないので通る。
library;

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

/// カタカナ連続（固有名詞・外来語の近似）。2文字以上を対象にする。
List<String> _katakanaRuns(String sentence) {
  return [
    for (final m in RegExp(r'[ァ-ヶ][ァ-ヶー・]+').allMatches(sentence))
      m.group(0)!,
  ];
}

/// 英字連続（固有名詞の近似）。2文字以上、大文字小文字は区別しない。
List<String> _alphaRuns(String sentence) {
  return [
    for (final m in RegExp(r'[A-Za-z]{2,}').allMatches(sentence))
      m.group(0)!.toLowerCase(),
  ];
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
    final origSentences = splitSentences(original.trim());
    final candSentences = splitSentences(cand);
    if (origSentences.isEmpty) {
      return const GateResult.reject('原文に文がない');
    }
    if (origSentences.length != candSentences.length) {
      return GateResult.reject(
        '文の数が変化（原文${origSentences.length}文→整形${candSentences.length}文）',
      );
    }
    for (var i = 0; i < origSentences.length; i++) {
      final o = origSentences[i];
      final c = candSentences[i];
      if (!_sameMultiset(_numberTokens(o), _numberTokens(c))) {
        return GateResult.reject('${i + 1}文目の数値が原文と不一致');
      }
      if (_negationCount(o) != _negationCount(c)) {
        return GateResult.reject('${i + 1}文目の否定表現が原文と不一致');
      }
      if (!_sameMultiset(_katakanaRuns(o), _katakanaRuns(c))) {
        return GateResult.reject('${i + 1}文目のカタカナ語が原文と不一致');
      }
      if (!_sameMultiset(_alphaRuns(o), _alphaRuns(c))) {
        return GateResult.reject('${i + 1}文目の英字語が原文と不一致');
      }
    }
    return const GateResult.ok();
  }
}
