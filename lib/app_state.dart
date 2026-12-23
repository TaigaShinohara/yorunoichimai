import 'dart:async';

import 'package:flutter/foundation.dart';

import 'core/night_mode.dart';
import 'core/onboarding.dart';
import 'core/text_pipeline.dart';
import 'data/journal.dart';
import 'data/weather.dart';
import 'services/audio_service.dart';
import 'services/device_service.dart';
import 'services/on_device_ai.dart';
import 'services/speech_service.dart';

/// アプリ全体の状態。画面はこれだけを見て描く。
class AppState extends ChangeNotifier {
  AppState({
    required this.store,
    required this.speech,
    required this.weather,
    this.device = const DeviceService(),
    DateTime Function()? clock,
    OnDeviceAiBackend? onDevice,
    TextPipeline? pipeline,
    AudioService? audio,
    this.audioDirectoryPath,
  })  : clock = clock ?? DateTime.now,
        audio = audio ?? NativeAudioService() {
    // 端末AIの状態キャッシュは JournalStore（端末内JSON）に持つ。
    // unavailable／needsDownload の確定状態だけが再確認の省略に使われる
    // （読み出し側の _prepare がその2状態だけを見る）。
    this.onDevice = onDevice ??
        OnDeviceAiBackend(
          onDownloadProgress: (p) => aiDownloadProgress.value = p,
          readCachedStatus: () {
            final name = store.onDeviceCachedStatus;
            if (name == null) return null;
            final status = OnDeviceStatus.values.asNameMap()[name];
            if (status == null) return null;
            return OnDeviceCheck(status, store.onDeviceCachedMessage ?? '');
          },
          writeCachedStatus: (check) {
            store.onDeviceCachedStatus = check.status.name;
            store.onDeviceCachedMessage = check.message;
            unawaited(store.save());
          },
          clearCachedStatus: () {
            store.onDeviceCachedStatus = null;
            store.onDeviceCachedMessage = null;
            unawaited(store.save());
          },
        );
    this.pipeline = pipeline ?? TextPipeline(backend: this.onDevice);
  }

  final JournalStore store;
  final SpeechService speech;
  final WeatherService weather;
  final DeviceService device;
  final DateTime Function() clock;

  /// 音声ファイルの録音・再生（U3-06）。
  final AudioService audio;

  /// 音声ファイルの置き場（アプリ文書フォルダの絶対パス）。
  /// テスト等で未設定の場合は録音しない（文字起こし経路のみ）。
  final String? audioDirectoryPath;

  /// 音声ファイルの絶対パスを組み立てる（保存名は相対名で持つ）。
  String? audioPathFor(String? fileName) {
    final dir = audioDirectoryPath;
    if (dir == null || fileName == null) return null;
    return '$dir/audio/$fileName';
  }

  /// 端末AIバックエンド（状態機械）。診断節とパイプラインが使う。
  late final OnDeviceAiBackend onDevice;

  /// 整形・要約選択のパイプライン（端末AI→ルール）。
  late final TextPipeline pipeline;

  /// モデルDLの進捗（0.0〜1.0、DL中でなければ null）。診断節が表示する。
  final ValueNotifier<double?> aiDownloadProgress = ValueNotifier(null);

  bool? _isCharging;

  /// 最後に確認した充電状態（取れなければ null）。
  bool? get isCharging => _isCharging;

  /// いま夜仕様かどうか（状態評価）。
  bool isNight([DateTime? at]) {
    return evaluateNightMode(
      now: at ?? clock(),
      isCharging: _isCharging,
      manualOverride: store.manualNightOverride,
      manualSetAt: store.manualNightSetAt,
      nightStartHour: store.settings.nightStartHour,
    );
  }

  /// 文脈チップを取得する。観測地点は個人設定に合わせる（U3-07）。
  Future<List<String>> fetchContextChips() {
    final place = store.settings.weatherPlace;
    weather.latitude = place.latitude;
    weather.longitude = place.longitude;
    return weather.fetchChips();
  }

