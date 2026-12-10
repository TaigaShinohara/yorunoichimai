import 'dart:math' as math;

import 'package:flutter/material.dart';

/// デザイン B「紙と明かり」（design/DESIGN_B_KAMI_TO_AKARI.md）の色システム。
/// 役割は3つ＋灯りだけ：地（和紙）／墨（文字）／朱（印・日付・選択中）／灯り（録音ボタン）。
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

  /// 朱（昼）：印・日付・選択中だけ。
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

  /// 原文の断片ブロックの地（昼）。
  static const Color fragmentDay = Color(0xFFF1E9D6);

  /// 原文の断片ブロックの地（夜）。
  static const Color fragmentNight = Color(0xFF403A32);

  /// 失敗通知の地（昼）：朱を薄く紙に溶いた色（M-03）。
  /// Material 既定の errorContainer はこの世界の外の色なので使わない。
  /// 墨文字とのコントラストは実測 10.37:1。
  static const Color errorPaperDay = Color(0xFFF6E0D8);

  /// 失敗通知の地（夜）：朱を夜の紙に溶いた暗い色（M-03）。
  /// 紙白文字とのコントラストは実測 9.59:1。
  static const Color errorPaperNight = Color(0xFF4A322B);
}

/// デザイン B のテーマ。夜仕様の発動ロジックは変えず、
/// ここでは「夜かどうか」を受け取って色だけを切り替える。
ThemeData buildKamiToAkariTheme({required bool night}) {
  final ink = night ? YorunoColors.nightInk : YorunoColors.ink;
  final vermilion = night ? YorunoColors.vermilionNight : YorunoColors.vermilion;
  final bg = night ? YorunoColors.nightPaper : YorunoColors.washi;
  final card = night ? YorunoColors.paperCardNight : YorunoColors.paperCardDay;
  final onPrimary = night ? YorunoColors.nightPaper : const Color(0xFFFFF8EC);

  return ThemeData(
    brightness: night ? Brightness.dark : Brightness.light,
    scaffoldBackgroundColor: bg,
    colorScheme: ColorScheme(
      brightness: night ? Brightness.dark : Brightness.light,
      primary: vermilion,
      onPrimary: onPrimary,
      secondary: YorunoColors.lanternDeep,
      onSecondary: Colors.white,
      error: vermilion,
      onError: onPrimary,
      // 失敗通知も「紙と明かり」の色で包む（M-03）。Material 既定色は使わない。
      errorContainer: night ? YorunoColors.errorPaperNight : YorunoColors.errorPaperDay,
      onErrorContainer: ink,
      surface: card,
      onSurface: ink,
    ),
    textTheme: ThemeData.light().textTheme.apply(
          bodyColor: ink,
          displayColor: ink,
        ),
    appBarTheme: AppBarTheme(
      backgroundColor: bg,
      foregroundColor: ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(
        color: ink,
        fontSize: 20,
        fontWeight: FontWeight.bold,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: bg,
      indicatorColor: vermilion.withValues(alpha: 0.14),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return IconThemeData(color: vermilion);
        }
        // 未選択は 0.75（M-09：0.65 では 4.5:1 に僅かに届かなかった。0.75 で実測 5.66:1）
        return IconThemeData(color: ink.withValues(alpha: 0.75));
      }),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return TextStyle(color: vermilion, fontWeight: FontWeight.bold);
        }
        return TextStyle(color: ink.withValues(alpha: 0.75));
      }),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: night ? YorunoColors.chipNight : YorunoColors.chipDay,
      labelStyle: TextStyle(color: ink),
      side: BorderSide(color: ink.withValues(alpha: 0.12)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: vermilion,
        foregroundColor: onPrimary,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ink,
        side: BorderSide(color: vermilion.withValues(alpha: 0.55)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: ink),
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

/// 紙のカード。影は使わず、地より一段明るい紙＋墨の細い縁だけ。
class PaperCard extends StatelessWidget {
  const PaperCard({super.key, required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.14),
        ),
      ),
      padding: padding ?? const EdgeInsets.fromLTRB(18, 16, 18, 20),
      child: child,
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
  const ContextChips({super.key, required this.chips, this.centered = false});

  final List<String> chips;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final contents = contentChips(chips);
    final note = sourceNoteOf(chips);
    if (contents.isEmpty && note == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment:
          centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        if (contents.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: centered ? WrapAlignment.center : WrapAlignment.start,
            children: [
              for (final chip in contents)
                Chip(label: Text(chip), visualDensity: VisualDensity.compact),
            ],
          ),
        if (note != null) ...[
          const SizedBox(height: 6),
          Text(
            note,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.75),
            ),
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
  });

  final VoidCallback? onTap;
  final bool recording;
  final double size;

  /// ボタンの下の文字。null なら出さない（録音中の小さな灯りなど）。
  final String? label;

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
            button: true,
            enabled: widget.onTap != null,
            label: widget.recording ? '録音中' : (widget.label ?? '話す'),
            onTap: widget.onTap,
            child: ExcludeSemantics(
              child: GestureDetector(
                key: const ValueKey('record-button'),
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
                      Icon(Icons.mic,
                          size: widget.size * 0.31, color: YorunoColors.ink),
                      if (widget.label != null) ...[
                        SizedBox(height: widget.size * 0.03),
                        Text(
                          widget.label!,
                          style: TextStyle(
                            color: YorunoColors.ink,
                            fontSize: widget.size * 0.096,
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
