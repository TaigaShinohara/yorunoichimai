import 'dart:math' as math;

import 'package:flutter/material.dart';

/// デザイン B「紙と明かり」（design/DESIGN_B_KAMI_TO_AKARI.md）の色システム。
/// 役割は3つ＋灯りだけ：地（和紙）／墨（文字・選択中）／朱（ハンコと保存）／灯り（録音ボタン）。
/// 灯り以外の影・グラデーションは使わない。紙目はコントラストを落とさない濃さまで。
class YorunoColors {
  YorunoColors._();

  /// 地（昼）：和紙クリーム。
  static const Color washi = Color(0xFFFAF5EA);

  /// 地（夜仕様）：夜の紙。真っ黒にしない。
  static const Color nightPaper = Color(0xFF2E2A26);

  /// 墨（昼の文字）。
  static const Color ink = Color(0xFF33302B);

  /// 夜の文字：暖かい紙白。夜の紙の上で墨では読めないため、
  /// 地の色だけが変わるという正本の趣旨を保ちつつ可読性を確保する。
  static const Color nightInk = Color(0xFFEFE7D8);

  /// 灯り（明るい側）。
  static const Color lanternLight = Color(0xFFF2A950);

  /// 灯り（深い側）。
  static const Color lanternDeep = Color(0xFFE8813A);

  /// 朱（昼）：ハンコと保存だけ。
  static const Color vermilion = Color(0xFFC73E2C);

  /// 朱（夜）：同じ色相を夜の紙の上で読めるまで明るくしたもの。
  /// v0.1.5（M-08）：夜カード #38322C の上で 4.5:1 を割っていた（実測4.15）ため
  /// 一段だけ明るくした。夜カード上で 4.71:1、夜の紙の上で 5.30:1（実測）。
  static const Color vermilionNight = Color(0xFFEE7E68);

  /// 紙のカード（昼）：地より一段明るい紙。
  static const Color paperCardDay = Color(0xFFFFFDF7);

  /// 紙のカード（夜）：夜の紙より一段明るい紙。
  static const Color paperCardNight = Color(0xFF38322C);

  /// 文脈チップ（付箋）の地（昼）。
  static const Color chipDay = Color(0xFFF6ECD4);

  /// 文脈チップ（付箋）の地（夜）。
  static const Color chipNight = Color(0xFF453D33);

  /// 失敗通知の地（昼）：朱を薄く紙に溶いた色（M-03）。
  /// Material 既定の errorContainer はこの世界の外の色なので使わない。
  /// 墨文字とのコントラストは実測 10.37:1。
  static const Color errorPaperDay = Color(0xFFF6E0D8);

  /// 失敗通知の地（夜）：朱を夜の紙に溶いた暗い色（M-03）。
  /// 紙白文字とのコントラストは実測 9.59:1。
  static const Color errorPaperNight = Color(0xFF4A322B);
}

/// 余白は3段だけ。紙の内側と画面の端は [m]、まとまりの間は [l]。
class YorunoSpace {
  YorunoSpace._();
  static const double s = 8;
  static const double m = 16;
  static const double l = 24;
}

/// 角丸は紙と同じ小さな丸みだけ。丸いのは灯りだけにする。
const BorderRadius yorunoRadius = BorderRadius.all(Radius.circular(4));

/// 自分の言葉（話した文・題）と日付の、手書き風の書体。
/// アプリの言葉（ボタン・見出し・案内・入力欄の薄い文字）には使わない。
TextStyle handStyle(BuildContext context, {double size = 20, bool quiet = false}) {
  final ink = Theme.of(context).colorScheme.onSurface;
  return TextStyle(
    fontFamily: 'KleeOne',
    fontWeight: FontWeight.w600,
    fontSize: size,
    height: 1.6,
    color: quiet ? quietInk(context) : ink,
  );
}

/// 補助の文字の色。紙の上で 4.5:1 以上を保つ濃さ。
Color quietInk(BuildContext context) =>
    Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.75);

