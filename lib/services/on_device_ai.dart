/// 端末AI（Android＝Gemini Nano／AICore、iOS＝Apple Intelligence）の層。
///
/// 骨格はアイデアホリホリの `on_device_backend.dart`（実機動作の正本）から
/// 移植した：プラグイン（flutter_device_ai）の上に「状態機械＋リトライ＋
/// 寛容パース」の層を被せ、失敗は例外にして必ずルール整形へ倒す。
/// ガイド正本：~/workspace/your_files/端末AI組み込みガイド_ホリホリからカオスTODOへ.md
///
/// よるの1まい固有の使い方（コンセプト柱2「自分の言葉が正本」）：
/// - 整形：AIの生成文はそのまま採用せず、検証ゲート（core/ai_format_gate.dart）を
///   通った場合だけ採用する（ゲートは TextPipeline 側）。
/// - 要約：AIには要約文を生成させない。「原文の文番号の選択」だけをさせ、
///   表示される要約文は必ず原文の文そのもの（抽出型限定と両立）。
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_device_ai/flutter_device_ai.dart';
import 'package:flutter_device_ai/flutter_device_ai_platform_interface.dart';

import '../core/text_formatter.dart';

String get onDeviceModelName => defaultTargetPlatform == TargetPlatform.iOS
    ? 'Apple Intelligence'
    : 'Gemini Nano';

String get onDeviceServiceName => defaultTargetPlatform == TargetPlatform.iOS
    ? 'Apple Intelligence'
    : 'AICore';

bool get _usesNativeSchemas =>
    defaultTargetPlatform == TargetPlatform.iOS ||
    defaultTargetPlatform == TargetPlatform.macOS;

/// 生成処理がキャンセルされた（新しい呼び出しに世代が進んだ）ことを表す。
class AiCancelled implements Exception {
  const AiCancelled();
}

enum OnDeviceStatus { available, needsDownload, unavailable, checkFailed }

enum OnDeviceLifecycle {
  idle,
  checking,
  ready,
  downloadable,
  downloading,
  unavailable,
  timedOut,
  cancelled,
}

class OnDeviceCheck {
  final OnDeviceStatus status;
  final String message;
  const OnDeviceCheck(this.status, [this.message = '']);
}

abstract class OnDeviceTextClient {
  Future<OnDeviceCheck> checkStatus();
  Future<void> downloadModel();
  Future<String> generate(String prompt);
}

class FlutterOnDeviceClient implements OnDeviceTextClient {
  final FlutterDeviceAi _ai;
  final bool _useCustomAi;
  final void Function(double?)? onDownloadProgress;
  final Duration countTimeout;
  StreamIterator<ModelDownloadStatus>? _download;
  Future<void> Function()? _closeActiveSession;
  int _revision = 0;

  FlutterOnDeviceClient({
    FlutterDeviceAi? ai,
    this.onDownloadProgress,
    this.countTimeout = const Duration(seconds: 2),
  }) : _ai = ai ?? FlutterDeviceAi.withFallback(),
       _useCustomAi = ai != null;

  void _checkCurrent(int revision) {
    if (revision != _revision) throw const AiCancelled();
  }

  @override
  Future<OnDeviceCheck> checkStatus() async {
    final availability = await _ai.availability();
    final isIosNotReady =
        defaultTargetPlatform == TargetPlatform.iOS &&
        (availability.status == ModelFeatureStatus.downloadable ||
            availability.status == ModelFeatureStatus.downloading);
    final status = switch (availability.status) {
      ModelFeatureStatus.available => OnDeviceStatus.available,
      ModelFeatureStatus.downloadable || ModelFeatureStatus.downloading =>
        isIosNotReady
            ? OnDeviceStatus.unavailable
            : OnDeviceStatus.needsDownload,
      ModelFeatureStatus.unavailable
          when availability.reason == AvailabilityReason.unknown =>
        OnDeviceStatus.checkFailed,
      ModelFeatureStatus.unavailable => OnDeviceStatus.unavailable,
    };
    final message = isIosNotReady
        ? 'Apple Intelligence の準備が完了していない可能性があります。端末の設定を確認してください。'
        : availability.message;
    return OnDeviceCheck(status, message);
  }

