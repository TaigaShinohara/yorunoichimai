import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

/// アプリアイコン検証（v0.1.4〜）：
/// 正式アイコンは画像生成の正本 design/icon/icon-master.webp
/// （PNG 化：design/icon/icon-master.png）から展開した静的 PNG であり、
/// 旧 painter 生成（lib/ui/lantern_icon.dart）は引退した。
/// このテストは生成ではなく「出荷アイコンが想定サイズで存在すること」を
/// PNG の IHDR ヘッダで検証する読み取り専用テスト
/// （テスト実行でアイコンを上書きしない）。
/// 色の検証（四隅＝和紙色・中央＝提灯の橙）は展開時に実施し
/// docs/ICON_v0.1.4.md に記録した。
Future<(int, int)> _pngSize(File file) async {
  final bytes = await file.openRead(0, 24).first;
  expect(bytes.length, greaterThanOrEqualTo(24));
  // PNG シグネチャ
  expect(bytes.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10]);
  final bd = ByteData.sublistView(Uint8List.fromList(bytes));
  return (bd.getUint32(16), bd.getUint32(20));
}

void main() {
  test('launcher icon: 正式アイコン（画像生成・正本由来）が配置されている', () async {
    const android = {
      'android/app/src/main/res/mipmap-mdpi/ic_launcher.png': 48,
      'android/app/src/main/res/mipmap-hdpi/ic_launcher.png': 72,
      'android/app/src/main/res/mipmap-xhdpi/ic_launcher.png': 96,
      'android/app/src/main/res/mipmap-xxhdpi/ic_launcher.png': 144,
      'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png': 192,
      // adaptive icon foreground（108dp キャンバス）
      'android/app/src/main/res/mipmap-mdpi/ic_launcher_foreground.png': 108,
      'android/app/src/main/res/mipmap-hdpi/ic_launcher_foreground.png': 162,
      'android/app/src/main/res/mipmap-xhdpi/ic_launcher_foreground.png': 216,
      'android/app/src/main/res/mipmap-xxhdpi/ic_launcher_foreground.png': 324,
      'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher_foreground.png': 432,
    };
    const iosDir = 'ios/Runner/Assets.xcassets/AppIcon.appiconset';
    const ios = {
      'Icon-App-20x20@1x.png': 20,
      'Icon-App-20x20@2x.png': 40,
      'Icon-App-20x20@3x.png': 60,
      'Icon-App-29x29@1x.png': 29,
      'Icon-App-29x29@2x.png': 58,
      'Icon-App-29x29@3x.png': 87,
      'Icon-App-40x40@1x.png': 40,
      'Icon-App-40x40@2x.png': 80,
      'Icon-App-40x40@3x.png': 120,
      'Icon-App-60x60@2x.png': 120,
      'Icon-App-60x60@3x.png': 180,
      'Icon-App-76x76@1x.png': 76,
      'Icon-App-76x76@2x.png': 152,
      'Icon-App-83.5x83.5@2x.png': 167,
      'Icon-App-1024x1024@1x.png': 1024,
    };

    Future<void> check(String path, int px) async {
      final file = File(path);
      expect(await file.exists(), isTrue, reason: path);
      final (w, h) = await _pngSize(file);
      expect(w, px, reason: path);
      expect(h, px, reason: path);
    }

    for (final e in android.entries) {
      await check(e.key, e.value);
    }
    for (final e in ios.entries) {
      await check('$iosDir/${e.key}', e.value);
    }
    // 正本 PNG（1024）と adaptive icon 定義の存在。
    await check('design/icon/icon-master.png', 1024);
    expect(
      await File(
        'android/app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml',
      ).exists(),
      isTrue,
    );
  });
}
