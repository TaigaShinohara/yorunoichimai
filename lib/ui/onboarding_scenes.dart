import 'package:flutter/material.dart';

import '../core/onboarding.dart';
import 'kami_to_akari.dart';
import 'sheet_view.dart';

/// 絵の下書きの大きさ。紙に合わせて全体を伸び縮みさせる。
const _canvas = Size(280, 320);

/// 押せない灯りの大きさ。
const double _pictureLantern = 128;

/// カレンダーの印の大きさ（振り返りと同じ）。
const double _seal = 8;

const _firstLine = '今日は駅前でカレーを食べた。';
const _secondLine = '帰りに、母へ電話した。';

/// 案内の絵。[t] は 0→1 で一度だけ進み、1 で止まった絵だけでも意味が通る。
class OnboardingScene extends StatelessWidget {
  const OnboardingScene({
    super.key,
    required this.page,
    required this.t,
    required this.day,
    this.concern,
  });

  final OnboardingPage page;
  final double t;

  /// 今日の1枚の日。
  final DateTime day;
  final OnboardingConcern? concern;

  /// 夜、紙を照らすのは、灯りがある絵だけ。
  bool get _hasLantern => switch (page) {
    OnboardingPage.hook ||
    OnboardingPage.match ||
    OnboardingPage.stepSpeak ||
    OnboardingPage.stepStop => true,
    _ => false,
  };

  /// 読み上げで伝える、絵の説明。
  String get description => switch (page) {
    OnboardingPage.hook => '白い紙に、灯りがともっている絵',
    OnboardingPage.match => '選んだ言葉を、灯りが照らしている絵',
    OnboardingPage.identity => '日付と話した言葉が並び、ハンコが押された今日の1枚',
    OnboardingPage.value1 || OnboardingPage.value2 =>
      valueFor(page, concern) == OnboardingValue.ramble
          ? '話した文から「えっと」などが消えて、短く整った絵'
          : 'ところどころの日にだけ、印が付いたカレンダー',
    OnboardingPage.stepSpeak => '「話す」の灯りと、紙に書かれていく言葉',
    OnboardingPage.stepStop => '「止める」の灯りと、題と文に整った言葉',
    OnboardingPage.stepSave => '「これで保存」のボタンと、紙に押されたハンコ',
    OnboardingPage.nightResult => '暗い紙に「話す」の灯りがともる、夜の画面',
    OnboardingPage.future => '日付の違う3枚が重なっている絵',
    _ => '',
  };

  /// [t] のうち [from]〜[to] の間だけ進む値。
  double _part(double from, double to) =>
      Curves.easeOutCubic.transform(((t - from) / (to - from)).clamp(0, 1));

  @override
  Widget build(BuildContext context) {
    return Semantics(
      image: true,
      label: description,
      child: ExcludeSemantics(
        child: IgnorePointer(
          // 絵の中の文字は、文字の拡大でなく紙の大きさに合わせる。
          child: MediaQuery.withNoTextScaling(child: Builder(builder: _stage)),
        ),
      ),
    );
  }

  Widget _stage(BuildContext context) {
    if (page == OnboardingPage.nightResult) {
      return Stack(
        fit: StackFit.expand,
        children: [
          _paper(_nightPreview(night: false), lit: true),
          Opacity(
            opacity: _part(0.1, 1),
            child: Theme(
              data: buildKamiToAkariTheme(night: true),
              child: _paper(_nightPreview(night: true), lit: true),
            ),
          ),
        ],
      );
    }
    if (page == OnboardingPage.future) return _future(context);
    return _paper(switch (page) {
      OnboardingPage.hook => _hook(context),
      OnboardingPage.match => _match(context),
      OnboardingPage.identity => _identity(context),
      OnboardingPage.stepSpeak => _speak(context),
      OnboardingPage.stepStop => _stop(context),
      OnboardingPage.stepSave => _save(context),
      _ =>
        valueFor(page, concern) == OnboardingValue.ramble
            ? _ramble(context)
            : _calendar(context),
    }, lit: _hasLantern);
  }

