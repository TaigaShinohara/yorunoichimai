import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../core/day_boundary.dart';
import '../core/onboarding.dart';
import '../data/journal.dart';
import 'kami_to_akari.dart';
import 'onboarding_scenes.dart';

/// 答えてから次のページへ移るまで。一言を読める間だけ待つ。
const _linger = Duration(milliseconds: 1100);

/// 読み上げを使っているときの待ち時間。一言を読み終えるまで待つ。
const _lingerForReader = Duration(milliseconds: 3500);
const _turn = Duration(milliseconds: 300);

const double _questionLantern = 112;
const double _startLantern = 176;

/// 初回の案内。設計は docs/ONBOARDING_v1.md。
/// 最後のページの灯りが、そのまま最初の録音になる。
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.state});

  final AppState state;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _pages = PageController();
  late final AppLifecycleListener _lifecycle;
  int _index = 0;

  /// ページが動いている間。続けて押しても1ページだけ進め、
  /// 触れたことで送りが途中で止まって戻らないようにする。
  bool _turning = false;

  /// 答えた後の待ち時間。動いている間に押すと、待たずに進む。
  Timer? _lingering;

  /// 答えたページと、そこで返す一言。
  OnboardingPage? _thankedPage;
  String? _thanks;

  AppState get _app => widget.state;
  OnboardingRecord get _record => _app.store.onboarding;
  OnboardingPage get _page => OnboardingPage.values[_index];

  /// 進めるページの数。答えるまでは、質問の先を作らない。
  int get _reachable {
    if (_record.concern == null) return OnboardingPage.concern.index + 1;
    if (_record.bedtime == null) return OnboardingPage.bedtime.index + 1;
    return OnboardingPage.values.length;
  }

  @override
  void initState() {
    super.initState();
    _record.reached ??= OnboardingPage.hook;
    // 途中で閉じても、着いたページと答えは残す。
    _lifecycle = AppLifecycleListener(
      onHide: () => unawaited(_app.store.save()),
    );
  }

  @override
  void dispose() {
    _lingering?.cancel();
    _lifecycle.dispose();
    _pages.dispose();
    super.dispose();
  }

  Future<void> _goTo(int index) async {
    if (_turning || index < 0 || index >= _reachable) return;
    _stopLingering();
    if (MediaQuery.of(context).disableAnimations) {
      _pages.jumpToPage(index);
      return;
    }
    setState(() => _turning = true);
    await _pages.animateToPage(
      index,
      duration: _turn,
      curve: Curves.easeOutCubic,
    );
    if (mounted) setState(() => _turning = false);
  }

  void _stopLingering() {
    _lingering?.cancel();
    _lingering = null;
  }

  void _next() {
    unawaited(HapticFeedback.selectionClick());
    unawaited(_goTo(_index + 1));
  }

  void _onPageChanged(int index) {
    _stopLingering();
    setState(() {
      _index = index;
      _thankedPage = null;
      if (index > (_record.reached?.index ?? 0)) _record.reached = _page;
    });
    if (MediaQuery.of(context).accessibleNavigation) {
      final step = _page.step;
      final heading = _copy(_page).heading;
      unawaited(
        SemanticsService.sendAnnouncement(
          View.of(context),
          step == null ? heading : '使い方の$stepつめ。$heading',
          TextDirection.ltr,
        ),
      );
    }
  }

  /// 答えを受け取る。反応 → 余韻 → 次のページ、の順に返す。
  void _answer(OnboardingPage page, VoidCallback apply) {
    if (_turning || page != _page) return;
    if (_lingering != null) {
      unawaited(_goTo(_index + 1));
      return;
    }
    unawaited(HapticFeedback.successNotification());
    setState(() {
      apply();
      _thanks = nextThanks(_thanks);
      _thankedPage = page;
    });
    final reader = MediaQuery.of(context).accessibleNavigation;
    _lingering = Timer(reader ? _lingerForReader : _linger, () {
      _lingering = null;
      if (mounted) unawaited(_goTo(_index + 1));
    });
  }

  void _finish(OnboardingStart start, {bool skipped = false}) {
    _stopLingering();
    unawaited(_app.finishOnboarding(start, skippedAt: skipped ? _page : null));
  }

  ({String heading, String? note}) _copy(OnboardingPage page) => onboardingCopy(
    page,
    concern: _record.concern,
    nightStartHour: _app.store.settings.nightStartHour,
    needsCharging: _app.isCharging != null,
  );

  @override
  Widget build(BuildContext context) {
    final night = Theme.of(context).brightness == Brightness.dark;
    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_goTo(_index - 1));
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: night ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
        child: Scaffold(
          body: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(painter: PaperGrainPainter(night: night)),
              ),
              SafeArea(
                child: Column(
                  children: [
                    _topBar(context),
                    Expanded(
                      child: NotificationListener<ScrollStartNotification>(
                        // 指で送り始めたら、自動では進めない。
                        onNotification: (n) {
                          if (n.dragDetails != null &&
                              n.metrics.axis == Axis.horizontal) {
                            _stopLingering();
                          }
                          return false;
                        },
                        child: IgnorePointer(
                          ignoring: _turning,
                          child: PageView.builder(
                            key: const ValueKey('onboarding-pages'),
                            controller: _pages,
                            itemCount: _reachable,
                            onPageChanged: _onPageChanged,
                            itemBuilder: (context, i) =>
                                _buildPage(context, OnboardingPage.values[i]),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 戻る・進み具合・スキップ。どのページでも同じ場所に置く。
  Widget _topBar(BuildContext context) {
    final last = _page == OnboardingPage.start;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: YorunoSpace.s),
      child: Stack(
        alignment: Alignment.center,
        children: [
          ExcludeSemantics(
            child: _PageMarks(
              current: _index,
              total: OnboardingPage.values.length,
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Visibility.maintain(
                visible: _index > 0,
                child: IconButton(
                  key: const ValueKey('onboarding-back'),
                  tooltip: '戻る',
                  onPressed: _index > 0 ? () => _goTo(_index - 1) : null,
                  icon: const Icon(Icons.arrow_back),
                ),
              ),
              TextButton(
                key: const ValueKey('onboarding-skip'),
                onPressed: () => _finish(OnboardingStart.none, skipped: !last),
                child: Text(last ? 'あとで' : 'スキップ'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPage(BuildContext context, OnboardingPage page) {
    final copy = _copy(page);
    if (page.isQuestion) return _question(context, page, copy.heading);
    return _TellPage(
      // 答えを変えて戻ってきたら、結果の動きをはじめから見せる。
      key: ValueKey((page, _record.concern, _record.bedtime)),
      page: page,
      active: page == _page,
      heading: copy.heading,
      note: copy.note,
      picture: (t) => page == OnboardingPage.start
          ? PaperCard(
              lit: true,
              child: Center(
                child: FittedBox(
                  child: Padding(
                    padding: const EdgeInsets.all(YorunoSpace.l),
                    child: LanternRecordButton(
                      tapKey: const ValueKey('onboarding-speak'),
                      size: _startLantern,
                      onTap: () {
                        unawaited(HapticFeedback.mediumImpact());
                        _finish(OnboardingStart.speak);
                      },
                    ),
                  ),
                ),
              ),
            )
          : OnboardingScene(
              page: page,
              t: t,
              day: journalDayFor(_app.clock()),
              concern: _record.concern,
            ),
      onNext: page == OnboardingPage.start ? null : _next,
      action: page == OnboardingPage.start
          ? TextButton.icon(
              key: const ValueKey('onboarding-write'),
              onPressed: () => _finish(OnboardingStart.write),
              icon: const Icon(Icons.edit_outlined),
              label: const Text('文字で書く'),
            )
          : OutlinedButton(
              key: ValueKey('onboarding-next-${page.name}'),
              onPressed: _next,
              child: const Text('次へ'),
            ),
    );
  }

  /// 質問のページ。質問と選択肢だけを置き、「次へ」は置かない。
  Widget _question(BuildContext context, OnboardingPage page, String heading) {
    final theme = Theme.of(context);
    final thanked = _thankedPage == page;
    final still = MediaQuery.of(context).disableAnimations;
    final options = page == OnboardingPage.concern
        ? [
            for (final c in OnboardingConcern.values)
              (
                c.name,
                c.label,
                _record.concern == c,
                () => _record.concern = c,
              ),
          ]
        : [
            for (final b in OnboardingBedtime.values)
              (b.name, b.label, _record.bedtime == b, () => _setBedtime(b)),
          ];
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      // 余韻の間は、どこを押しても待たずに進む。
      onTap: _lingering == null ? null : () => _goTo(_index + 1),
      child: _FillOrScroll(
        top: [
          const SizedBox(height: YorunoSpace.l * 3),
          // 答えると灯りがともる。
          Center(
            child: ExcludeSemantics(
              child: AnimatedOpacity(
                duration: _turn,
                opacity: thanked ? 1 : 0.3,
                child: AnimatedScale(
                  duration: still ? Duration.zero : _turn,
                  curve: Curves.easeOutBack,
                  scale: thanked ? 1 : 0.9,
                  child: const LanternRecordButton(
                    tapKey: ValueKey('picture-lantern'),
                    onTap: null,
                    size: _questionLantern,
                    icon: null,
                    label: null,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: YorunoSpace.l),
        ],
        // 選択肢は、親指の届く下側にまとめる。
        bottom: [
          Semantics(
            header: true,
            hint: '選ぶと、次へ進みます',
            child: Text(heading, style: _headingStyle(context)),
          ),
          const SizedBox(height: YorunoSpace.l),
          for (final (name, label, selected, apply) in options)
            Semantics(
              selected: selected,
              child: AnimatedScale(
                duration: still ? Duration.zero : _turn,
                curve: Curves.easeOutBack,
                scale: thanked && selected ? 1.03 : 1,
                child: PaperRow(
                  key: ValueKey('onboarding-$name'),
                  onTap: () => _answer(page, apply),
                  leading: Text(
                    label,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontSize: 18,
                      fontWeight: selected ? FontWeight.bold : null,
                    ),
                  ),
                  trailing: selected ? const Icon(Icons.check) : null,
                ),
              ),
            ),
          const SizedBox(height: YorunoSpace.m),
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: YorunoSpace.l * 2),
            child: Semantics(
              liveRegion: true,
              child: AnimatedOpacity(
                duration: _turn,
                opacity: thanked ? 1 : 0,
                child: Text(
                  thanked ? _thanks! : '',
                  key: const ValueKey('onboarding-thanks'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _setBedtime(OnboardingBedtime bedtime) {
    _record.bedtime = bedtime;
    // 選び直して「日によって違う」にしたら、既定へ戻す。
    _app.store.settings.nightStartHour =
        bedtime.nightStartHour ?? defaultNightStartHour;
  }
}

TextStyle? _headingStyle(BuildContext context) =>
    Theme.of(context).textTheme.headlineSmall
        ?.copyWith(fontWeight: FontWeight.bold, fontSize: 24);

/// 上と下に寄せ、余れば間を空け、足りなければ縦に送れるようにする。
class _FillOrScroll extends StatelessWidget {
  const _FillOrScroll({required this.top, required this.bottom});

  final List<Widget> top;
  final List<Widget> bottom;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          child: Padding(
            padding: const EdgeInsets.all(YorunoSpace.m),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (final group in [top, bottom])
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: group,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 伝えるページ。上に絵、下に見出しと補足、いちばん下に操作。
/// 開いたときに一度だけ動く。
class _TellPage extends StatefulWidget {
  const _TellPage({
    super.key,
    required this.page,
    required this.active,
    required this.heading,
    required this.note,
    required this.picture,
    required this.onNext,
    required this.action,
  });

  final OnboardingPage page;
  final bool active;
  final String heading;
  final String? note;
  final Widget Function(double t) picture;

  /// 画面のどこを押しても進む（最後のページは null）。
  final VoidCallback? onNext;
  final Widget action;

  @override
  State<_TellPage> createState() => _TellPageState();
}

class _TellPageState extends State<_TellPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1000),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _play();
  }

  @override
  void didUpdateWidget(covariant _TellPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _play();
  }

  void _play() {
    if (MediaQuery.of(context).disableAnimations) {
      _enter.value = 1;
    } else if (widget.active && _enter.isDismissed) {
      _enter.forward();
    }
  }

  @override
  void dispose() {
    _enter.dispose();
    super.dispose();
  }

  /// 結果のページだけ、見出し→絵→補足の順に出す。
  Widget _inTurn(double from, Widget child) => widget.page.isResult
      ? FadeTransition(
          alwaysIncludeSemantics: true,
          opacity: CurvedAnimation(
            parent: _enter,
            curve: Interval(from, from + 0.25, curve: Curves.easeOut),
          ),
          child: child,
        )
      : child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final step = widget.page.step;
    final heading = Text(widget.heading, style: _headingStyle(context));
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: widget.onNext,
      child: LayoutBuilder(
        builder: (context, box) => _FillOrScroll(
          top: [
            // 紙の位置と大きさは、どのページでも変えない。
            Semantics(
              sortKey: const OrdinalSortKey(2),
              child: SizedBox(
                height: (box.maxHeight * 0.6).clamp(240, 500).toDouble(),
                child: AnimatedBuilder(
                  animation: _enter,
                  builder: (context, _) => widget.picture(_enter.value),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: YorunoSpace.l),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    sortKey: const OrdinalSortKey(0),
                    header: true,
                    label: step == null ? null : '使い方の$stepつめ',
                    child: _inTurn(
                      0.05,
                      step == null
                          ? heading
                          : Row(
                              children: [
                                ExcludeSemantics(
                                  child: Text(
                                    '$step',
                                    style: _headingStyle(context)
                                        ?.copyWith(fontSize: 40),
                                  ),
                                ),
                                const SizedBox(width: YorunoSpace.m),
                                Expanded(child: heading),
                              ],
                            ),
                    ),
                  ),
                  if (widget.note != null) ...[
                    const SizedBox(height: YorunoSpace.s),
                    Semantics(
                      sortKey: const OrdinalSortKey(1),
                      child: _inTurn(
                        0.7,
                        Text(
                          widget.note!,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: quietInk(context),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          bottom: [
            Semantics(sortKey: const OrdinalSortKey(3), child: widget.action),
          ],
        ),
      ),
    );
  }
}

/// 進み具合。小さな紙が並び、今のページだけ横に広い。
/// 見えるのは5つまでで、進むと並びごと横へ流れる。
class _PageMarks extends StatelessWidget {
  const _PageMarks({required this.current, required this.total});

  final int current;
  final int total;

  static const double _slot = 16;
  static const double _wide = 20;
  static const double _height = 8;

  @override
  Widget build(BuildContext context) {
    final window = dotWindow(current, total);
    final last = window.first + window.count - 1;
    final ink = Theme.of(context).colorScheme.onSurface;
    final duration = MediaQuery.of(context).disableAnimations
        ? Duration.zero
        : _turn;
    return SizedBox(
      width: _slot * window.count + (_wide - _height),
      height: _slot,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          for (var i = 0; i < total; i++)
            AnimatedPositioned(
              key: ValueKey('onboarding-mark-$i'),
              duration: duration,
              curve: Curves.easeOutCubic,
              left:
                  _slot * (i - window.first) +
                  (i > current ? _wide - _height : 0),
              top: 0,
              bottom: 0,
              child: AnimatedOpacity(
                duration: duration,
                opacity: i < window.first || i > last
                    ? 0
                    : (i == current ? 1 : 0.4),
                child: Center(
                  child: AnimatedContainer(
                    duration: duration,
                    curve: Curves.easeOutCubic,
                    width: i == current ? _wide : _height,
                    height: _height,
                    // 窓の端で、まだ先があるときだけ小さくする。
                    transformAlignment: Alignment.center,
                    transform: Matrix4.diagonal3Values(
                      _scale(i, window.first, last),
                      _scale(i, window.first, last),
                      1,
                    ),
                    color: ink,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  double _scale(int i, int first, int last) {
    if (i == current) return 1;
    final more = (i <= first && first > 0) || (i >= last && last < total - 1);
    return more ? 0.5 : 0.8;
  }
}
