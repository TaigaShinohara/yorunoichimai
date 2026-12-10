/// 夜仕様の判定（コンセプト v1.6）。
/// 「イベント」ではなく「状態の評価」で決める：
/// 夜の時間帯（21:00〜翌6:00）に、充電中であること、または
/// 就寝系の集中モードが ON であること。手動切替が常に優先し、
/// 手動の有効範囲はその夜（翌6:00まで）だけ。
library;

import 'day_boundary.dart';

/// 夜の時間帯かどうか（既定は21:00〜翌6:00）。
/// 開始時刻は個人設定で変えられる（U3-07）。終わりは「1枚」の
/// 6:00区切りと揃えて固定する。
bool isNightTime(DateTime t, {int nightStartHour = 21}) =>
    t.hour >= nightStartHour || t.hour < 6;

/// 夜仕様かどうかを状態から評価する純粋関数。
///
/// - [manualOverride] があり、設定時刻から見てまだ「その夜」の中なら最優先。
/// - 昼は自動では夜仕様にならない（集中モードも夜の時間帯の中だけ）。
/// - [isCharging] が null（取得できない端末）の場合は、コンセプトの代替規定
///   （取れない場合は充電＋夜の時間帯で成立させる）に沿い、夜の時間帯だけで
///   自動発動する（I-04）。
bool evaluateNightMode({
  required DateTime now,
  bool? isCharging,
  bool focusModeOn = false,
  bool? manualOverride,
  DateTime? manualSetAt,
  int nightStartHour = 21,
}) {
  if (manualOverride != null && manualSetAt != null) {
    // 手動切替は「その夜（翌6:00まで）」だけ有効。過ぎたら自動判定に戻る。
    if (now.isBefore(nextSixAm(manualSetAt))) {
      return manualOverride;
    }
  }
  if (!isNightTime(now, nightStartHour: nightStartHour)) return false;
  if (isCharging == null) return true; // 充電状態が取れない端末の代替規定
  return isCharging || focusModeOn;
}
