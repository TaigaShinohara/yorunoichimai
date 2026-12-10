/// 音声認識の結果を「確定セグメントの積み上げ」として保持するバッファ。
///
/// speech_to_text は1回の listen セッションの中で途中結果→最終結果を返すが、
/// エンジンが自動停止して再 listen すると結果は新しいセッション分だけになり、
/// 前の文は呼び出し側が保持していないと消えてしまう（v0.1.6 までの実装は
/// 最新の recognizedWords をそのまま保持していたため、前の文が消える／
/// セッション末尾で録音ごと終わる、という取りこぼしがあった）。
///
/// このバッファは finalResult が届いた文を確定済みとして積み上げ、
/// 表示・保存対象を「確定済み＋現在の途中結果」にする。
/// エンジンによっては再送（同じ文がもう一度届く）や累積再送
/// （前セグメントを含む全文が届く）があるため、その重複もここで吸収する。
class TranscriptBuffer {
  String _committed = '';
  String _partial = '';

  /// 確定済みの全文（セグメントを積み上げたもの）。
  String get committed => _committed;

  /// 現在のセッションの途中結果（確定済みに含まれない分だけ）。
  String get partial => _partial;

  /// 表示・保存に使う全文（確定済み＋途中結果）。
  String get text => _join(_committed, _partial);

  bool get isEmpty => text.trim().isEmpty;

  void clear() {
    _committed = '';
    _partial = '';
  }

  /// 認識結果を受け取る。[text] はそのセッション時点の recognizedWords、
  /// [isFinal] は finalResult かどうか。
  void add(String text, {required bool isFinal}) {
    final t = text.trim();
    if (t.isEmpty) {
      // 空の最終結果で確定済みを消さない。途中結果だけ空に戻す。
      if (!isFinal) _partial = '';
      return;
    }
    final fresh = _freshPart(t);
    if (isFinal) {
      if (fresh.isNotEmpty) {
        _committed = _join(_committed, fresh);
      }
      _partial = '';
    } else {
      _partial = fresh;
    }
  }

  /// [t] のうち、確定済みにまだ含まれていない部分だけを返す。
  /// - 再送（確定済みと同一／確定済みの末尾に含まれる）→ 空
  /// - 累積再送（確定済みで始まる）→ 残りの部分だけ
  /// - それ以外 → そのまま（新しいセグメント）
  String _freshPart(String t) {
    if (_committed.isEmpty) return t;
    if (t == _committed || _committed.endsWith(t)) return '';
    if (t.startsWith(_committed)) {
      return t.substring(_committed.length).trim();
    }
    return t;
  }

  /// 日本語文の連結。境界が英数字同士のときだけ空白を挟む
  /// （日本語の文は通常そのままつなぐ）。
  static String _join(String a, String b) {
    if (a.isEmpty) return b;
    if (b.isEmpty) return a;
    final last = a[a.length - 1];
    final first = b[0];
    if (_isAsciiWord(last) && _isAsciiWord(first)) return '$a $b';
    return '$a$b';
  }

  static bool _isAsciiWord(String ch) {
    final c = ch.codeUnitAt(0);
    return (c >= 0x30 && c <= 0x39) ||
        (c >= 0x41 && c <= 0x5A) ||
        (c >= 0x61 && c <= 0x7A);
  }
}