  @override
  Future<void> downloadModel() async {
    final revision = _revision;
    final iterator = StreamIterator(_ai.downloadModel());
    _download = iterator;
    try {
      while (await iterator.moveNext()) {
        _checkCurrent(revision);
        final event = iterator.current;
        if (event.status == ModelFeatureStatus.available) return;
        if (event.status == ModelFeatureStatus.unavailable) {
          throw const OnDeviceException('モデルを取得できませんでした。');
        }
        onDownloadProgress?.call(event.progress?.clamp(0.0, 1.0));
      }
      _checkCurrent(revision);
      if ((await checkStatus()).status != OnDeviceStatus.available) {
        throw const OnDeviceException('モデルの取得が完了しませんでした。');
      }
      _checkCurrent(revision);
    } finally {
      if (identical(_download, iterator)) _download = null;
      await iterator.cancel();
      if (revision == _revision) onDownloadProgress?.call(null);
    }
  }

  @override
  Future<String> generate(
    String prompt, {
    Map<String, Object>? schema,
    bool bypassAvailabilityCheck = false,
  }) async {
    final revision = _revision;
    // 専用のシステム指示はNano V3以降で使える。指示はテキストに含める。
    final useSchema = schema != null && _usesNativeSchemas;
    final config = GenerationConfig(
      maxTokens: 512,
      temperature: 0.3,
      responseFormat: useSchema ? ResponseFormat.json : ResponseFormat.text,
      schema: useSchema ? schema : null,
      maxRepairAttempts: 0,
    );
    if (bypassAvailabilityCheck && !_useCustomAi) {
      return _generateBypassingAvailability(revision, prompt, config);
    }
    final session = await _ai.createSession(config: config);
    Future<void> closeSession() => session.close();
    try {
      _checkCurrent(revision);
      _closeActiveSession = closeSession;
      final tokens = await _countTokens(session, prompt);
      _checkCurrent(revision);
      if (tokens > 3400) throw const _OnDeviceInputTooLong();
      final response = await session.ask(prompt);
      _checkCurrent(revision);
      return response.text;
    } finally {
      if (identical(_closeActiveSession, closeSession)) {
        _closeActiveSession = null;
      }
      await _release(closeSession());
    }
  }

  Future<String> _generateBypassingAvailability(
    int revision,
    String prompt,
    GenerationConfig config,
  ) async {
    final platform = FlutterDeviceAiPlatform.instance;
    final sessionId = await platform.createSession(config: config);
    Future<void> closeSession() => platform.sessionClose(sessionId);
    try {
      _checkCurrent(revision);
      _closeActiveSession = closeSession;
      final tokens = await _countTokensWith(
        () => platform.sessionCountTokens(sessionId, text: prompt),
        prompt,
      );
      _checkCurrent(revision);
      if (tokens > 3400) throw const _OnDeviceInputTooLong();
      await platform.sessionAddQuery(sessionId, prompt);
      _checkCurrent(revision);
      final response = await platform.sessionGetResponse(
        sessionId,
        config: config,
      );
      _checkCurrent(revision);
      return response.text;
    } finally {
      if (identical(_closeActiveSession, closeSession)) {
        _closeActiveSession = null;
      }
      await _release(closeSession());
    }
  }

  static int _estimateTokens(String prompt) =>
      (prompt.runes.length * 1.2).ceil();

  Future<int> _countTokens(OnDeviceAiSession session, String prompt) =>
      _countTokensWith(() => session.countTokens(text: prompt), prompt);

  Future<int> _countTokensWith(
    Future<int> Function() count,
    String prompt,
  ) async {
    final estimated = _estimateTokens(prompt);
    final pending = count();
    try {
      final nativeCount = await pending.timeout(countTimeout);
      if (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS) {
        return nativeCount > estimated ? nativeCount : estimated;
      }
      return nativeCount;
    } on OnDeviceAiException {
      return estimated;
    } on TimeoutException {
      // 計測が終わる前に生成を始めない。タイムアウト後も計測自体は待つ。
      try {
        await pending;
      } catch (_) {}
      return estimated;
    }
  }

  void cancelPending() {
    _revision++;
    final download = _download;
    final closeSession = _closeActiveSession;
    _download = null;
    _closeActiveSession = null;
    if (download != null) unawaited(_release(download.cancel()));
    if (closeSession != null) unawaited(_release(closeSession()));
  }

  Future<void> _release(Future<void> operation) async {
    try {
      await operation;
    } catch (_) {
      // ネイティブ側の切断後も処理の取り消しは維持する。
    }
  }
}