  Widget _paper(Widget child, {required bool lit}) => PaperCard(
    lit: lit,
    child: SizedBox.expand(
      child: FittedBox(
        child: SizedBox.fromSize(size: _canvas, child: child),
      ),
    ),
  );

  Widget _lantern({IconData? icon, String? label}) => LanternRecordButton(
    tapKey: const ValueKey('picture-lantern'),
    onTap: null,
    size: _pictureLantern,
    icon: icon,
    label: label,
  );

  Widget _date(BuildContext context, {Widget? trailing}) =>
      PaperHead(date: formatPaperDate(day), trailing: trailing);

  Widget _words(BuildContext context, String text, {double size = 20}) =>
      Text(text, style: handStyle(context, size: size));

  /// 上に言葉、下に灯りかボタン。3つのステップで同じ構図を保つ。
  Widget _topAndBottom(List<Widget> top, Widget bottom) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ...top,
      const Spacer(),
      Center(child: bottom),
      const SizedBox(height: YorunoSpace.m),
    ],
  );

  /// 鉛筆が消えて、灯りがともる。
  Widget _hook(BuildContext context) {
    final lit = _part(0.2, 1);
    return Stack(
      alignment: Alignment.center,
      children: [
        Opacity(
          opacity: 1 - lit,
          child: Icon(
            Icons.edit_outlined,
            size: _pictureLantern / 2,
            color: quietInk(context),
          ),
        ),
        Opacity(opacity: lit, child: _lantern()),
      ],
    );
  }

  /// 選んだ言葉と灯りが寄って、重なる。
  Widget _match(BuildContext context) {
    final near = _part(0.2, 0.8);
    final gap = (1 - near) * YorunoSpace.l;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Transform.translate(
          offset: Offset(0, -gap),
          child: Opacity(
            opacity: near,
            child: Text(
              // 1文字だけ次の行に残らないよう、読点で折る。
              (concern?.label ?? '').replaceFirst('、', '、\n'),
              textAlign: TextAlign.center,
              style: handStyle(context, size: 20),
            ),
          ),
        ),
        const SizedBox(height: YorunoSpace.l),
        Transform.translate(
          offset: Offset(0, gap),
          child: Opacity(opacity: near, child: _lantern()),
        ),
      ],
    );
  }

  /// 話が1枚になる。
  Widget _identity(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _date(context, trailing: const Hanko(size: 36)),
      const SizedBox(height: YorunoSpace.m),
      Opacity(
        opacity: _part(0, 0.5),
        child: _words(context, _firstLine.replaceAll('。', ''), size: 24),
      ),
      const SizedBox(height: YorunoSpace.m),
      Opacity(opacity: _part(0.25, 0.75), child: _words(context, _secondLine)),
      const SizedBox(height: YorunoSpace.s),
      Opacity(opacity: _part(0.5, 1), child: _words(context, '明日は、早く起きる。')),
    ],
  );

  /// 「えっと」が薄れて、整った文が出る。
  Widget _ramble(BuildContext context) {
    final fade = _part(0, 0.6);
    final style = handStyle(context, size: 20, quiet: true);
    final ink = style.color!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text.rich(
          TextSpan(
            children: [
              for (final (text, filler) in rambleSample)
                TextSpan(
                  text: text,
                  style: filler
                      ? style.copyWith(
                          color: ink.withValues(
                            alpha: ink.a * (1 - 0.6 * fade),
                          ),
                          decoration: TextDecoration.lineThrough,
                          decorationColor: ink.withValues(alpha: ink.a * fade),
                        )
                      : style,
                ),
            ],
          ),
        ),
        const SizedBox(height: YorunoSpace.m),
        Divider(color: Theme.of(context).dividerColor),
        const SizedBox(height: YorunoSpace.m),
        Opacity(
          opacity: _part(0.5, 1),
          child: _words(
            context,
            [
              for (final (text, filler) in rambleSample)
                if (!filler) text,
            ].join(),
          ),
        ),
      ],
    );
  }

  /// 話した日にだけ印が付く。空いた日は、ただの日付。
  Widget _calendar(BuildContext context) {
    const recorded = {2, 3, 9, 13, 20, 21, 26};
    final seal = Theme.of(context).colorScheme.primary;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var week = 0; week < 4; week++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: YorunoSpace.s),
            child: Row(
              children: [
                for (var d = week * 7 + 1; d <= week * 7 + 7; d++)
                  Expanded(
                    child: Column(
                      children: [
                        Text(
                          '$d',
                          style: handStyle(
                            context,
                            size: 18,
                            quiet: !recorded.contains(d),
                          ).copyWith(height: 1.3),
                        ),
                        Container(
                          width: _seal,
                          height: _seal,
                          color: recorded.contains(d) ? seal : null,
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _speak(BuildContext context) {
    const words = '$_firstLine$_secondLine';
    final shown = (words.length * t).round();
    return _topAndBottom([
      _date(context),
      _words(context, words.substring(0, shown)),
    ], _lantern(icon: Icons.mic, label: '話す'));
  }

  Widget _stop(BuildContext context) {
    final tidy = _part(0.2, 1);
    return _topAndBottom([
      _date(context),
      Stack(
        children: [
          Opacity(
            opacity: 1 - tidy,
            child: _words(context, '$_firstLine$_secondLine'),
          ),
          Opacity(opacity: tidy, child: _tidied(context)),
        ],
      ),
    ], _lantern(icon: Icons.stop_rounded, label: '止める'));
  }

  Widget _tidied(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _words(context, _firstLine.replaceAll('。', ''), size: 21),
      const SizedBox(height: YorunoSpace.s),
      _words(context, _secondLine, size: 18),
    ],
  );

  Widget _save(BuildContext context) {
    final press = _part(0.3, 0.7);
    return _topAndBottom(
      [
        _date(context),
        _tidied(context),
        const SizedBox(height: YorunoSpace.l),
        Center(
          child: Opacity(
            opacity: press,
            child: Transform.scale(
              scale: 1.35 - 0.35 * press,
              child: Transform.rotate(
                angle: -0.07,
                child: const Hanko(size: 80),
              ),
            ),
          ),
        ),
      ],
      SizedBox(
        width: double.infinity,
        // 押せない見本だが、色は本物と同じにする。
        child: FilledButton(onPressed: () {}, child: const Text('これで保存')),
      ),
    );
  }

  Widget _nightPreview({required bool night}) => Builder(
    builder: (context) => _topAndBottom([
      _date(context),
      Text(
        night ? '今日を終わらせる' : '今日のことを、声で',
        style: Theme.of(context).textTheme.titleLarge
            ?.copyWith(fontWeight: FontWeight.bold),
      ),
    ], _lantern(icon: Icons.mic, label: '話す')),
  );

  /// 日付の違う紙が、1枚ずつ重なる。
  Widget _future(BuildContext context) {
    const titles = ['駅前のカレー', '雨の音がした', '母に電話した'];
    return LayoutBuilder(
      builder: (context, box) {
        final step = box.maxHeight / 4;
        return Stack(
          children: [
            for (final (i, title) in titles.indexed)
              Positioned(
                top: step * i,
                left: YorunoSpace.s * i,
                right: YorunoSpace.s * (titles.length - 1 - i),
                height: step * 2,
                child: _stacked(context, i, title),
              ),
          ],
        );
      },
    );
  }

  Widget _stacked(BuildContext context, int i, String title) {
    final landed = _part(i * 0.25, i * 0.25 + 0.5);
    return Transform.translate(
      offset: Offset(0, (1 - landed) * YorunoSpace.l),
      child: Opacity(
        opacity: landed,
        child: PaperCard(
          child: SizedBox.expand(
            child: FittedBox(
              alignment: Alignment.topLeft,
              fit: BoxFit.scaleDown,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    formatPaperDate(day.add(Duration(days: i))),
                    style: handStyle(context, size: 16, quiet: true),
                  ),
                  _words(context, title, size: 22),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
