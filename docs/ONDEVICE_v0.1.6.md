# 端末AI組み込み記録 — v0.1.6（versionCode 7）

- 対象：端末AI（Android＝Gemini Nano／AICore、iOS＝Apple Intelligence）を整形と要約選択へ組み込む。
- 正本ガイド：`~/workspace/your_files/端末AI組み込みガイド_ホリホリからカオスTODOへ.md`（骨格はアイデアホリホリ `lib/on_device_backend.dart` から移植）。
- テスト：全115件合格（v0.1.5 の82件＋新規33件）。golden は「振り返り（空）」1枚を再生成（空状態のレイアウト変更に伴うもの。下記参照）。

## 組み込み方

- 依存：`flutter_device_ai: ^0.3.0` を追加。
- 層構成（`lib/services/on_device_ai.dart` に集約）：
  - `OnDeviceTextClient`（抽象）＋ `FlutterOnDeviceClient`（プラグイン実装。生成設定 maxTokens 512／temperature 0.3、入力トークン上限 3400、キャンセルは世代番号方式、DL進捗コールバック）。
  - `OnDeviceAiBackend`（状態機械）：状態4値（available／needsDownload／unavailable／checkFailed）、タイムアウト（状態確認6秒／DL 120秒／生成18秒）、状態キャッシュ（JournalStore の端末内JSONへ永続化。unavailable／needsDownload の確定状態は再確認を省略）。
  - リトライ：パース失敗→最大2周まで再生成／`OnDeviceAiGenerationException`（AICore初回初期化失敗）→1秒待って全体で1回だけ再試行／入力が長すぎる場合は縮小せず失敗として倒す（整形では内容を落とせないため）。
  - probe：checkFailed でも諦めず、availability を挟まない経路で実際に生成を1回試し、成功したら「利用可」へ昇格させてキャッシュする。
  - モデルDLは通常フローでは勝手に始めない（needsDownload は例外にしてルールへ倒す）。DLは振り返りの診断節「モデルを準備」からだけ。
- パイプライン（`lib/core/text_pipeline.dart`）：フォールバックチェーン「端末AI → ルール（現行実装）」。音声・静かモードの両方に同じチェーンを適用。録音停止後と静かモード保存時に「整えているところ…」の画面（提灯の明滅）を挟む。
- 経路の内部記録：整形・要約選択のたびに `JournalStore.aiLog`（端末内JSON、直近50件）へ route（onDevice／rule）と倒した理由を記録。画面には出さない（コンセプトの完走率と同じ扱い）。診断詳細でのみ読める。
- 断片の保持（`Fragment`）：`aiFormattedText`（ゲート通過時のAI整形文）と `aiSummaryIndices`（AIが選んだ文番号）を、原文・ルール整形・編集とは別フィールドで保持。本文の優先順位は 編集 ＞ AI整形 ＞ ルール整形。利用者が確認画面で書き換えた断片では、AI整形・AI選択のどちらも使わない。

## 検証ゲートの仕様（`lib/core/ai_format_gate.dart`）

> 2026-12-24に変更：文の数とカタカナ・英字の照合をやめ、言い淀みと句読点以外を原文と1字ずつ突き合わせる方式にした（`lib/core/source_match.dart`）。句点の無い文を分ける整形は通る。以下は当時の仕様。

柱2「自分の言葉が正本」の担保。AIの整形文は次の文単位の機械照合を全て通った場合だけ採用し、1つでも食い違えば整形文全体を不採用にしてルール整形へ倒す（意味の書き換え検出まではしない）。

1. 文の数が原文と一致すること（文を分けたりまとめたりした整形は不採用）。
2. 文ごとに対応づけ、次の多重集合が原文と一致すること：
   - 数値トークン（数字＋単位。例：3時、2冊、500円、12月3日。全角数字は半角へ寄せて比較）
   - 否定表現の出現回数（ない／なかった／なく／なけれ／ず／ぬ／ません／じゃない／ではない）
   - 固有名詞の近似：カタカナ連続（2文字以上）と英字連続（2文字以上、大文字小文字を区別しない）
3. 句読点・改行・フィラー除去だけの変更は、対象語に触れないため通る。

不採用の理由（例：「2文目の数値が原文と不一致」）は aiLog に残り、診断詳細で読める。

## 要約（文番号選択）