  /// 充電状態を読み直して再評価する。
  Future<void> refreshDevice() async {
    _isCharging = await device.isCharging();
    notifyListeners();
  }

  /// 手動切替（その夜＝翌6:00まで有効）。
  Future<void> setManualNight(bool night) async {
    store.manualNightOverride = night;
    store.manualNightSetAt = clock();
    await store.save();
    notifyListeners();
  }

  /// 原文を整える（端末AI→検証ゲート→ルール）。経路は内部記録へ残す。
  Future<FormatOutcome> formatText(String rawText) async {
    final outcome = await pipeline.format(rawText);
    store.addAiRecord(AiProcessingRecord(
      at: clock(),
      kind: 'format',
      route: outcome.route,
      detail: outcome.detail,
    ));
    await store.save();
    return outcome;
  }

  /// 要約の文番号を選ぶ（端末AI→ルール）。経路は内部記録へ残す。
  Future<SummaryOutcome> selectSummary(List<String> sentences) async {
    final outcome = await pipeline.selectSummary(sentences);
    store.addAiRecord(AiProcessingRecord(
      at: clock(),
      kind: 'summary',
      route: outcome.route,
      detail: outcome.detail,
    ));
    await store.save();
    return outcome;
  }

  /// 整形＋要約選択を1セッションでまとめて行う（U3-04 の統合経路）。
  /// 経路は整形・要約の2件として内部記録へ残す。
  Future<CombinedOutcome> formatAndSelect(String rawText) async {
    final outcome = await pipeline.formatAndSelect(rawText);
    store.addAiRecord(AiProcessingRecord(
      at: clock(),
      kind: 'format',
      route: outcome.format.route,
      detail: outcome.format.detail,
    ));
    store.addAiRecord(AiProcessingRecord(
      at: clock(),
      kind: 'summary',
      route: outcome.summary.route,
      detail: outcome.summary.detail,
    ));
    await store.save();
    return outcome;
  }

  /// 「あとで整える」（U3-08）：保存済みの断片のうち、まだ端末AIで
  /// 整えられていない最新のものを1件だけ整え直す。
  /// 戻り値は利用者向けの一言。対象が無ければその旨を返す。
  Future<String> reformatLatestPendingFragment() async {
    Fragment? target;
    for (final sheet in store.sheets) {
      for (final f in sheet.fragments) {
        if (f.rawText.trim().isEmpty) continue;
        if (f.editedText != null) continue;
        if (f.aiFormattedText != null) continue;
        if (target == null || f.createdAt.isAfter(target.createdAt)) {
          target = f;
        }
      }
    }
    if (target == null) return '整え直せる記録はありません。';
    final outcome = await formatAndSelect(target.rawText);
    if (!outcome.format.usedAi) {
      return 'いまは整え直せなかったよ。また今度試してね。';
    }
    target.aiFormattedText = outcome.format.text;
    target.aiSummaryIndices = outcome.summary.indices;
    await store.save();
    notifyListeners();
    return 'この前の記録を整え直したよ。';
  }

  /// 初回の案内を終えた後、今日画面が最初にすること。
  OnboardingStart _start = OnboardingStart.none;

  /// 最初にすることを一度だけ受け取る。
  OnboardingStart takeStart() {
    final start = _start;
    _start = OnboardingStart.none;
    return start;
  }

  /// 初回の案内を終える。スキップも「あとで」も完了として扱う。
  Future<void> finishOnboarding(
    OnboardingStart start, {
    OnboardingPage? skippedAt,
  }) async {
    if (store.onboarding.done) return;
    store.onboarding
      ..version = onboardingVersion
      ..skippedAt = skippedAt;
    _start = start;
    notifyListeners();
    await store.save();
  }

  void touch() => notifyListeners();
}