/// デザイン B のテーマ。夜仕様の発動ロジックは変えず、
/// ここでは「夜かどうか」を受け取って色だけを切り替える。
ThemeData buildKamiToAkariTheme({required bool night}) {
  final ink = night ? YorunoColors.nightInk : YorunoColors.ink;
  final vermilion = night ? YorunoColors.vermilionNight : YorunoColors.vermilion;
  final bg = night ? YorunoColors.nightPaper : YorunoColors.washi;
  final card = night ? YorunoColors.paperCardNight : YorunoColors.paperCardDay;
  final onPrimary = night ? YorunoColors.nightPaper : const Color(0xFFFFF8EC);

  final text = ThemeData.light().textTheme.apply(
        bodyColor: ink,
        displayColor: ink,
      );
  const shape = RoundedRectangleBorder(borderRadius: yorunoRadius);

  return ThemeData(
    brightness: night ? Brightness.dark : Brightness.light,
    scaffoldBackgroundColor: bg,
    colorScheme: ColorScheme(
      brightness: night ? Brightness.dark : Brightness.light,
      primary: vermilion,
      onPrimary: onPrimary,
      // 灯りの橙は録音ボタンだけの色。部品の既定色へ漏らさない。
      secondary: ink,
      onSecondary: bg,
      secondaryContainer: night ? YorunoColors.chipNight : YorunoColors.chipDay,
      onSecondaryContainer: ink,
      error: vermilion,
      onError: onPrimary,
      // 失敗通知も「紙と明かり」の色で包む（M-03）。Material 既定色は使わない。
      errorContainer: night ? YorunoColors.errorPaperNight : YorunoColors.errorPaperDay,
      onErrorContainer: ink,
      surface: card,
      onSurface: ink,
    ),
    textTheme: text,
    // 押した反応も紙の上のインクにする。Android 既定のきらめきは使わない
    // （光るのは灯りだけ）。
    splashFactory: InkRipple.splashFactory,
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: ink,
      selectionColor: ink.withValues(alpha: 0.2),
      selectionHandleColor: ink,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: ink,
      linearTrackColor: ink.withValues(alpha: 0.14),
      borderRadius: BorderRadius.zero,
    ),
    // 開いたときに既定の朱へ変わらないよう、墨に固定する。
    expansionTileTheme: ExpansionTileThemeData(
      iconColor: ink,
      collapsedIconColor: ink,
      textColor: ink,
      collapsedTextColor: ink,
    ),
    // 押したときの面も角丸4。丸いのは灯りだけ。
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: ink,
        minimumSize: const Size(48, 48),
        shape: shape,
      ),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(color: ink, borderRadius: yorunoRadius),
      textStyle: text.bodyMedium?.copyWith(fontSize: 14, color: bg),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      foregroundColor: ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: text.titleLarge?.copyWith(
        color: ink,
        fontSize: 20,
        fontWeight: FontWeight.bold,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: bg,
      elevation: 0,
      indicatorShape: shape,
      // 選択中は墨の濃さ・太さ・塗りのアイコンで示す（朱は印と保存だけ）。
      indicatorColor: Colors.transparent,
      iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
            // 未選択は 0.75（M-09：0.65 では 4.5:1 に僅かに届かなかった。0.75 で実測 5.66:1）
            color: states.contains(WidgetState.selected)
                ? ink
                : ink.withValues(alpha: 0.75),
          )),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return text.labelMedium?.copyWith(
          fontSize: 13,
          color: selected ? ink : ink.withValues(alpha: 0.75),
          fontWeight: selected ? FontWeight.bold : FontWeight.normal,
        );
      }),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: night ? YorunoColors.chipNight : YorunoColors.chipDay,
      labelStyle: text.bodyMedium?.copyWith(fontSize: 14),
      side: BorderSide.none,
      shape: shape,
    ),
    // 朱で塗るのは保存だけ。
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: vermilion,
        foregroundColor: onPrimary,
        elevation: 0,
        minimumSize: const Size(64, 56),
        shape: shape,
        textStyle: text.titleMedium
            ?.copyWith(fontSize: 18, fontWeight: FontWeight.bold),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ink,
        minimumSize: const Size(64, 48),
        shape: shape,
        side: BorderSide(color: ink.withValues(alpha: 0.55)),
        // 大きさは明示する（この時点の textTheme は大きさを持たない）。
        textStyle: text.bodyLarge?.copyWith(fontSize: 16),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: ink,
        minimumSize: const Size(48, 48),
        shape: shape,
        // 大きさは明示する（この時点の textTheme は大きさを持たない）。
        textStyle: text.bodyLarge?.copyWith(fontSize: 16),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      // 選択肢はアプリの言葉なので、紙ではなく地の色。影も付けない。
      backgroundColor: bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      modalElevation: 0,
      shape: shape,
    ),
    dividerColor: ink.withValues(alpha: 0.14),
    useMaterial3: true,
  );
}

