/// 整形・要約選択のパイプライン（フォールバックチェーン）。
///
/// 経路は「端末AI → ルール（現行実装）」の2段。
/// - 整形：端末AIの生成文は検証ゲート（[AiFormatGate]）を通った場合だけ採用。
/// - 要約選択：端末AIには文番号だけ返させ、パースできなければルール抽出へ。
/// どの経路で処理したかは結果に必ず含め、呼び出し側が内部記録へ残す
/// （画面表示はしない。コンセプトの完走率と同じ扱い）。
library;

import '../services/on_device_ai.dart';
import 'ai_format_gate.dart';
import 'text_formatter.dart';

/// 整形の結果。
class FormatOutcome {
  const FormatOutcome({
    required this.text,
    required this.usedAi,
    required this.route,
    this.detail,
  });

  /// 採用された本文（AI整形がゲートを通ればAIの文、でなければルール整形）。
  final String text;
  final bool usedAi;

  /// 'onDevice' | 'rule'
  final String route;

  /// ルールへ倒した理由など（診断記録用。画面には出さない）。
  final String? detail;
}

/// 要約の文番号選択の結果。
class SummaryOutcome {
  const SummaryOutcome({required this.indices, required this.route, this.detail});

  /// 選ばれた文番号（本文の文番号）。null はルール抽出へ倒す合図。
  final List<int>? indices;

  /// 'onDevice' | 'rule'
  final String route;
  final String? detail;
}

/// 整形＋要約選択をまとめて行った結果（U3-04 の統合経路）。
class CombinedOutcome {
  const CombinedOutcome({required this.format, required this.summary});
  final FormatOutcome format;
  final SummaryOutcome summary;
}

class TextPipeline {
  TextPipeline({OnDeviceAiBackend? backend}) : _backend = backend;

  final OnDeviceAiBackend? _backend;

  /// 整形と要約選択を1回の端末AIセッションでまとめて行う（U3-04）。
  /// 待ちの上限が直列2回（約48秒）から約24秒に下がる。
  /// AIの文番号は「AIの整形文」の文番号を指すため、検証ゲートを
  /// 通った場合だけ整形文とセットで採用する。ゲート不採用なら
  /// 文番号もろとも捨て、整形・要約ともルールへ倒す（文対応の保証）。
  Future<CombinedOutcome> formatAndSelect(String rawText) async {
    final ruleText = correctText(rawText);
    final backend = _backend;
    if (backend == null) {
      return CombinedOutcome(
        format: FormatOutcome(text: ruleText, usedAi: false, route: 'rule'),
        summary: const SummaryOutcome(indices: null, route: 'rule'),
      );
    }
    try {
      final result = await backend.generateFormatAndSelection(rawText);
      final gate = AiFormatGate.check(original: rawText, candidate: result.text);
      if (!gate.ok) {
        return CombinedOutcome(
          format: FormatOutcome(
            text: ruleText,
            usedAi: false,
            route: 'rule',
            detail: '検証ゲート不採用：${gate.reason}',
          ),
          summary: SummaryOutcome(
            indices: null,
            route: 'rule',
            detail: '整形がゲート不採用のため文番号も不採用',
          ),
        );
      }
      return CombinedOutcome(
        format: FormatOutcome(text: result.text, usedAi: true, route: 'onDevice'),
        summary: SummaryOutcome(
          indices: result.indices,
          route: result.indices == null ? 'rule' : 'onDevice',
          detail: result.indices == null ? '文番号が返らなかったためルール抽出' : null,
        ),
      );
    } catch (e) {
      return CombinedOutcome(
        format: FormatOutcome(
          text: ruleText,
          usedAi: false,
          route: 'rule',
          detail: '端末AI整形に失敗：$e',
        ),
        summary: SummaryOutcome(
          indices: null,
          route: 'rule',
          detail: '端末AIの統合処理に失敗：$e',
        ),
      );
    }
  }

  /// 原文を整える。端末AI→検証ゲート→（駄目なら）ルール整形。
  Future<FormatOutcome> format(String rawText) async {
    final ruleText = correctText(rawText);
    final backend = _backend;
    if (backend == null) {
      return FormatOutcome(text: ruleText, usedAi: false, route: 'rule');
    }
    try {
      final aiText = await backend.generateFormattedText(rawText);
      final gate = AiFormatGate.check(original: rawText, candidate: aiText);
      if (!gate.ok) {
        return FormatOutcome(
          text: ruleText,
          usedAi: false,
          route: 'rule',
          detail: '検証ゲート不採用：${gate.reason}',
        );
      }
      return FormatOutcome(text: aiText, usedAi: true, route: 'onDevice');
    } catch (e) {
      return FormatOutcome(
        text: ruleText,
        usedAi: false,
        route: 'rule',
        detail: '端末AI整形に失敗：$e',
      );
    }
  }

  /// 要約の文番号を選ぶ。端末AI→（駄目なら）ルール抽出（indices = null）。
  Future<SummaryOutcome> selectSummary(
    List<String> sentences, {
    int maxLines = 3,
  }) async {
    final backend = _backend;
    if (backend == null || sentences.length <= maxLines) {
      // 文が上限以下なら選ぶ必要がない（全行が要約になる。ルールと同じ）。
      return const SummaryOutcome(indices: null, route: 'rule');
    }
    try {
      final indices = await backend.generateSummarySelection(
        sentences,
        maxLines: maxLines,
      );
      return SummaryOutcome(indices: indices, route: 'onDevice');
    } catch (e) {
      return SummaryOutcome(
        indices: null,
        route: 'rule',
        detail: '端末AIの文番号選択に失敗：$e',
      );
    }
  }
}
