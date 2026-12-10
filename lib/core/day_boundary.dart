/// 「今日の1枚」の1日は 6:00〜翌6:00（コンセプト v1.6）。
/// 深夜0:30の録音は前日分になる。
library;

/// [t] が属する「1枚の日」の開始日（暦日）を返す。
DateTime journalDayFor(DateTime t) {
  final day = DateTime(t.year, t.month, t.day);
  return t.hour < 6 ? day.subtract(const Duration(days: 1)) : day;
}

/// 日キー（yyyy-MM-dd）。[day] は [journalDayFor] の戻り値を想定。
String dayKeyOf(DateTime day) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${day.year}-${two(day.month)}-${two(day.day)}';
}

/// [t] が属する日のキー。
String dayKeyFor(DateTime t) => dayKeyOf(journalDayFor(t));

/// 次の6:00（[t] 以後、[t] 自身が6:00ちょうどなら翌日の6:00）。
DateTime nextSixAm(DateTime t) {
  var candidate = DateTime(t.year, t.month, t.day, 6);
  if (!t.isBefore(candidate)) {
    candidate = candidate.add(const Duration(days: 1));
  }
  return candidate;
}
