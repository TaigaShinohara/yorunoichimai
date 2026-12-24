# UIカタログ

見た目の正本はコード。ここには役割と使い分けだけを書く。方針は `design/DESIGN_B_KAMI_TO_AKARI.md`。

最終更新：2026-12-24

| 部品 | 役割 | 使わない場面 | 場所 |
| --- | --- | --- | --- |
| PaperCard | 1枚の紙。自分の言葉が載る面 | 振り返り・設定・選択肢。紙の中に紙を重ねない | `lib/ui/kami_to_akari.dart` |
| PaperHead | 紙の頭。日付と、操作か印を1つ | 紙の外 | 同上 |
| LanternRecordButton | 灯り。「話す」と「止める」 | 保存や移動のボタン | 同上 |
| Hanko | 書き終えた印「よる」 | 飾り、未保存の画面 | 同上 |
| ContextChips | 天気などの付箋と、出典・時刻 | 操作できる選択肢 | 同上 |
| PaperRow | 一覧の1行（振り返り・設定・選択肢） | 紙の上の文 | 同上 |
| PaperPage | 奥の画面の土台（過去の1枚・設定） | 下部ナビの3画面 | 同上 |
| SheetWords / PaperLine | 題と要約、または題と話した順の全文（`whole`）。押すと出所へ飛べる一文 | アプリの案内文 | `lib/ui/sheet_view.dart` |
| OnboardingScreen | 初回の案内の土台。紙・見出し・補足・操作の並びと進み具合 | 使い始めたあとの画面 | `lib/ui/onboarding_screen.dart` |
| OnboardingScene | 案内の絵。本物の部品の見本で、押せない | 案内の外 | `lib/ui/onboarding_scenes.dart` |
| FilledButton | 保存 | 保存以外 | テーマ |
| OutlinedButton / TextButton | それ以外の操作 | 保存 | テーマ |

初回の案内の絵では、灯り・ハンコ・保存ボタンを見本として出す。押せる灯りは最後のページの「話す」だけ。

書体は `handStyle`（自分の言葉）とテーマの文字（アプリの言葉）の2つ。余白は `YorunoSpace`、角丸は `yorunoRadius`。
