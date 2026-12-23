# アイコン正式化 v0.1.4（2026-12-06）

本人の指示「アイコンは画像生成して正式なものに差し替えて」を受け、v0.1.3 で暫定だった
Flutter 描画アイコン（lib/ui/lantern_icon.dart の painter 生成）を、画像生成の正式アイコンへ差し替えた。

## 正本
- `design/icon/icon-master.webp`（1600×1600、和紙クリーム地に灯る提灯＋右下に朱の落款）＝正式な正本。
- PNG 化した展開元：`design/icon/icon-master.png`（1024×1024）。

## 展開方法
正本は「角丸の四角＋外側が白」の絵だったため、そのまま縮小すると四隅が白く残る。
そこで展開時にフルブリード化した：
- 角丸の半径（約234px @1600）を検出し、角丸の外側の画素だけを和紙色で埋めた。
- 和紙色は正本上部中央の地のサンプル（中央値）＝ **#FAEFD6**（デザイン正本の和紙クリーム #FAF5EA と同系）。
- 絵柄そのもの（提灯・落款・紙目）は正本のまま一切描き直していない。

### Android
- **adaptive icon を新規導入**（従来は通常アイコンのみ）：
  - `res/mipmap-anydpi-v26/ic_launcher.xml`：background＝色リソース `@color/ic_launcher_background`（#FAEFD6、`res/values/ic_launcher_background.xml`）、foreground＝`@mipmap/ic_launcher_foreground`。
  - foreground は 108dp キャンバスに正本フルブリード全体を置いた PNG（mdpi 108／hdpi 162／xhdpi 216／xxhdpi 324／xxxhdpi 432px）。正本では提灯が中央の約47%幅に収まっており、adaptive の安全域（中央 66dp／108dp 中 約61%）の内側にあるため、マスクで提灯が欠けない。落款はマスク形状によっては一部が欠ける場合がある（提灯の灯りを優先した判断）。
- **通常アイコン（API 25 以下向け）**：`res/mipmap-*/ic_launcher.png`（48／72／96／144／192px）をフルブリード正本に差し替え。
- 小サイズ確認：48px でも中心の橙の灯り＋肋の線が読めることを目視確認。四隅は白でなく和紙色（実測 RGB 250,238,212）、中心は提灯の橙（実測 252,168,78 @48px）。

### iOS
- `ios/Runner/Assets.xcassets/AppIcon.appiconset/` の全15ファイルを、Contents.json のファイル名どおりにフルブリード正本から生成し直した（20〜1024px、アルファなし RGB）。iOS ビルドはしていない（素材の差し替えのみ）。

## テストの扱い
- 旧 `test/icon_gen_test.dart` は「テスト実行のたびに painter でアイコンを再生成して上書きする」生成テストだったため、そのままでは正式アイコンを上書きしてしまう。生成テストから**検証テスト（読み取り専用）**へ書き換えた：全アイコン PNG の存在と IHDR ヘッダでの寸法、adaptive icon 定義の存在を検証する（件数は従来どおり1件）。
- `lib/ui/lantern_icon.dart` の painter はアイコン生成からは引退（ファイル自体は v0.1.3 の記録として残置。アプリ本体からは元々未参照）。

## 検証結果
- テスト：**全61件合格**（golden 3件含む。件数は v0.1.3 と同じ）。
- ビルド：`with-build-lock.sh` 経由で release APK 成功（50.6MB）。
- APK：package `com.taigashinohara.yorunoichimai`／versionCode **5**／versionName **0.1.4**（aapt で確認）。
- 署名：証明書 SHA-256 `7e26569ac885bcf08fc037ce47d34bea42588ece4a8d2e70f044272200285e46` が v0.1.3（よるの1まい_4.apk）と一致＝上書きインストール可（apksigner で両者を実測）。
- APK 内アイコン：リソース圧縮後の PNG 全10点（通常 48〜192＋foreground 108〜432）について中心＝提灯の橙・四隅＝和紙色を実測確認。
- 交付物：`~/workspace/your_files/よるの1まい_5.apk`（SHA-256 `d58444e0285bb0368339244b4d59944f3b742dbccdc792072c3386a67614307e`、ビルド成果物と一致）。

## 正直に残ったもの
- iOS は素材差し替えのみで、iOS ビルドでの表示確認は未実施（従来どおり VM では不可）。
- adaptive icon の実機ランチャーでの見え方（マスク形状ごとの落款の欠け具合）は実機未確認。
- GitHub push はしていない（指示どおり）。

## 追記（2026-12-23）
四隅に、角丸の境目の白い線が消し残っていた（正本 PNG で約6,100画素）。四隅だけを同じ絵の紙で埋め直し、Android・iOS の全サイズを作り直した。提灯と落款は変えていない。元の絵は `icon-master.webp` に残る。