/// 紙の質感。地色の上にごく薄い紙目を重ねるだけのもので、
/// 文字のコントラストを落とさない濃さに留める（正本「やらないこと」）。
/// 決定的な乱数種で描くため、golden の見た目は安定する。
class PaperGrainPainter extends CustomPainter {
  PaperGrainPainter({required this.night});

  final bool night;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final random = math.Random(20261206);
    final dot = Paint()
      ..color = (night ? YorunoColors.nightInk : YorunoColors.ink)
          .withValues(alpha: night ? 0.035 : 0.022);
    for (var i = 0; i < 420; i++) {
      final x = random.nextDouble() * size.width;
      final y = random.nextDouble() * size.height;
      canvas.drawCircle(Offset(x, y), 0.6 + random.nextDouble() * 0.7, dot);
    }
    // 短い繊維を数本だけ。紙の向きを感じさせる程度に留める。
    final fiber = Paint()
      ..color = (night ? YorunoColors.nightInk : YorunoColors.ink)
          .withValues(alpha: night ? 0.03 : 0.018)
      ..strokeWidth = 0.8;
    for (var i = 0; i < 24; i++) {
      final x = random.nextDouble() * size.width;
      final y = random.nextDouble() * size.height;
      final angle = random.nextDouble() * math.pi;
      final len = 6 + random.nextDouble() * 14;
      canvas.drawLine(
        Offset(x, y),
        Offset(x + math.cos(angle) * len, y + math.sin(angle) * len),
        fiber,
      );
    }
  }

  @override
  bool shouldRepaint(covariant PaperGrainPainter oldDelegate) =>
      oldDelegate.night != night;
}

/// 1枚の紙。話す・確かめる・保存する・読むを、すべてこの紙の上で行う。
/// 影は使わず、地より一段明るい紙＋墨の細い縁だけ。
class PaperCard extends StatelessWidget {
  const PaperCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(
        YorunoSpace.l, YorunoSpace.s, YorunoSpace.l, YorunoSpace.m),
    this.lit = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  /// 夜、灯りがともっている間だけ、紙の下側をほのかに照らす。
  final bool lit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final night = theme.brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: yorunoRadius,
        border: Border.all(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.14),
        ),
      ),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: yorunoRadius,
          gradient: lit && night
              ? RadialGradient(
                  center: const Alignment(0, 0.5),
                  radius: 0.95,
                  colors: [
                    YorunoColors.lanternDeep.withValues(alpha: 0.26),
                    YorunoColors.lanternDeep.withValues(alpha: 0),
                  ],
                )
              : null,
        ),
        child: CustomPaint(
          painter: PaperGrainPainter(night: night),
          // 押したときの反応が紙の下に隠れないよう、紙の上に面を敷く。
          child: Material(
            type: MaterialType.transparency,
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
  }
}

/// 紙の頭。左に日付（手書き）、右に操作か印を1つだけ。
class PaperHead extends StatelessWidget {
  const PaperHead({super.key, required this.date, this.trailing});