/// テスト用フェイク（FakeSpeechService と同じく lib 側に置く）。
/// 応答キュー（文字列＝生成結果、Exception＝そのまま投げる）と
/// 呼び出し回数を持ち、状態機械・リトライ・パースを実機なしで検証する。
/// 画面テストでは status=unavailable で「即ルールへ倒れる」状態として使う。
class FakeOnDeviceClient implements OnDeviceTextClient {
  FakeOnDeviceClient({
    this.status = OnDeviceStatus.available,
    List<Object> responses = const [],
    this.responseDelay,
  }) : responses = Queue.of(responses);

  OnDeviceStatus status;
  final Queue<Object> responses;

  /// 生成の応答を遅らせる（整形中画面のテスト用）。
  final Duration? responseDelay;
  int checkCalls = 0;
  int downloadCalls = 0;
  int generateCalls = 0;

  @override
  Future<OnDeviceCheck> checkStatus() async {
    checkCalls++;
    return OnDeviceCheck(status);
  }

  @override
  Future<void> downloadModel() async {
    downloadCalls++;
    status = OnDeviceStatus.available;
  }

  @override
  Future<String> generate(String prompt) async {
    generateCalls++;
    final delay = responseDelay;
    if (delay != null) await Future<void>.delayed(delay);
    if (responses.isEmpty) {
      throw const OnDeviceException('応答キューが空です');
    }
    final next = responses.removeFirst();
    if (next is Exception) throw next;
    return next as String;
  }
}

class OnDeviceException implements Exception {
  final String message;
  const OnDeviceException(this.message);

  @override
  String toString() => message;
}

class _OnDeviceInputTooLong implements Exception {
  const _OnDeviceInputTooLong();
}

/// 端末AIのプロンプトと寛容パース（ホリホリの Prompts と同じ型）。
class AiPrompts {
  /// 整形用プロンプト。内容の変更を禁じ、JSON で整形文だけを返させる。
  static String formatText(String rawText) {
    return '''
あなたは日本語の音声文字起こしを軽く整える係です。次の文を読みやすく整えてください。

厳守すること：
- してよいのは、言い淀み（えーと、あのー等）を消すことと、「、」「。」を打つことだけ。
- 残した言葉は、漢字・かな・語尾も原文のまま一字も変えないこと。
- 言葉を足したり、言い換えたり、要約したりしないこと。
- 句点の無い長い文は、文の終わりに「。」を打って分けること。
- 原文の「。」と、文の順序は変えないこと。「！」「？」は足さないこと。

出力はJSONのみ（コードフェンス禁止）。形式： {"text": "整えた文"}

原文：
$rawText''';
  }

  /// 整形応答のパース。{"text": "..."} から文を取り出す。駄目なら null。
  static String? parseFormattedText(String text) {
    final j = extractJson(text);
    if (j == null) return null;
    final value = j['text'];
    if (value is! String) return null;
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    return trimmed;
  }

  /// 要約の文番号選択用プロンプト。AIには文を生成させず、番号だけ返させる。
  static String selectSummarySentences(
    List<String> sentences, {
    int maxLines = 3,
  }) {
    final numbered = [
      for (var i = 0; i < sentences.length; i++) '$i: ${sentences[i]}',
    ].join('\n');
    return '''
次は、ある人の一日の記録（音声の文字起こし）です。この日の「まとめ」として
ふさわしい文を、最大で$maxLines文まで選んでください。

厳守すること：
- 選ぶのは文の番号だけです。文を新しく作ったり、書き換えたりしないこと。
- 重要な出来事や気持ちが伝わる文を優先すること。

出力はJSONのみ（コードフェンス禁止）。形式： {"sentences": [0, 2]}

記録：
$numbered''';
  }