- AIには要約文を生成させない。原文の文に番号を振って渡し、`{"sentences": [0, 2]}` の形で番号だけ返させる（`AiPrompts.selectSummarySentences`）。
- パースは寛容に（コードフェンス除去→JSON抽出）。範囲外・重複は除き、元の順序で最大3件。使える番号がなければ再試行し、それでも駄目ならルール抽出へ倒す。
- `DaySheet.summaryLines()` は、AI選択がある断片（未編集のもの）を優先して要約行を組む。表示される要約文は必ず本文の文そのもの（抽出型限定と両立）。

## 診断の置き場

- 画面は3つのまま増やさない。振り返り画面の末尾に小さな「端末AI」節（状態を確認／モデルを準備／生成を試す の3点セット＋診断詳細）。
- 記録が無い状態でも診断節へ辿れるよう、振り返りの空状態を Center 表示から ListView へ変更した（golden「振り返り（空）」を再生成）。
- ユーザー向け文面にネイティブ例外の生メッセージは出さない。詳細（コード＋メッセージ、300字まで）は `lastGenerationErrorDetail` に保全し、診断詳細にだけ出す。処理経路の記録（aiLog）も診断詳細に並ぶ。

## ビルド設定

- release：R8 明示 OFF（`isMinifyEnabled = false`／`isShrinkResources = false`）を `android/app/build.gradle.kts` に追加（ガイド Step 2。R8 が ML Kit GenAI のクラスを変換すると AICore 連携が壊れるため）。
- minSdk：Flutter 既定の 24 から **26 を明示**（端末AIの要件）。

## テスト（新規33件、`test/ondevice_test.dart`）

- `FakeOnDeviceClient`（lib 側に配置し画面テストと共用）による状態機械・リトライ・probe・DL分岐の検証。
- 検証ゲート：フィラー除去のみ＝通過／数値・日付・金額の変更＝不採用／否定の消失＝不採用／カタカナ固有名詞の変更＝不採用／文数の変化＝不採用／全角数字の正規化。
- 文番号選択のパース：範囲外・重複の除去、コードフェンス、空選択＝null。
- パイプライン：ゲート通過で onDevice 採用／不採用でルールへ倒し理由が残る／AI不可用時はルールが最終形／選択の成功・失敗。
- 断片・1枚：AI整形文の本文採用とJSON往復、旧データ互換、編集優先、AI選択の要約反映と編集時の無効化。
- ウィジェット：振り返り末尾の診断節の存在と「状態を確認」の動作。
- 既存の画面テスト（widget／design_b／golden）は、端末AIを使えないフェイクを注入して即ルールへ倒す形に統一（実プラグインを呼ぶと fake async で整形フェーズが終わらないため）。

## 交付と検証結果

- APK：`~/workspace/your_files/よるの1まい_7.apk`（264,310,979 bytes、SHA-256 `137b79fc…57927d3b`、ビルド成果物と一致）。
- aapt 確認：package `com.taigashinohara.yorunoichimai`／versionCode 7／versionName 0.1.6／minSdkVersion 26。
- 署名：証明書 SHA-256 `7e26569a…285e46` が v0.1.5（よるの1まい_6.apk）と完全一致＝上書きインストール可（apksigner で両者を実測）。
- APK サイズが v0.1.5 の約50MB → 約264MB に増えた。flutter_device_ai の依存（llamadart の llama.cpp ネイティブライブラリが全ABI分同梱される）が主因。機能・動作への影響はないが、サイズは今後の検討事項。
- ビルドは1回目が VM のメモリ不足（OOM kill、他プロジェクトのビルドと競合）で失敗し、Gradle ワーカー数と Kotlin コンパイル方式を絞って再実行し成功した。

## 実機未確認の範囲（正直な残り）

- **実機での生成可否は未確認**：このVMでは Gemini Nano／AICore の実生成を検証できない。Pixel 10 Pro 等の対応端末で、診断節の「生成を試す」が成功するか、「モデルを準備」のDLが通るかは未確認（実機待ち行列）。
- iOS（Apple Intelligence）も未確認：スキーマは iOS/macOS のみ有効化する移植元の仕様を踏襲したが、iOS ビルド自体が VM では不可。
- minSdk を 24→26 に上げたため、Android 7〜7.1 端末は対象外になった（端末AIの要件として許容）。
- GitHub push はしていない（指示どおり）。