  final String date;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: Row(
        children: [
          Expanded(
            child: Text(date, style: handStyle(context, size: 18, quiet: true)),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// ハンコ「よる」。書き終えた1枚にだけ押す朱の印。
/// [stamp] のときは、押した瞬間の動きを一度だけ見せる。
class Hanko extends StatelessWidget {
  const Hanko({super.key, this.size = 96, this.stamp = false});

  final double size;
  final bool stamp;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget letter(String c) => Text(
          c,
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontFamily: 'KleeOne',
            fontWeight: FontWeight.w600,
            fontSize: size * 0.4,
            height: 1.05,
            color: colors.onPrimary,
          ),
        );
    final seal = ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: colors.primary,
          borderRadius: yorunoRadius,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [letter('よ'), letter('る')],
        ),
      ),
    );
    if (!stamp) return seal;
    final tilted = Transform.rotate(angle: -0.07, child: seal);
    if (MediaQuery.of(context).disableAnimations) return tilted;
    // 紙の上から降りてきて、止まる。
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.scale(scale: 1.35 - 0.35 * t, child: child),
      ),
      child: tilted,
    );
  }
}

/// 文脈チップのうち出典（「出典：…」）かどうか。
/// 出典は必須表示（柱3の成立条件）だが、天気などと同格のチップにすると
/// 第2の視覚塊になるため、小さな注記へ弱めて出す（M-04）。
bool isSourceChip(String chip) => chip.startsWith('出典');

/// 出典を除いた、チップとして出す文脈。
List<String> contentChips(List<String> chips) =>
    chips.where((c) => !isSourceChip(c)).toList();

/// 出典の注記文（無ければ null）。
String? sourceNoteOf(List<String> chips) {
  for (final c in chips) {
    if (isSourceChip(c)) return c;
  }
  return null;
}

/// 文脈チップ＋出典注記のセット。出典はチップ群から外し、
/// 小さな注記としてチップの下に置く（M-04）。
class ContextChips extends StatelessWidget {
  const ContextChips({super.key, required this.chips, this.fetchedAt});

  final List<String> chips;

  /// 取得した時刻。渡すと出典に添える（U3-12：柱3の成立条件）。
  final DateTime? fetchedAt;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final contents = contentChips(chips);
    final at = fetchedAt;
    final time = at == null
        ? null
        : '${at.hour}:${at.minute.toString().padLeft(2, '0')}ごろ';
    final note = [?sourceNoteOf(chips), ?time].join('・');
    if (contents.isEmpty && note.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (contents.isNotEmpty)
          Wrap(
            spacing: YorunoSpace.s,
            runSpacing: YorunoSpace.s,
            children: [
              for (final chip in contents)
                Chip(label: Text(chip), visualDensity: VisualDensity.compact),
            ],
          ),
        if (note.isNotEmpty) ...[
          const SizedBox(height: YorunoSpace.s),
          Text(
            note,
            key: at == null ? null : const ValueKey('chips-fetched-at'),
            style: theme.textTheme.bodySmall?.copyWith(color: quietInk(context)),
          ),
        ],
      ],
    );
  }
}

/// 提灯の灯りの録音ボタン。画面で光るのはここだけ（正本）。
/// 録音中はゆっくりした明滅（呼吸に近い弱い鼓動。派手にしない）。
class LanternRecordButton extends StatefulWidget {
  const LanternRecordButton({
    super.key,
    required this.onTap,
    this.recording = false,
    this.size = 208,
    this.label = '話す',
    this.icon = Icons.mic,
    this.semanticsLabel,
    this.tapKey = const ValueKey('record-button'),
  });

  final VoidCallback? onTap;
  final bool recording;
  final double size;

  /// 灯りの上の文字。null なら出さない。
  final String? label;

  /// 灯りの上の絵。null なら出さない（押せない、ただの灯り）。
  final IconData? icon;

  /// 読み上げの名前。無ければ [label]。
  final String? semanticsLabel;

  /// 押す場所のキー（話す／止めるを区別する）。
  final Key tapKey;

  @override
  State<LanternRecordButton> createState() => _LanternRecordButtonState();
}

