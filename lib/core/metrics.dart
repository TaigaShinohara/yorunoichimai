/// 完走率の内部カウンタ（コンセプト v1.6 成功の定義）。
/// - 集計は端末内のみ。外部送信しない。画面にも表示しない。
/// - 主指標は寝る前導線（音声）だけ。ソワソワ入口分は別枠。
/// - 開始10秒以内のキャンセルは誤タップ／意図的キャンセルとして分母から除く。
library;

class CompletionMetrics {
  CompletionMetrics({
    this.mainStarts = 0,
    this.mainSaved = 0,
    this.quickStarts = 0,
    this.quickSaved = 0,
  });

  int mainStarts;
  int mainSaved;
  int quickStarts;
  int quickSaved;

  /// 録音開始を数える。
  void recordStart({required bool quick}) {
    if (quick) {
      quickStarts++;
    } else {
      mainStarts++;
    }
  }

  /// 保存まで完了した。
  void recordSaved({required bool quick}) {
    if (quick) {
      quickSaved++;
    } else {
      mainSaved++;
    }
  }

  /// キャンセル。開始から10秒以内なら開始自体を数えなかったことにする。
  /// 10秒以上話してからやめた場合は「開始したが保存しなかった」として残る。
  void recordCancel({required bool quick, required Duration elapsed}) {
    if (elapsed < const Duration(seconds: 10)) {
      if (quick) {
        if (quickStarts > 0) quickStarts--;
      } else {
        if (mainStarts > 0) mainStarts--;
      }
    }
  }

  double? get mainRate => mainStarts == 0 ? null : mainSaved / mainStarts;
  double? get quickRate => quickStarts == 0 ? null : quickSaved / quickStarts;

  Map<String, dynamic> toJson() => {
        'mainStarts': mainStarts,
        'mainSaved': mainSaved,
        'quickStarts': quickStarts,
        'quickSaved': quickSaved,
      };

  factory CompletionMetrics.fromJson(Map<String, dynamic> json) {
    return CompletionMetrics(
      mainStarts: (json['mainStarts'] as num?)?.toInt() ?? 0,
      mainSaved: (json['mainSaved'] as num?)?.toInt() ?? 0,
      quickStarts: (json['quickStarts'] as num?)?.toInt() ?? 0,
      quickSaved: (json['quickSaved'] as num?)?.toInt() ?? 0,
    );
  }
}