  /// 整形＋要約選択の統合プロンプト（U3-04）。
  /// 状態確認と生成を1回にまとめ、整形中画面の待ちを半分程度に下げる。
  /// 要約の番号は「AIが整形した文」の通し番号を指す（採用は検証ゲートと
  /// セットであり、ゲートを通らなければ番号もろとも捨ててルールへ倒す）。
  static String formatAndSelect(String rawText, {int maxLines = 3}) {
    return '''
あなたは日本語の音声文字起こしを軽く整える係です。次の手順で処理してください。

手順1：次の文を読みやすく整える。
- してよいのは、言い淀み（えーと、あのー等）を消すことと、「、」「。」を打つことだけ。
- 残した言葉は、漢字・かな・語尾も原文のまま一字も変えないこと。
- 言葉を足したり、言い換えたり、要約したりしないこと。
- 句点の無い長い文は、文の終わりに「。」を打って分けること。
- 原文の「。」と、文の順序は変えないこと。「！」「？」は足さないこと。

手順2：整えた文の中から、この日の「まとめ」としてふさわしい文を最大で$maxLines文まで選び、その通し番号（0から数える）を挙げる。
- 重要な出来事や気持ちが伝わる文を優先すること。

出力はJSONのみ（コードフェンス禁止）。形式： {"text": "整えた文", "sentences": [0, 2]}

原文：
$rawText''';
  }

  /// 統合応答のパース。整形文が取れなければ全体を null（＝再試行）。
  /// 文番号は整形文の文数で範囲を絞る。番号が取れなくても整形文は
  /// 使えるため、その場合は indices = null で成功とする（要約はルールへ）。
  static ({String text, List<int>? indices})? parseFormatAndSelection(
    String text, {
    int maxLines = 3,
  }) {
    final formatted = parseFormattedText(text);
    if (formatted == null) return null;
    final indices = parseSelection(
      text,
      sentenceCount: splitSentences(formatted).length,
      maxLines: maxLines,
    );
    return (text: formatted, indices: indices);
  }

  /// 選択応答のパース。範囲外・重複を除き、元の順序で最大 [maxLines] 件。
  /// 使える番号が1つもなければ null（＝再試行／ルールへ）。
  static List<int>? parseSelection(
    String text, {
    required int sentenceCount,
    int maxLines = 3,
  }) {
    final j = extractJson(text);
    if (j == null) return null;
    final raw = j['sentences'];
    if (raw is! List) return null;
    final seen = <int>{};
    for (final v in raw) {
      if (v is int && v >= 0 && v < sentenceCount) seen.add(v);
    }
    if (seen.isEmpty) return null;
    final ordered = seen.toList()..sort();
    return ordered.take(maxLines).toList();
  }

  /// 寛容なJSON抽出（ホリホリ Prompts.extractJson の移植）。
  /// コードフェンス除去 → 直接デコード → 最初の {...} を括弧対応で拾う。
  static Map<String, dynamic>? extractJson(String text) {
    var t = text.trim();
    if (t.startsWith('```')) {
      t = t.replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '');
      if (t.endsWith('```')) t = t.substring(0, t.length - 3).trim();
    }
    try {
      final direct = jsonDecode(t);
      if (direct is Map<String, dynamic>) return direct;
    } catch (_) {}

    for (var i = 0; i < t.length; i++) {
      if (t.codeUnitAt(i) != 0x7B) continue;
      var depth = 0;
      var inString = false;
      var escaped = false;
      for (var j = i; j < t.length; j++) {
        final code = t.codeUnitAt(j);
        if (inString) {
          if (escaped) {
            escaped = false;
          } else if (code == 0x5C) {
            escaped = true;
          } else if (code == 0x22) {
            inString = false;
          }
          continue;
        }
        if (code == 0x22) {
          inString = true;
        } else if (code == 0x7B) {
          depth++;
        } else if (code == 0x7D) {
          depth--;
          if (depth == 0) {
            try {
              final decoded = jsonDecode(t.substring(i, j + 1));
              if (decoded is Map<String, dynamic>) return decoded;
            } catch (_) {}
            break;
          }
        }
      }
    }
    return null;
  }
}

/// 端末AIバックエンド（状態機械＋リトライ＋probe）。
/// 失敗はすべて例外（[OnDeviceException]）にして呼び出し側へ伝え、
/// 呼び出し側（TextPipeline）がルール整形へ倒す。
class OnDeviceAiBackend {
  final OnDeviceTextClient _client;
  final Duration statusTimeout;
  final Duration downloadTimeout;
  final Duration generateTimeout;

  /// 生成が [OnDeviceAiGenerationException] で失敗したときの再試行までの待機。
  /// AICore は初回呼び出しの初期化で失敗し、少し置くと通ることがある。
  final Duration generationRetryDelay;
  final OnDeviceCheck? Function()? readCachedStatus;
  final void Function(OnDeviceCheck)? writeCachedStatus;
  final void Function()? clearCachedStatus;
  int _revision = 0;