class _LanternRecordButtonState extends State<LanternRecordButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  /// 動きを減らす設定（reduce motion）のときは明滅しない（M-07）。
  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    // ひと呼吸＝約2.6秒。明滅は弱く、灯りがゆらぐ程度に留める。
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2600),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.of(context).disableAnimations;
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant LanternRecordButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncAnimation();
  }

  void _syncAnimation() {
    final shouldPulse = widget.recording && !_reduceMotion;
    if (shouldPulse && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!shouldPulse && _controller.isAnimating) {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pulsing = widget.recording && !_reduceMotion;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        // 録音中だけ、大きさ±3.5%・後光の濃さだけがゆっくり変わる。
        // reduce motion のときは灯りは静止したままにする（M-07）。
        final t = pulsing
            ? (math.sin(_controller.value * 2 * math.pi) + 1) / 2
            : 0.5;
        final scale = 1.0 + (pulsing ? (t - 0.5) * 0.07 : 0.0);
        final glow = 0.45 + t * 0.35;
        return Transform.scale(
          scale: scale,
          // 主役の操作にはボタンとしてのセマンティクスを持たせる（M-01）。
          // 見た目は変えず、ロール＋ラベル＋有効状態＋タップを公開する。
          child: Semantics(
            button: widget.icon != null,
            enabled: widget.onTap != null,
            label: widget.semanticsLabel ??
                widget.label ??
                (widget.recording ? '録音中' : '話す'),
            onTap: widget.onTap,
            child: ExcludeSemantics(
              child: GestureDetector(
                key: widget.tapKey,
                onTap: widget.onTap,
                child: Container(
                  key: const ValueKey('lantern-button-face'),
                  width: widget.size,
                  height: widget.size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        YorunoColors.lanternLight,
                        YorunoColors.lanternDeep,
                      ],
                    ),
                    // 後光は灯りそのもの。黒い影は使わない。
                    boxShadow: [
                      BoxShadow(
                        color: YorunoColors.lanternDeep.withValues(alpha: glow),
                        blurRadius: 36,
                        spreadRadius: 4,
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      // 灯りの上のグリフと文字は墨で書く（M-02）。
                      // 白では実測 1.99〜2.75:1 で下限未達だったが、
                      // 墨なら 6.61:1（上部）〜4.77:1（下部）で 4.5:1 を満たす。
                      // 提灯に墨で文字を書くのは実物の提灯の姿でもある。
                      if (widget.icon != null)
                        Icon(widget.icon,
                            size: widget.size * 0.31, color: YorunoColors.ink),
                      if (widget.label != null) ...[
                        SizedBox(height: widget.size * 0.03),
                        Text(
                          widget.label!,
                          // 灯りの円からはみ出さない範囲で、文字の拡大に従う。
                          textScaler: MediaQuery.textScalerOf(context)
                              .clamp(maxScaleFactor: 1.4),
                          style: Theme.of(context)
                              .textTheme
                              .titleMedium
                              ?.copyWith(
                                color: YorunoColors.ink,
                                fontSize: math.max(16, widget.size * 0.1),
                                fontWeight: FontWeight.bold,
                              ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 一覧の1行。細い線で区切り、押すと開く。振り返りと設定で共用する。
class PaperRow extends StatelessWidget {
  const PaperRow({super.key, required this.leading, this.trailing, this.onTap});

  final Widget leading;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      shape: Border(top: BorderSide(color: Theme.of(context).dividerColor)),
      // 押せる行は、読み上げでも「ボタン」と伝える。
      child: MergeSemantics(
        child: Semantics(
          button: onTap != null,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Row(
                children: [
                  Expanded(child: leading),
                  if (trailing != null) ...[
                    const SizedBox(width: YorunoSpace.m),
                    trailing!,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 奥の画面（過去の1枚・設定）の土台。地と紙目は手前の画面と同じ。
class PaperPage extends StatelessWidget {
  const PaperPage({
    super.key,
    required this.title,
    required this.child,
    this.titleIsDate = false,
  });

  final String title;

  /// 題が日付のときは、紙の頭の日付と同じ手書きにする。
  final bool titleIsDate;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final night = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          title,
          style: titleIsDate ? handStyle(context, size: 20) : null,
        ),
        centerTitle: false,
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(painter: PaperGrainPainter(night: night)),
          ),
          SafeArea(top: false, child: child),
        ],
      ),
    );
  }
}
