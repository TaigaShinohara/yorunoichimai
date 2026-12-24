/// 初回オンボーディングのページと言葉。設計の正本は docs/ONBOARDING_v1.md。
/// 1ページの主張は1つ。質問と結果は別のページに分ける。
library;

import 'dart:math' as math;

/// 今の版。大きく作り直して、もう一度見せたいときだけ上げる。
const onboardingVersion = 1;

/// 寝る前の困りごと（1つ目の質問の答え）。
enum OnboardingConcern {
  writing('書くのが面倒で、続かない'),
  thinking('今日のことを、つい考え続ける'),
  unsure('まだ、わからない');

  const OnboardingConcern(this.label);
  final String label;
}

/// 1日の終わりの早さ（2つ目の質問の答え）。
enum OnboardingBedtime {
  early('早め（20時ごろから）', 20),
  late('遅め（22時ごろから）', 22),
  varies('日によって違う', null);

  const OnboardingBedtime(this.label, this.nightStartHour);
  final String label;

  /// 夜の画面にする時刻。null なら今の設定を変えない。
  final int? nightStartHour;
}

/// オンボーディングを終えた後、本体で最初にすること。
enum OnboardingStart { speak, write, none }

enum OnboardingPage {
  hook,
  concern,
  match,
  identity,
  value1,
  value2,
  stepSpeak,
  stepStop,
  stepSave,
  bedtime,
  nightResult,
  future,
  start;

  bool get isQuestion => this == concern || this == bedtime;

  /// 質問への答えを返すページ。見出し→絵→補足の順に出す。
  bool get isResult => this == match || this == nightResult;

  /// 使い方の何番目か。
  int? get step => switch (this) {
    stepSpeak => 1,
    stepStop => 2,
    stepSave => 3,
    _ => null,
  };
}

/// 価値のページの中身。並びは答えで変わる。
enum OnboardingValue { ramble, blankNights }

OnboardingValue valueFor(OnboardingPage page, OnboardingConcern? concern) {
  final order = concern == OnboardingConcern.writing
      ? const [OnboardingValue.blankNights, OnboardingValue.ramble]
      : const [OnboardingValue.ramble, OnboardingValue.blankNights];
  return order[page == OnboardingPage.value1 ? 0 : 1];
}

/// 見出しと補足。
({String heading, String? note}) onboardingCopy(
  OnboardingPage page, {
  OnboardingConcern? concern,
  required int nightStartHour,
  required bool needsCharging,
}) {
  switch (page) {
    case OnboardingPage.hook:
      return (heading: '日記は、書かなくていい', note: null);
    case OnboardingPage.concern:
      return (heading: '寝る前、近いのはどっち？', note: null);
    case OnboardingPage.match:
      return switch (concern) {
        OnboardingConcern.writing => (
          heading: '書くのが面倒なあなたに\nぴったりです',
          note: '声で話すだけで、文章になります。',
        ),
        OnboardingConcern.thinking => (
          heading: 'つい考え続けるあなたに\nぴったりです',
          note: '話して保存したら、今日はそこで区切れます。',
        ),
        _ => (heading: 'わからないままで、大丈夫', note: 'まずは今夜、ひとことだけ試してみましょう。'),
      };
    case OnboardingPage.identity:
      // 目指す体験の言葉（正本は docs/CONCEPT_v1.md）。毎晩使う画面には出さない。
      return (
        heading: '今日を、話して、\n置いて、眠る。',
        note: '寝る前の30秒から3分が、1枚に残ります。',
      );
    case OnboardingPage.value1:
    case OnboardingPage.value2:
      return switch (valueFor(page, concern)) {
        OnboardingValue.ramble => (
          heading: 'とりとめなく話して、いい',
          note: '「えっと」は消して、読みやすく整えます。',
        ),
        OnboardingValue.blankNights => (
          heading: '話さない夜が、あってもいい',
          note: '続けた日数は数えません。',
        ),
      };
    case OnboardingPage.stepSpeak:
      return (heading: '話す', note: '灯りを押して、今日のことを声にします。');
    case OnboardingPage.stepStop:
      return (heading: '止める', note: 'もう一度押すと、1枚に整います。');
    case OnboardingPage.stepSave:
      return (heading: '保存する', note: 'ハンコが押されたら、今日は終わりです。');
    case OnboardingPage.bedtime:
      return (heading: '1日の終わりは、早め？ 遅め？', note: null);
    case OnboardingPage.nightResult:
      return (
        heading: '$nightStartHour時から、夜の画面になります',
        // 充電を読める端末では、夜の時間帯でも充電中だけ切り替わる。
        note: needsCharging ? '充電しながら開くと、暗くなります。' : '時刻は、設定でいつでも変えられます。',
      );
    case OnboardingPage.future:
      return (heading: '夜が、1枚ずつ重なっていく', note: 'いつかの夜を、自分の言葉で読み返せます。');
    case OnboardingPage.start:
      return (
        heading: switch (concern) {
          OnboardingConcern.writing => '今日あったことを、ひとつ話す',
          OnboardingConcern.thinking => 'いま頭にあることを、ひとつ話す',
          _ => '今日のことを、ひとこと話す',
        },
        // システムの許可の前に、理由を先に伝える。
        note: '30秒で大丈夫。\nはじめに、マイクなどの許可を聞かれます。',
      );
  }
}