  String? lastError;

  /// 最後に発生したネイティブ生成エラーの詳細（コード＋メッセージ）。
  /// ユーザー向け文面（[lastError]）にはネイティブ例外の生メッセージを
  /// 出さない代わりに、ここへ保全し、診断で理由を追えるようにする。
  String? lastGenerationErrorDetail;
  OnDeviceStatus? lastStatus;
  OnDeviceLifecycle lifecycle = OnDeviceLifecycle.idle;

  OnDeviceAiBackend({
    OnDeviceTextClient? client,
    void Function(double?)? onDownloadProgress,
    this.readCachedStatus,
    this.writeCachedStatus,
    this.clearCachedStatus,
    this.statusTimeout = const Duration(seconds: 6),
    this.downloadTimeout = const Duration(seconds: 120),
    this.generateTimeout = const Duration(seconds: 18),
    this.generationRetryDelay = const Duration(seconds: 1),
  }) : _client =
           client ??
           FlutterOnDeviceClient(onDownloadProgress: onDownloadProgress);

  void _checkCurrent(int revision) {
    if (revision != _revision) throw const AiCancelled();
  }

  void _cancelClient() {
    final client = _client;
    if (client is FlutterOnDeviceClient) client.cancelPending();
  }

  String _describeAiError(Object error, {required String fallback}) {
    if (error is OnDeviceAiUnavailableException) {
      return '$onDeviceModelNameは現在利用できません。';
    }
    if (error is OnDeviceAiUnsupportedException) {
      return 'この端末では$onDeviceModelNameを利用できません。';
    }
    if (error is OnDeviceAiSessionBusyException) {
      return '$onDeviceModelNameが別の処理を実行中です。少し待ってからもう一度お試しください。';
    }
    if (error is OnDeviceAiCancelledException) {
      return '$onDeviceModelNameの処理を中断しました。';
    }
    if (error is OnDeviceAiGenerationException ||
        error is OnDeviceAiStructuredOutputException ||
        error is OnDeviceAiSchemaException) {
      return '$onDeviceModelNameから応答を取得できませんでした。';
    }
    return fallback;
  }

  /// ネイティブ例外の詳細を診断用に整形する（長すぎる場合は切り詰める）。
  static String _nativeErrorDetail(Object error) {
    final raw = error is OnDeviceAiException
        ? '${error.code}: ${error.message}'
        : '$error';
    final trimmed = raw.trim();
    return trimmed.length <= 300 ? trimmed : '${trimmed.substring(0, 300)}…';
  }

  void _recordGenerationError(Object error) {
    if (error is OnDeviceAiException) {
      lastGenerationErrorDetail = _nativeErrorDetail(error);
    }
  }

  Future<void> _prepare(
    int revision, {
    required bool allowDownload,
    bool probeOnCheckFailed = false,
  }) async {
    lifecycle = OnDeviceLifecycle.checking;
    final OnDeviceCheck check;
    final cached = allowDownload ? null : readCachedStatus?.call();
    if (cached != null &&
        (cached.status == OnDeviceStatus.unavailable ||
            cached.status == OnDeviceStatus.needsDownload)) {
      check = cached;
    } else {
      try {
        check = await _client.checkStatus().timeout(statusTimeout);
      } catch (_) {
        if (revision == _revision) clearCachedStatus?.call();
        rethrow;
      }
      _checkCurrent(revision);
      writeCachedStatus?.call(check);
    }
    lastStatus = check.status;
    switch (check.status) {
      case OnDeviceStatus.available:
        break;
      case OnDeviceStatus.needsDownload:
        lifecycle = OnDeviceLifecycle.downloadable;
        if (!allowDownload) {
          throw const OnDeviceException('「設定」の「文の整え方」で準備してください。');
        }
        lifecycle = OnDeviceLifecycle.downloading;
        await _client.downloadModel().timeout(downloadTimeout);
        _checkCurrent(revision);
        lastStatus = OnDeviceStatus.available;
        writeCachedStatus?.call(const OnDeviceCheck(OnDeviceStatus.available));
      case OnDeviceStatus.checkFailed:
        // 状態確認だけが失敗し、生成そのものは通る端末がある
        // （Pixel 10 Pro で実測）。生成経路では availability を挟まない
        // プラットフォーム層で実際に生成を1回試して判定する（probe）。
        if (!probeOnCheckFailed) {
          lifecycle = OnDeviceLifecycle.unavailable;
          throw OnDeviceException(
            '$onDeviceServiceNameの状態を確認できませんでした。'
            '状態が取れなくても生成できる場合があるため、'
            '「設定」の「文の整え方」で「試してみる」を押して確認してください。'
            '${check.message.isEmpty ? '' : '（${check.message}）'}',
          );
        }
        break;
      case OnDeviceStatus.unavailable:
        lifecycle = OnDeviceLifecycle.unavailable;
        throw OnDeviceException(
          check.message.isEmpty ? '端末AIは現在利用できません。' : check.message,
        );
    }
    lifecycle = OnDeviceLifecycle.ready;
  }

