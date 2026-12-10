import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'kami_to_akari.dart';

/// アプリアイコン：和紙の地に提灯の灯り＋朱の小さな印。
/// 画像生成の正本手順に代わる Flutter 描画の代替（docs/DESIGN_APPLY_v0.1.3.md 参照）。
/// ランチャー用 PNG は test/icon_gen_test.dart がこの painter から生成する。
void paintLanternIcon(Canvas canvas, Size size) {
  final s = size.shortestSide;
  final center = Offset(size.width / 2, size.height / 2);

  // 地：和紙クリーム（全面。形のマスクはランチャー側に任せる）。
  canvas.drawRect(
    Rect.fromLTWH(0, 0, size.width, size.height),
    Paint()..color = YorunoColors.washi,
  );
  // 紙目をごく薄く。
  final random = math.Random(20261206);
  final grain = Paint()
    ..color = YorunoColors.ink.withValues(alpha: 0.03);
  for (var i = 0; i < (s * 0.9).round(); i++) {
    canvas.drawCircle(
      Offset(random.nextDouble() * size.width, random.nextDouble() * size.height),
      0.5 + random.nextDouble() * 0.8,
      grain,
    );
  }

  // 後光：灯りの橙だけが光る。
  final glow = Paint()
    ..shader = RadialGradient(
      colors: [
        YorunoColors.lanternDeep.withValues(alpha: 0.45),
        YorunoColors.lanternDeep.withValues(alpha: 0.0),
      ],
    ).createShader(Rect.fromCircle(center: center, radius: s * 0.44));
  canvas.drawCircle(center, s * 0.44, glow);

  // 提灯の胴：縦長の丸み。上が明るく下が深い灯りのグラデーション。
  final bodyRect = Rect.fromCenter(
    center: center,
    width: s * 0.52,
    height: s * 0.60,
  );
  final body = RRect.fromRectAndRadius(bodyRect, Radius.circular(s * 0.26));
  canvas.drawRRect(
    body,
    Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [YorunoColors.lanternLight, YorunoColors.lanternDeep],
      ).createShader(bodyRect),
  );
  // 提灯の肋：縦の弧を3本。派手にせず、灯りの筋だけ。
  final rib = Paint()
    ..color = YorunoColors.lanternDeep.withValues(alpha: 0.45)
    ..style = PaintingStyle.stroke
    ..strokeWidth = s * 0.012;
  for (final dx in [-0.13, 0.0, 0.13]) {
    final x = center.dx + s * dx;
    final path = Path()
      ..moveTo(x, bodyRect.top + s * 0.02)
      ..quadraticBezierTo(
        x + s * dx * 0.9,
        center.dy,
        x,
        bodyRect.bottom - s * 0.02,
      );
    canvas.drawPath(path, rib);
  }
  // 胴の上の光の当たり。
  canvas.drawOval(
    Rect.fromCenter(
      center: Offset(center.dx - s * 0.10, center.dy - s * 0.18),
      width: s * 0.16,
      height: s * 0.10,
    ),
    Paint()..color = Colors.white.withValues(alpha: 0.35),
  );

  // 提灯の口金（上下）：墨色の細い帯。
  final capPaint = Paint()..color = YorunoColors.ink;
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(center.dx, bodyRect.top - s * 0.01),
        width: s * 0.30,
        height: s * 0.055,
      ),
      Radius.circular(s * 0.02),
    ),
    capPaint,
  );
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(center.dx, bodyRect.bottom + s * 0.01),
        width: s * 0.30,
        height: s * 0.055,
      ),
      Radius.circular(s * 0.02),
    ),
    capPaint,
  );
  // 吊るし紐：上へ1本だけ。
  canvas.drawLine(
    Offset(center.dx, bodyRect.top - s * 0.035),
    Offset(center.dx, s * 0.06),
    Paint()
      ..color = YorunoColors.ink
      ..strokeWidth = s * 0.014,
  );

  // 朱の小さな印：右下のハンコ。色の役割はここだけ。
  final sealSize = s * 0.17;
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      Rect.fromLTWH(
        size.width - sealSize - s * 0.07,
        size.height - sealSize - s * 0.07,
        sealSize,
        sealSize,
      ),
      Radius.circular(s * 0.02),
    ),
    Paint()..color = YorunoColors.vermilion,
  );
}