/// 最初の1枚を話すとき、紙に出す一言。
String firstPrompt(OnboardingConcern? concern) => switch (concern) {
  OnboardingConcern.writing => '今日あったことを、ひとつ',
  OnboardingConcern.thinking => 'いま頭にあることを、そのまま',
  _ => '話してみて',
};

/// 答えたときの一言。直前と同じ文は続けない。
const _thanks = ['教えてくれて、ありがとう。', '受け取りました。合わせておきます。', 'わかりました。それで進めましょう。'];

String nextThanks(String? last) =>
    _thanks[(_thanks.indexOf(last ?? '') + 1) % _thanks.length];

/// 進み具合の印の窓。一度に見せるのは5つまでで、総数は数えさせない。
({int first, int count}) dotWindow(int current, int total) {
  final count = math.min(5, total);
  return (first: (current - 2).clamp(0, total - count), count: count);
}

/// 話した例。整えた後の文は、本体の整え方（correctText）と同じになる。
/// true の部分が消える言葉。
const rambleSample = [
  ('えっと、', true),
  ('今日は、', false),
  ('あの、', true),
  ('駅前でカレーを食べた。', false),
  ('まあ、', true),
  ('帰りに、', false),
  ('うーん、', true),
  ('母へ電話した。', false),
];

/// オンボーディングの記録。端末の中だけに残す。
/// 最初の1枚ができたかどうかは、ここには持たない（記録の有無で見る）。
class OnboardingRecord {
  OnboardingRecord({
    this.version = 0,
    this.concern,
    this.bedtime,
    this.reached,
    this.skippedAt,
  });

  /// 終えた版。0 はまだ。
  int version;
  OnboardingConcern? concern;
  OnboardingBedtime? bedtime;

  /// いちばん先まで進んだページ。
  OnboardingPage? reached;

  /// スキップしたページ（最後まで見たら null）。
  OnboardingPage? skippedAt;

  bool get done => version >= onboardingVersion;

  Map<String, dynamic> toJson() => {
    'version': version,
    'concern': concern?.name,
    'bedtime': bedtime?.name,
    'reached': reached?.name,
    'skippedAt': skippedAt?.name,
  };

  factory OnboardingRecord.fromJson(Map<String, dynamic> json) =>
      OnboardingRecord(
        version: (json['version'] as num?)?.toInt() ?? 0,
        concern: OnboardingConcern.values.asNameMap()[json['concern']],
        bedtime: OnboardingBedtime.values.asNameMap()[json['bedtime']],
        reached: OnboardingPage.values.asNameMap()[json['reached']],
        skippedAt: OnboardingPage.values.asNameMap()[json['skippedAt']],
      );
}