  /// 診断：いま使えるか＋理由（生のネイティブ文面は出さない）。
  Future<OnDeviceCheck> diagnose() async {
    try {
      final result = await _client.checkStatus().timeout(statusTimeout);
      lastStatus = result.status;
      writeCachedStatus?.call(result);
      return result;
    } on TimeoutException {
      lastStatus = OnDeviceStatus.checkFailed;
      clearCachedStatus?.call();
      return OnDeviceCheck(
        OnDeviceStatus.checkFailed,
        '$onDeviceServiceNameから時間内に応答がありませんでした。',
      );
    } catch (_) {
      lastStatus = OnDeviceStatus.checkFailed;
      clearCachedStatus?.call();
      return OnDeviceCheck(
        OnDeviceStatus.checkFailed,
        '$onDeviceServiceNameの状態を確認できませんでした。',
      );
    }
  }

  /// モデルの準備（DL）だけを行う。通常フローからは呼ばない。
  Future<OnDeviceCheck> prepareModel() async {
    final revision = ++_revision;
    _cancelClient();
    lastError = null;
    try {
      await _prepare(revision, allowDownload: true);
      return const OnDeviceCheck(OnDeviceStatus.available);
    } on TimeoutException {
      _checkCurrent(revision);
      final phase = lifecycle;
      cancelPending();
      lifecycle = OnDeviceLifecycle.timedOut;
      lastError = switch (phase) {
        OnDeviceLifecycle.checking => '$onDeviceServiceNameから時間内に応答がありませんでした。',
        OnDeviceLifecycle.downloading => '時間内にモデルを取得できませんでした。',
        _ => '端末AIから時間内に応答がありませんでした。',
      };
      throw OnDeviceException(lastError!);
    } on AiCancelled {
      rethrow;
    } catch (error) {
      _checkCurrent(revision);
      final failure = error is OnDeviceException
          ? error
          : OnDeviceException(
              _describeAiError(error, fallback: '端末AIの準備に失敗しました。'),
            );
      lastError = failure.message;
      throw failure;
    }
  }

  /// 診断の「生成を試す」：サンプル文で実際に整形を1回試す。
  /// 成功したら整形結果を返す。モデルのDLはここでも勝手に始めない
  /// （allowDownload は付けない。通常フローと同じ条件で試す）。
  Future<String> verifyGeneration() => generateFormattedText(
    'えーと、今日は3時に田中さんと駅前で待ち合わせて、本を2冊買った。',
  );

  void cancelPending() {
    _revision++;
    lifecycle = OnDeviceLifecycle.cancelled;
    _cancelClient();
  }

  /// 整形：原文を端末AIで軽く整えた文を返す（検証ゲートは呼び出し側）。
  /// 失敗は例外。返る文は「AIの生成文」であり、採用可否はゲートが決める。
  Future<String> generateFormattedText(String rawText) {
    return _generateParsed(
      () => AiPrompts.formatText(rawText),
      (text) => AiPrompts.parseFormattedText(text),
    );
  }

  /// 整形＋要約選択を1回の生成セッションで行う（U3-04 の統合）。
  /// 状態確認（_prepare）も1回で済むため、整形中の待ちの上限が
  /// 従来の直列2回（約48秒）から約24秒へ下がる。
  /// 返る文番号は整形文の文番号。検証ゲートは呼び出し側（パイプライン）。
  Future<({String text, List<int>? indices})> generateFormatAndSelection(
    String rawText, {
    int maxLines = 3,
  }) {
    return _generateParsed(
      () => AiPrompts.formatAndSelect(rawText, maxLines: maxLines),
      (text) => AiPrompts.parseFormatAndSelection(text, maxLines: maxLines),
    );
  }

  /// 要約の文番号選択：AIには番号だけ返させる。失敗は例外。
  Future<List<int>> generateSummarySelection(
    List<String> sentences, {
    int maxLines = 3,
  }) {
    if (sentences.isEmpty) {
      throw const OnDeviceException('選択できる文がありません。');
    }
    return _generateParsed(
      () => AiPrompts.selectSummarySentences(sentences, maxLines: maxLines),
      (text) => AiPrompts.parseSelection(
        text,
        sentenceCount: sentences.length,
        maxLines: maxLines,
      ),
    );
  }

  Future<T> _generateParsed<T>(
    String Function() prompt,
    T? Function(String text) parse, {
    bool allowDownload = false,
  }) async {
    final revision = ++_revision;
    _cancelClient();
    lastError = null;
    lastGenerationErrorDetail = null;
    try {
      await _prepare(
        revision,
        allowDownload: allowDownload,
        probeOnCheckFailed: true,
      );
      final value = await _tryOutput(
        revision,
        prompt,
        parse,
        bypassAvailabilityCheck: lastStatus == OnDeviceStatus.checkFailed,
      ).timeout(generateTimeout);
      if (lastStatus == OnDeviceStatus.checkFailed) {
        // 状態確認は失敗したが生成は通った。生成の成功が事実として
        // 確定なので、状態は「利用可」に昇格させてキャッシュする。
        lastStatus = OnDeviceStatus.available;
        writeCachedStatus?.call(const OnDeviceCheck(OnDeviceStatus.available));
      }
      return value;
    } on TimeoutException {
      _checkCurrent(revision);
      final phase = lifecycle;
      cancelPending();
      lifecycle = OnDeviceLifecycle.timedOut;
      lastError = switch (phase) {
        OnDeviceLifecycle.checking => '$onDeviceServiceNameから時間内に応答がありませんでした。',
        OnDeviceLifecycle.downloading => '時間内にモデルを取得できませんでした。',
        _ => '$onDeviceModelNameから時間内に応答がありませんでした。',
      };
      throw OnDeviceException(lastError!);
    } on AiCancelled {
      rethrow;
    } catch (error) {
      _checkCurrent(revision);
      _recordGenerationError(error);
      final failure = error is OnDeviceException
          ? error
          : OnDeviceException(
              _describeAiError(
                error,
                fallback: '$onDeviceModelNameの処理に失敗しました。',
              ),
            );
      lastError = failure.message;
      throw failure;
    }
  }

  Future<T> _tryOutput<T>(
    int revision,
    String Function() prompt,
    T? Function(String text) parse, {
    bool bypassAvailabilityCheck = false,
  }) async {
    var generationRetried = false;
    // 試行回数の上限：パース再試行込みで最大2周＋生成エラーの再試行1回
    // ＝生成呼び出しは最大3回まで。再試行はパース再試行の枠を消費しない。
    for (var attempt = 0; attempt < 2; attempt++) {
      _checkCurrent(revision);
      try {
        final client = _client;
        final input = prompt();
        final text = client is FlutterOnDeviceClient
            ? await client.generate(
                input,
                bypassAvailabilityCheck: bypassAvailabilityCheck,
              )
            : await client.generate(input);
        _checkCurrent(revision);
        final value = parse(text);
        if (value != null) return value;
      } on _OnDeviceInputTooLong {
        // 整形・選択では入力を縮められない（内容を落とすことになる）ため、
        // 予算縮小の再試行はせず、そのまま失敗として次へ倒す。
        throw OnDeviceException('入力が長すぎるため$onDeviceModelNameで処理できませんでした。');
      } on OnDeviceAiStructuredOutputException {
        // SDKの補修を使わず、既存の生成回数上限でやり直す。
      } on OnDeviceAiGenerationException catch (error) {
        // AICore の初回初期化失敗は、短い待機を挟んだ再試行で通ることが
        // 知られている。理由は診断用に保全してから、全体で1回だけ
        // 再試行する（2回目の失敗はそのまま伝播させ、次候補へ落とす）。
        _recordGenerationError(error);
        if (generationRetried) rethrow;
        generationRetried = true;
        await Future<void>.delayed(generationRetryDelay);
        _checkCurrent(revision);
        attempt--;
      }
    }
    throw OnDeviceException('$onDeviceModelNameから使える形式の応答が返りませんでした。');
  }
}
