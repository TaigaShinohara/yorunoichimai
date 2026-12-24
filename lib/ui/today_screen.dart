import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../core/day_boundary.dart';
import '../core/onboarding.dart';
import '../core/text_formatter.dart';
import '../core/transcript_buffer.dart';
import '../data/journal.dart';
import '../services/on_device_ai.dart';
import '../services/speech_service.dart';
import 'kami_to_akari.dart';
import 'sheet_view.dart';

enum _Phase { idle, recording, processing, review, quiet, saved }

/// 認識に失敗したときの通知文。録音中のエラー・空結果・初期化失敗の
/// すべてで同じ文を出す（N-03：初期化失敗時もこの文で始める）。
const _speechFailureNotice = 'うまく聞き取れなかったみたい。もう一度話すか、文字で書けます。';

/// 音声認識そのものが使えない端末では、文字で書く入口へ案内する。
const _speechUnavailableNotice =
    'うまく聞き取れなかったみたい。この端末では聞き取りが使えなかったので、文字で書けます。';

/// 整形の結果（確認画面へ渡す形）。
class _ProcessResult {
  const _ProcessResult({required this.text, required this.usedAi, required this.indices});
  final String text;
  final bool usedAi;
  final List<int>? indices;
}

/// 今日画面。主役は大きな録音ボタン1つ。
/// 音声が使えない環境では静かモード（第2の入口）へ案内し、導線は壊れない。
/// 認識に失敗したときも、無言で戻らず、その場で伝えて静かモードへ誘導する（I-02）。
class TodayScreen extends StatefulWidget {
  const TodayScreen({
    super.key,
    required this.state,
    required this.onOpenSheet,
    this.visit = 0,
  });

  final AppState state;
  final void Function(String dayKey) onOpenSheet;

  /// 「今日」を開き直すたびに増える数。増えたら、保存後の画面を閉じる。
  final int visit;

  @override
  State<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends State<TodayScreen> {
  _Phase _phase = _Phase.idle;
  String _liveText = '';

  /// 確定セグメントの積み上げ。表示・保存はこのバッファが正本
  /// （エンジンの自動停止／再開で前の文が消えない。v0.1.7）。
  final TranscriptBuffer _buffer = TranscriptBuffer();

  /// 1回の録音セッション全体の上限。listenFor はセッション通算で
  /// この時間に読み替えて管理し、各 listen には残り時間を渡す。
  static const _sessionCap = Duration(minutes: 3);

  /// 自動再開の上限。無音のままエンジン停止→再開を繰り返しても、
  /// 進展（結果の到着）がない再開が続いたら打ち切る。
  static const _maxRestartsWithoutProgress = 5;

  /// セッション全体での自動再開の総上限（暴走防止）。
  static const _maxTotalRestarts = 30;

  int _totalRestarts = 0;
  int _restartsWithoutProgress = 0;
  bool _gotResultSinceListen = false;
  bool _restarting = false;

  /// 再開処理の最中に届いた自動停止通知。飲み込まず、再開が終わった
  /// 直後にもう一度 _onEngineStopped を回して処理する。
  bool _pendingEngineStop = false;

  /// 直近の自動再開の時刻（継ぎ目を小さく見せるため。U3-13）。
  DateTime? _lastRestartAt;

  /// 音声認識の原文そのまま。確認画面で編集しても上書きしない（I-01）。
  String _rawText = '';

  /// パイプライン（端末AI→検証ゲート→ルール）が採用した整形文。
  /// 確認画面の初期値になる。利用者が書き換えたら採用しない。
  String _formattedText = '';

  /// 整形に端末AIが使われたか（検証ゲート通過時のみ true）。
  bool _formatUsedAi = false;

  /// 端末AIが選んだ要約の文番号（_formattedText の文番号）。
  List<int>? _aiSummaryIndices;
  DateTime? _startedAt;
  Timer? _ticker;
  int _elapsedSeconds = 0;
  bool _speechUnavailable = false;
  bool _userStopping = false;
  String? _notice;
  List<String> _chips = const [];
  DateTime? _chipsFetchedAt;
  List<String> _idleChips = const [];
  late final TextEditingController _reviewController;
  late final TextEditingController _quietController;

  /// 認識エラーで確認画面へ進んだ場合に、確認画面の頭へ添える一文（U3-02）。
  bool _speechErrorNoticePending = false;

  /// マイク許可の復帰導線の一文を出すか（U3-15）。
  bool _showPermissionHint = false;

  /// 端末AIの準備ができる旨の一回だけの小さな案内（U3-05）。
  bool _showAiPrepareHint = false;

  /// 認識が全面的に失敗したとき、「音声だけでも残す」導線を出すか（U3-06）。
  bool _showAudioFallback = false;

  /// 音声だけの記録として保存した直後か（保存完了の文面を替える。U3-06）。
  bool _savedAudioOnly = false;

  /// 確認画面で、紙の上の文を直している間か。
  bool _editing = false;

  /// いま保存した1枚の日（6:00を跨いでも、話し始めた日を指す。U3-11）。
  String _savedDayKey = '';

  /// 保存した時点の日。日が変わったら、保存後の画面を閉じる。
  String _savedOn = '';

  /// 音声だけを残す録音中か（認識を併用しない経路。U3-06）。
  bool _audioOnlyMode = false;

  /// 併用録音（MediaRecorder）が動いているか／その保存名（U3-06）。
  bool _recorderActive = false;
  String? _pendingAudioFileName;

  /// このセッションで実際に届いた認識エラーと、その時点で併用録音が
  /// 動いていたか（R-02：端末適応の発動条件の切り分けに使う）。
  String? _sessionSpeechError;
  bool _sessionErrorWithRecorder = false;

  /// 全面失敗の処理が既に走っているか（二重処理の防止）。
  bool _totalFailureHandling = false;

  /// 端末適応が発動した旨を、今日画面で一度だけ知らせる（R-02）。
  /// 表示条件には「いまも適応中か」も含める（同時録音に戻したら
  /// 実態と違う知らせを残さない。R2-01）。
  bool _showParallelAudioNote = false;

  /// いま整形中なのが、どの入口からの処理か（R-03：取消の文言を
  /// 経路の実態に合わせるために持つ）。
  FragmentSource? _processingSource;

  /// このセッションで残せた音声ファイル名（断片へ付ける。U3-06）。
  String? _sessionAudioFileName;

  /// 静かモードの入力開始時刻（断片の時刻の正。U3-11）。
  DateTime? _quietStartedAt;

  /// 整形中の経過表示と取消（U3-04）。
  Timer? _processTicker;
  int _processElapsed = 0;
  int _processSeq = 0;
  bool _processingCancelled = false;

  AppState get _app => widget.state;

  @override
  void initState() {
    super.initState();
    _reviewController = TextEditingController();
    _quietController = TextEditingController();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _app.refreshDevice();
      _loadIdleChips();
      _restorePendingDraft();
      _checkAiPrepareHint();
      _checkParallelAudioNote();
      // 初回の案内の最後で選んだことを、そのまま始める。
      switch (_app.takeStart()) {
        case OnboardingStart.speak:
          unawaited(_startRecording());
        case OnboardingStart.write:
          _openQuiet();
        case OnboardingStart.none:
          break;
      }
    });
  }

  /// 保存後の画面は、開き直すか日が変わったら「話す」画面へ戻す。
  /// 話している途中や書きかけには触らない。
  @override
  void didUpdateWidget(covariant TodayScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_phase != _Phase.saved) return;
    if (widget.visit == oldWidget.visit &&
        _savedOn == dayKeyFor(_app.clock())) {
      return;
    }
    _phase = _Phase.idle;
    unawaited(_loadIdleChips());
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _processTicker?.cancel();
    _reviewController.dispose();
    _quietController.dispose();
    super.dispose();
  }

  void _openQuiet() => setState(() {
        _notice = null;
        _showAudioFallback = false;
        _quietStartedAt = _app.clock();
        _phase = _Phase.quiet;
      });

  /// 案内を見た人の、はじめての1枚か。
  bool get _isFirstSheet =>
      _app.store.onboarding.reached != null &&
      _app.store.sheets.length == 1 &&
      _app.store.sheets.single.fragments.length == 1;

  Future<void> _loadIdleChips() async {
    final chips = await _app.fetchContextChips();
    if (!mounted) return;
    setState(() => _idleChips = chips);
  }

  /// 整形中にアプリが閉じても原文は消えない（U3-04）。
  /// 起動時に下書きが残っていたら、整形からやり直して確認画面へ戻す。
  /// 静かモードの下書きは入力欄へ戻す（本人が保存を決める）。
  Future<void> _restorePendingDraft() async {
    final draft = _app.store.pendingDraft;
    if (draft == null || draft.rawText.trim().isEmpty) return;
    if (_phase != _Phase.idle) return;
    if (draft.source == FragmentSource.quiet) {
      _quietController.text = draft.rawText;
      _quietStartedAt = draft.startedAt;
      setState(() => _phase = _Phase.quiet);
      return;
    }
    _startedAt = draft.startedAt;
    _sessionAudioFileName = draft.audioFileName;
    final result = await _processWithDraft(
      draft.rawText,
      source: draft.source,
      startedAt: draft.startedAt,
    );
    if (!mounted) return;
    _rawText = draft.rawText;
    _showReview(result);
  }

  /// 端末AIのモデルが未準備なら、初回だけ小さく知らせる（U3-05）。
  /// 通知プッシュはしない。状態が取れないときは次回に再挑戦する。
  Future<void> _checkAiPrepareHint() async {
    if (_app.store.aiPrepareHintShown) return;
    final OnDeviceCheck check;
    try {
      check = await _app.onDevice.diagnose();
    } catch (_) {
      return;
    }
    if (!mounted) return;
    switch (check.status) {
      case OnDeviceStatus.needsDownload:
        setState(() => _showAiPrepareHint = true);
        _app.store.aiPrepareHintShown = true;
        await _app.store.save();
      case OnDeviceStatus.available:
      case OnDeviceStatus.unavailable:
        // 準備の要らない状態が確定したら、二度と調べない。
        _app.store.aiPrepareHintShown = true;
        await _app.store.save();
      case OnDeviceStatus.checkFailed:
        break;
    }
  }

  /// 端末適応が発動したまま未通知なら、一度だけ今日画面で知らせる（R-02）。
  /// 知らせたら保留フラグは下ろす（表示自体はこのアプリを開いている間は
  /// 残すが、設定節から同時録音に戻したらその場で消える＝R2-01）。
  /// 保留が残っていても、すでに同時録音へ戻している場合は実態と違う
  /// 知らせになるので出さない（保留だけ下ろす。R2-01）。
  Future<void> _checkParallelAudioNote() async {
    if (!_app.store.parallelAudioNoticePending) return;
    _app.store.parallelAudioNoticePending = false;
    await _app.store.save();
    if (!mounted) return;
    if (_app.store.parallelAudioOk) return;
    setState(() => _showParallelAudioNote = true);
  }

  // --- 音声認識のエラー／状態変化（I-02：握りつぶさない） ---

  void _handleSpeechError(String message) {
    if (!mounted) return;
    if (_phase == _Phase.recording) {
      _ticker?.cancel();
      // エラー時は認識エンジンを明示的に止める（N-03）。
      unawaited(_app.speech.cancel());
      // 自動再開の連鎖も止める（この後は「終わり方」の処理へ一本化する）。
      _userStopping = true;
      // R-02：端末適応の発動条件の切り分けのため、実際に届いたエラーと
      // その時点で併用録音が動いていたかをセッションに残す。
      _sessionSpeechError = message;
      _sessionErrorWithRecorder = _recorderActive;
      if (!_buffer.isEmpty) {
        // U3-02：エラーでも、積み上げた文は破棄しない。
        // 自動停止時と同じく確認画面へ進める（エラーが起きた旨は添える）。
        _speechErrorNoticePending = true;
        unawaited(_finishRecording(callStop: false));
      } else {
        // 文が皆無のときだけ従来の最低保証（音声があれば音声だけ残す）。
        unawaited(_handleRecognitionTotalFailure(fromRecognitionError: true));
      }
    } else if (_phase == _Phase.idle) {
      setState(() {
        _notice = _speechFailureNotice;
      });
    }
  }

  void _handleSpeechStatus(String status) {
    if (!mounted) return;
    // 認識エンジン側の自動停止（pauseFor 到来等）。利用者が止めたので
    // なければ、録音を終えずに自動再開して続きを積み上げる（v0.1.7）。
    if ((status == 'done' || status == 'notListening') &&
        _phase == _Phase.recording &&
        !_userStopping) {
      unawaited(_onEngineStopped());
    }
  }

  /// エンジンが勝手に止まったときの処理。
  /// セッション上限（通算3分）に達していたら通常どおり終える。
  /// 結果が届いていない再開が続く／再開総数が上限を超えたら、
  /// 無限ループにせず、積み上がった文があれば確認へ、無ければ
  /// 失敗通知＋静かモード誘導へ倒す。
  Future<void> _onEngineStopped() async {
    if (!mounted) return;
    if (_phase != _Phase.recording || _userStopping) return;
    if (_restarting) {
      // 再開の listen が戻る前に次の自動停止が届いた場合は保留し、
      // 再開完了後に処理する（通知を飲み込むと録音が止まったままになる）。
      _pendingEngineStop = true;
      return;
    }
    final started = _startedAt;
    final elapsed =
        started == null ? Duration.zero : _app.clock().difference(started);
    if (elapsed >= _sessionCap) {
      await _finishRecording(callStop: false);
      return;
    }
    if (_gotResultSinceListen) {
      _restartsWithoutProgress = 0;
    } else {
      _restartsWithoutProgress++;
    }
    if (_totalRestarts >= _maxTotalRestarts ||
        _restartsWithoutProgress > _maxRestartsWithoutProgress) {
      await _finishRecording(callStop: false);
      return;
    }
    _totalRestarts++;
    _gotResultSinceListen = false;
    _restarting = true;
    // 継ぎ目を小さく見せる（U3-13）。
    _lastRestartAt = _app.clock();
    if (mounted) setState(() {});
    try {
      await _listenOnce();
    } finally {
      _restarting = false;
      if (_pendingEngineStop) {
        _pendingEngineStop = false;
        unawaited(_onEngineStopped());
      }
    }
  }

  void _onSpeechResult(String text, bool isFinal) {
    if (!mounted) return;
    _buffer.add(text, isFinal: isFinal);
    _gotResultSinceListen = true;
    setState(() {
      _liveText = _buffer.text;
    });
  }

  /// 1回分の listen。セッションの残り時間を listenFor に渡す。
  Future<void> _listenOnce() async {
    final started = _startedAt;
    var remaining = _sessionCap;
    if (started != null) {
      remaining = _sessionCap - _app.clock().difference(started);
      if (remaining.isNegative) remaining = const Duration(seconds: 1);
    }
    await _app.speech.listen(
      onResult: _onSpeechResult,
      onError: _handleSpeechError,
      onStatus: _handleSpeechStatus,
      listenFor: remaining,
      pauseFor: PluginSpeechService.defaultPauseFor,
    );
  }

  // --- 併用録音（音声ファイル。U3-06） ---

  /// 認識と並行して音声ファイルを録り始める（この端末で同時利用が
  /// 成立しなかった前歴がある場合は始めない＝認識を優先する）。
  Future<void> _startAudioCapture() async {
    _recorderActive = false;
    _pendingAudioFileName = null;
    if (!_app.store.parallelAudioOk) return;
    final started = _startedAt;
    if (started == null) return;
    final name = 'v-${started.millisecondsSinceEpoch}.m4a';
    final path = _app.audioPathFor(name);
    if (path == null) return;
    final ok = await _app.audio.startRecording(path);
    if (ok) {
      _recorderActive = true;
      _pendingAudioFileName = name;
    }
  }

  /// 併用録音を止める。[keep] が true ならファイルを残して
  /// このセッションの音声として引き継ぐ。
  Future<void> _stopAudioCapture({required bool keep}) async {
    if (!_recorderActive) return;
    _recorderActive = false;
    final name = _pendingAudioFileName;
    _pendingAudioFileName = null;
    if (keep) {
      final ok = await _app.audio.stopRecording();
      if (ok && name != null) _sessionAudioFileName = name;
    } else {
      await _app.audio.cancelRecording();
    }
  }

  Future<void> _startRecording() async {
    setState(() {
      _notice = null;
      _speechUnavailable = false;
      _showPermissionHint = false;
      _showAudioFallback = false;
      _savedAudioOnly = false;
      _speechErrorNoticePending = false;
    });
    // 初回だけ、マイク許可の前に一文を挟む（U3-15）。表示は idle 側。
    if (!_app.store.micIntroShown) {
      _app.store.micIntroShown = true;
      await _app.store.save();
    }
    final available = await _app.speech.initialize(
      onError: _handleSpeechError,
      onStatus: _handleSpeechStatus,
    );
    if (!mounted) return;
    if (!available) {
      // 初期化失敗時も、録音中のエラーと同じ失敗通知文を出す（N-03）。
      // あわせて従来どおり静かモードへの案内も出す。
      // 許可し直す方法への案内も添える（U3-15：復帰導線）。
      setState(() {
        _speechUnavailable = true;
        _notice = _speechFailureNotice;
        _showPermissionHint = true;
      });
      return;
    }
    _app.store.metrics.recordStart(quick: false);
    await _app.store.save();
    _startedAt = _app.clock();
    _elapsedSeconds = 0;
    _liveText = '';
    _buffer.clear();
    _totalRestarts = 0;
    _restartsWithoutProgress = 0;
    _gotResultSinceListen = false;
    _pendingEngineStop = false;
    _lastRestartAt = null;
    _rawText = '';
    _sessionAudioFileName = null;
    _audioOnlyMode = false;
    _sessionSpeechError = null;
    _sessionErrorWithRecorder = false;
    _totalFailureHandling = false;
    _userStopping = false;
    _startElapsedTicker();
    setState(() => _phase = _Phase.recording);
    await _startAudioCapture();
    await _listenOnce();
  }

  void _startElapsedTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        _elapsedSeconds = _app.clock().difference(_startedAt!).inSeconds;
      });
    });
  }

  Future<void> _stopRecording() async {
    if (_audioOnlyMode) {
      await _stopAudioOnlyRecording();
      return;
    }
    _userStopping = true;
    await _app.speech.stop();
    await _finishRecording(callStop: false);
  }

  /// 録音の後処理。結果が空なら無言で戻らず、失敗を伝えて静かモードへ誘導する（I-02）。
  Future<void> _finishRecording({required bool callStop}) async {
    _ticker?.cancel();
    if (callStop) {
      await _app.speech.stop();
    }
    if (!mounted) return;
    // 保存対象はバッファの全文（確定セグメントの積み上げ＋最後の途中結果）。
    final raw = _buffer.text.trim();
    if (raw.isEmpty) {
      // ここに来るのは「エラーは届いていないのに結果が空」の終わり方
      // （利用者が止めた／再開の打ち切り／上限到達）。R-02 の切り分け
      // として、エラー経由とは別の扱いにする。
      await _handleRecognitionTotalFailure(fromRecognitionError: false);
      return;
    }
    await _stopAudioCapture(keep: true);
    if (!mounted) return;
    // 原文はそのまま保持し、整形はパイプライン（端末AI→検証ゲート→
    // ルール整形）に通す。端末AIが使えない／ゲートを通らない場合は
    // ルール整形が最終形になる（最低保証）。
    _rawText = raw;
    final result = await _processWithDraft(
      raw,
      source: FragmentSource.voice,
      startedAt: _startedAt ?? _app.clock(),
    );
    if (!mounted) return;
    _showReview(result);
  }

  /// 同時利用の競合と判断できる認識エラーか（R-02）。
  ///
  /// speech_to_text が Android で返す errorMsg のうち、マイク／音声
  /// まわりの異常（error_audio_error）とクライアント側の異常
  /// （error_client）だけを「同時利用が競合した疑い」とする。
  /// 聞き取り自体は動いていた error_no_match／error_speech_timeout や、
  /// ネットワーク・サーバ系のエラーは競合ではないので対象にしない
  /// （v0.1.8 までは理由を問わず適応が発動していた＝R-02 の指摘）。
  static bool _isContentionSuspectError(String? message) {
    if (message == null) return false;
    return message.contains('error_audio_error') ||
        message.contains('error_client');
  }

  /// 認識が全面的に失敗した（文が皆無）ときの最低保証（U3-06）。
  ///
  /// 終わり方で扱いを分ける（R-02）：
  /// - [fromRecognitionError] が true（認識エラーが実際に届いた）：
  ///   併用録音の音声が残っていれば「音声だけの1枚」として成立させる。
  ///   端末適応は「併用録音が動いている最中に、競合と判断できる種別の
  ///   エラーが届いた」ときだけ発動し、発動したら本人へ一度知らせる
  ///   （戻す手段は振り返りの設定節）。
  /// - false（エラーでない空振り：何も話さず止めた等）：
  ///   無音の「音声だけの断片」は自動保存しない。音声は破棄し、
  ///   完走率にも数えず、失敗通知＋「音声だけでも残す」導線に倒す
  ///   （声を残したい意図がある場合は、そちらの明示的な経路で残せる）。
  Future<void> _handleRecognitionTotalFailure({
    required bool fromRecognitionError,
  }) async {
    if (_totalFailureHandling) return;
    _totalFailureHandling = true;
    _ticker?.cancel();
    if (!fromRecognitionError) {
      await _stopAudioCapture(keep: false);
      await _cancelMetrics();
      if (!mounted) return;
      setState(() {
        _phase = _Phase.idle;
        _notice = _speechFailureNotice;
        _showAudioFallback = _app.audioDirectoryPath != null;
      });
      return;
    }
    final hadRecorder = _recorderActive;
    await _stopAudioCapture(keep: true);
    if (!mounted) return;
    if (hadRecorder &&
        _app.store.parallelAudioOk &&
        _sessionErrorWithRecorder &&
        _isContentionSuspectError(_sessionSpeechError)) {
      // 端末適応：次回からは同時録音をやめ、認識を優先する。
      // 発動は本人へ一度知らせる（保留フラグ→今日画面の小さな知らせ）。
      _app.store.parallelAudioOk = false;
      _app.store.parallelAudioNoticePending = true;
      await _app.store.save();
    }
    final audioName = _sessionAudioFileName;
    if (audioName != null) {
      await _saveAudioOnlyFragment(audioName);
      return;
    }
    await _cancelMetrics();
    if (!mounted) return;
    setState(() {
      _phase = _Phase.idle;
      _notice = _speechFailureNotice;
      _showAudioFallback = _app.audioDirectoryPath != null;
    });
  }

  /// 音声だけの断片を保存して「1枚」を成立させる（U3-06）。
  Future<void> _saveAudioOnlyFragment(String fileName) async {
    final startedAt = _startedAt ?? _app.clock();
    final chips = await _app.fetchContextChips();
    final fragment = Fragment(
      id: 'a-${startedAt.millisecondsSinceEpoch}',
      createdAt: startedAt,
      source: FragmentSource.voice,
      rawText: '',
      audioFileName: fileName,
    );
    await _app.store.addFragment(
      fragment,
      chips: chips,
      chipsFetchedAt: _app.clock(),
    );
    _app.store.metrics.recordSaved(quick: false);
    await _app.store.save();
    _app.touch();
    _sessionAudioFileName = null;
    if (!mounted) return;
    setState(() {
      _savedAudioOnly = true;
      _savedDayKey = dayKeyFor(fragment.createdAt);
      _savedOn = dayKeyFor(_app.clock());
      _phase = _Phase.saved;
    });
    if (_isFirstSheet) unawaited(HapticFeedback.successNotification());
  }

  /// 「音声だけでも残す」：認識を併用せず、声だけを録り直す経路（U3-06）。
  Future<void> _startAudioOnlyRecording() async {
    if (_app.audioDirectoryPath == null) return;
    setState(() {
      _notice = null;
      _showAudioFallback = false;
      _savedAudioOnly = false;
    });
    _app.store.metrics.recordStart(quick: false);
    await _app.store.save();
    _startedAt = _app.clock();
    _elapsedSeconds = 0;
    _audioOnlyMode = true;
    _userStopping = false;
    final name = 'v-${_startedAt!.millisecondsSinceEpoch}.m4a';
    final path = _app.audioPathFor(name);
    final ok = path != null && await _app.audio.startRecording(path);
    if (!mounted) return;
    if (!ok) {
      _audioOnlyMode = false;
      await _cancelMetrics();
      if (!mounted) return;
      setState(() => _notice = _speechFailureNotice);
      return;
    }
    _recorderActive = true;
    _pendingAudioFileName = name;
    _startElapsedTicker();
    setState(() => _phase = _Phase.recording);
  }

  Future<void> _stopAudioOnlyRecording() async {
    _userStopping = true;
    _ticker?.cancel();
    final name = _pendingAudioFileName;
    final ok = await _app.audio.stopRecording();
    _recorderActive = false;
    _pendingAudioFileName = null;
    _audioOnlyMode = false;
    if (ok && name != null) {
      _sessionAudioFileName = name;
      await _saveAudioOnlyFragment(name);
      return;
    }
    await _cancelMetrics();
    if (!mounted) return;
    setState(() {
      _phase = _Phase.idle;
      _notice = _speechFailureNotice;
    });
  }

  // --- 整形（先行保存＋取消＋統合セッション。U3-04） ---

  /// 原文を端末へ先行保存してから整形する。整形中にアプリが閉じても
  /// 原文は下書きとして残る。取消されたらAIの結果は捨て、ルール整形で
  /// そのまま確認へ進む。
  Future<_ProcessResult> _processWithDraft(
    String raw, {
    required FragmentSource source,
    required DateTime startedAt,
  }) async {
    _app.store.pendingDraft = PendingDraft(
      rawText: raw,
      startedAt: startedAt,
      source: source,
      audioFileName:
          source == FragmentSource.voice ? _sessionAudioFileName : null,
    );
    await _app.store.save();
    _processingSource = source;
    final seq = ++_processSeq;
    _processingCancelled = false;
    _processElapsed = 0;
    if (mounted) setState(() => _phase = _Phase.processing);
    _processTicker?.cancel();
    _processTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _processElapsed++);
    });
    final outcome = await _app.formatAndSelect(raw);
    _processTicker?.cancel();
    if (seq != _processSeq || _processingCancelled) {
      // 取消：AIの結果は採用せず、ルール整形で確認へ進む。
      return _ProcessResult(
        text: correctText(raw),
        usedAi: false,
        indices: null,
      );
    }
    return _ProcessResult(
      text: outcome.format.text,
      usedAi: outcome.format.usedAi,
      indices: outcome.summary.indices,
    );
  }

  /// 整形中の取消。端末AIの処理を止め、ルール整形で確認へ進ませる。
  void _cancelProcessing() {
    if (_phase != _Phase.processing) return;
    _processingCancelled = true;
    _processSeq++;
    _app.onDevice.cancelPending();
    setState(() {});
  }

  void _showReview(_ProcessResult result) {
    _formattedText = result.text;
    _formatUsedAi = result.usedAi;
    _aiSummaryIndices = result.indices;
    _reviewController.text = result.text;
    setState(() {
      _phase = _Phase.review;
      _editing = false;
      _chips = const [];
    });
    unawaited(_loadReviewChips());
  }

  Future<void> _loadReviewChips() async {
    // 文脈チップは取れた分だけ。失敗しても0件で成立する。
    final chips = await _app.fetchContextChips();
    if (!mounted) return;
    _chipsFetchedAt = _app.clock();
    setState(() => _chips = chips);
  }

  Future<void> _cancelMetrics() async {
    final started = _startedAt;
    if (started != null) {
      _app.store.metrics.recordCancel(
        quick: false,
        elapsed: _app.clock().difference(started),
      );
      await _app.store.save();
    }
  }

  Future<void> _cancelRecording() async {
    _ticker?.cancel();
    _userStopping = true;
    if (_audioOnlyMode) {
      _audioOnlyMode = false;
      await _app.audio.cancelRecording();
      _recorderActive = false;
      _pendingAudioFileName = null;
    } else {
      await _app.speech.cancel();
      await _stopAudioCapture(keep: false);
    }
    await _cancelMetrics();
    if (!mounted) return;
    setState(() => _phase = _Phase.idle);
  }

  /// 確認画面の表示と保存で共用する断片の組み立て（U3-01）。
  /// 確認画面の要約は、保存後に「1枚」が返すものと同一の経路
  /// （DaySheet.summaryLines）で描くため、ここで作る断片がそのまま
  /// 表示にも保存にも使われる。
  Fragment? _buildReviewFragment({required String id}) {
    if (_rawText.isEmpty) return null;
    // 編集は原文を上書きしない。整えた文と違う場合だけ、別フィールドに保持する（I-01）。
    final corrected = correctText(_rawText);
    final editedInput = _reviewController.text.trim();
    // 端末AIの整形文がそのまま残っている場合だけ、AI整形として保持する。
    // 利用者が書き換えたら、AI整形・AIの文番号選択はどちらも使わない
    // （文対応がずれるため。編集として別フィールドに保持する）。
    final aiKept = _formatUsedAi && editedInput == _formattedText;
    final editedText = (!aiKept && editedInput.isNotEmpty && editedInput != corrected)
        ? editedInput
        : null;
    return Fragment(
      id: id,
      // 断片の時刻は保存時刻でなく、話し始めた時刻を正とする（U3-11）。
      createdAt: _startedAt ?? _app.clock(),
      source: FragmentSource.voice,
      rawText: _rawText,
      editedText: editedText,
      aiFormattedText: aiKept ? _formattedText : null,
      aiSummaryIndices: aiKept ? _aiSummaryIndices : null,
      audioFileName: _sessionAudioFileName,
    );
  }

  Future<void> _saveReview() async {
    final fragment = _buildReviewFragment(
      id: 'f-${_app.clock().millisecondsSinceEpoch}',
    );
    if (fragment == null) return;
    _app.store.pendingDraft = null;
    await _app.store.addFragment(
      fragment,
      chips: _chips,
      chipsFetchedAt: _chipsFetchedAt,
    );
    _app.store.metrics.recordSaved(quick: false);
    await _app.store.save();
    _app.touch();
    _sessionAudioFileName = null;
    _speechErrorNoticePending = false;
    if (!mounted) return;
    setState(() {
      _savedAudioOnly = false;
      _savedDayKey = dayKeyFor(fragment.createdAt);
      _savedOn = dayKeyFor(_app.clock());
      _phase = _Phase.saved;
    });
    if (_isFirstSheet) unawaited(HapticFeedback.successNotification());
  }

  Future<void> _saveQuiet() async {
    final text = _quietController.text.trim();
    if (text.isEmpty) return;
    // 静かモードも音声と同じ整形チェーン（端末AI→検証ゲート→ルール）と
    // 文脈付与を受ける（コンセプト：声を出せない場面でも同じ「1枚」へ）。
    // 時刻は保存時刻でなく、書き始めた時刻を正とする（U3-11）。
    final startedAt = _quietStartedAt ?? _app.clock();
    final result = await _processWithDraft(
      text,
      source: FragmentSource.quiet,
      startedAt: startedAt,
    );
    if (!mounted) return;
    final chips = await _app.fetchContextChips();
    final fragment = Fragment(
      id: 'q-${startedAt.millisecondsSinceEpoch}',
      createdAt: startedAt,
      source: FragmentSource.quiet,
      rawText: text,
      aiFormattedText: result.usedAi ? result.text : null,
      aiSummaryIndices: result.indices,
    );
    _app.store.pendingDraft = null;
    await _app.store.addFragment(
      fragment,
      chips: chips,
      chipsFetchedAt: _app.clock(),
    );
    _app.touch();
    _quietController.clear();
    _quietStartedAt = null;
    if (!mounted) return;
    setState(() {
      _savedAudioOnly = false;
      _savedDayKey = dayKeyFor(fragment.createdAt);
      _savedOn = dayKeyFor(_app.clock());
      _phase = _Phase.saved;
    });
    if (_isFirstSheet) unawaited(HapticFeedback.successNotification());
  }

  @override
  Widget build(BuildContext context) {
    final night = _app.isNight();
    // 話す→確かめる→保存するは、ずっと同じ紙の上で進む。
    // 変わるのは紙の上の中身だけで、紙そのものは動かさない。
    return Padding(
      padding: const EdgeInsets.all(YorunoSpace.m),
      child: PaperCard(
        lit: switch (_phase) {
          _Phase.idle || _Phase.recording || _Phase.processing => true,
          _Phase.review || _Phase.quiet || _Phase.saved => false,
        },
        child: switch (_phase) {
          _Phase.idle => _buildIdle(context, night),
          _Phase.recording => _buildRecording(context),
          _Phase.processing => _buildProcessing(context),
          _Phase.review => _buildReview(context),
          _Phase.quiet => _buildQuiet(context),
          _Phase.saved => _buildSaved(context, night),
        },
      ),
    );
  }

  /// 紙の頭の日付。話し始めた後は、その日の1枚の日付を出す（U3-11）。
  String _dateLabel([DateTime? at]) =>
      formatPaperDate(journalDayFor(at ?? _app.clock()));

  /// 紙の見出し（アプリの言葉）。
  Widget _heading(BuildContext context, String text) => Text(
        text,
        style: Theme.of(context)
            .textTheme
            .headlineSmall
            ?.copyWith(fontWeight: FontWeight.bold),
      );

  Widget _buildIdle(BuildContext context, bool night) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final yesterdayKey =
        dayKeyOf(journalDayFor(_app.clock()).subtract(const Duration(days: 1)));
    final hasYesterday = _app.store.sheetFor(yesterdayKey) != null;
    // 上に言葉、下に灯り。紙に収まらない小さな画面では全体を送れる。
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PaperHead(
                    date: _dateLabel(),
                    trailing: IconButton(
                      key: const ValueKey('night-toggle'),
                      tooltip: night ? '昼の明るさに戻す' : '夜の明るさにする',
                      onPressed: () => _app.setManualNight(!night),
                      // 月や太陽は使わず、灯りの絵だけで示す。
                      icon: Icon(night ? Icons.light : Icons.light_outlined),
                    ),
                  ),
                  const SizedBox(height: YorunoSpace.m),
                  _heading(context, night ? '今日を終わらせる' : '今日のことを、声で'),
                  // 昼の補助は「文脈チップ＋昨日の1枚への入口」だけ（I-09）。
                  // 夜はチップも最小限にし、導線を録音に絞る（I-03）。
                  if (!night && _idleChips.isNotEmpty) ...[
                    const SizedBox(height: YorunoSpace.m),
                    ContextChips(
                      key: const ValueKey('today-chips'),
                      chips: _idleChips,
                    ),
                  ],
                  // 端末適応が発動したら、一度だけ小さく知らせる（R-02）。
                  // 設定で戻したら、表示もその場で消える（R2-01）。
                  if (_showParallelAudioNote && !_app.store.parallelAudioOk) ...[
                    const SizedBox(height: YorunoSpace.m),
                    Text(
                      'この端末では、聞き取りと声の録音を同時にできませんでした。次からは聞き取りを優先します。「設定」から戻せます。',
                      key: const ValueKey('parallel-audio-off-note'),
                      style: small,
                    ),
                  ],
                  if (_notice != null) ...[
                    const SizedBox(height: YorunoSpace.m),
                    _noticeBlock(context),
                  ],
                ],
              ),
              const SizedBox(height: YorunoSpace.l),
              Column(
                children: [
                  // 録音ボタンは提灯の灯り。画面で光るのはここだけ。
                  LanternRecordButton(onTap: _startRecording),
                  const SizedBox(height: YorunoSpace.m),
                  // 初回だけ、マイク許可の前に一文を挟む（U3-15）。
                  if (!_app.store.micIntroShown)
                    Text(
                      'はじめに、マイクの許可を聞かれます。',
                      key: const ValueKey('mic-intro'),
                      textAlign: TextAlign.center,
                      style: small,
                    ),
                  // 文を整える準備ができる間、初回だけ小さく知らせる（U3-05）。
                  if (_showAiPrepareHint)
                    Text(
                      '「設定」の「文の整え方」で、より自然に整える準備ができます。',
                      key: const ValueKey('ai-prepare-hint'),
                      textAlign: TextAlign.center,
                      style: small,
                    ),
                  TextButton.icon(
                    key: const ValueKey('quiet-button'),
                    onPressed: _openQuiet,
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('文字で書く'),
                  ),
                  if (!night && hasYesterday)
                    TextButton.icon(
                      key: const ValueKey('yesterday-button'),
                      onPressed: () => widget.onOpenSheet(yesterdayKey),
                      icon: const Icon(Icons.article_outlined),
                      label: const Text('昨日の1枚'),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 聞き取れなかったときの知らせ。次にできることまで、ひとまとまりで出す。
  Widget _noticeBlock(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      key: const ValueKey('speech-notice'),
      width: double.infinity,
      padding: const EdgeInsets.all(YorunoSpace.m),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: yorunoRadius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _speechUnavailable ? _speechUnavailableNotice : _notice!,
            style: theme.textTheme.bodyMedium,
          ),
          // 許可し直す方法への案内（U3-15：復帰導線）。
          if (_showPermissionHint) ...[
            const SizedBox(height: YorunoSpace.s),
            Text(
              defaultTargetPlatform == TargetPlatform.iOS
                  ? 'マイクと音声認識の許可は、設定 → アプリ → よるの1まい から変えられます。'
                  : 'マイクの許可は、端末の設定 → アプリ → よるの1まい → 権限 から変えられます。',
              key: const ValueKey('permission-hint'),
              style: theme.textTheme.bodySmall,
            ),
          ],
          // 聞き取りができなかった夜に、声だけでも残す導線（U3-06）。
          if (_showAudioFallback) ...[
            const SizedBox(height: YorunoSpace.s),
            OutlinedButton.icon(
              key: const ValueKey('audio-fallback-button'),
              onPressed: _startAudioOnlyRecording,
              icon: const Icon(Icons.mic_outlined),
              label: const Text('声だけ残す'),
            ),
          ],
        ],
      ),
    );
  }

  /// 自動再開の継ぎ目の直後かどうか（U3-13）。
  bool get _justRestarted {
    final at = _lastRestartAt;
    if (at == null) return false;
    return _app.clock().difference(at) < const Duration(seconds: 4);
  }

  Widget _buildRecording(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    final earlyCancel = _elapsedSeconds < 10;
    final time =
        '${_elapsedSeconds ~/ 60}:${(_elapsedSeconds % 60).toString().padLeft(2, '0')}';
    final waiting = _audioOnlyMode || _liveText.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PaperHead(
          date: _dateLabel(_startedAt),
          trailing: Text(time, style: theme.textTheme.bodyLarge),
        ),
        const SizedBox(height: YorunoSpace.m),
        // 話した言葉が、その場で紙に書かれていく。
        // 長くなっても、いま話している最後の行が見えるように下から積む。
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              reverse: true,
              child: Container(
                constraints: BoxConstraints(minHeight: box.maxHeight),
                alignment: Alignment.topLeft,
                child: Text(
                  _audioOnlyMode
                      ? '声だけを残しています'
                      : (_liveText.isEmpty
                          // 最初の1枚だけ、案内での答えに合わせて声をかける。
                          ? (_app.store.sheets.isEmpty
                              ? firstPrompt(_app.store.onboarding.concern)
                              : '話してみて')
                          : _liveText),
                  // 案内はアプリの言葉、話した文は自分の言葉。
                  style: waiting
                      ? theme.textTheme.titleLarge
                          ?.copyWith(color: quietInk(context))
                      : handStyle(context, size: 22),
                ),
              ),
            ),
          ),
        ),
        // 継ぎ目と上限の予告は、静けさを壊さない小ささで（U3-13）。
        if (!_audioOnlyMode && _justRestarted)
          Text(
            '聞き取りを続けています',
            key: const ValueKey('restart-note'),
            textAlign: TextAlign.center,
            style: small,
          ),
        if (_elapsedSeconds >= 150)
          Text(
            'まもなく3分です',
            key: const ValueKey('cap-note'),
            textAlign: TextAlign.center,
            style: small,
          ),
        const SizedBox(height: YorunoSpace.l),
        // 灯りがゆっくり明滅する（呼吸に近い弱い鼓動）。押すと止まる。
        Center(
          child: LanternRecordButton(
            tapKey: const ValueKey('stop-button'),
            onTap: _stopRecording,
            recording: true,
            size: 128,
            icon: Icons.stop_rounded,
            label: '止める',
          ),
        ),
        const SizedBox(height: YorunoSpace.l),
        // 間違えて始めたときのために、はじめの10秒だけ枠を付ける。
        if (earlyCancel)
          OutlinedButton(
            key: const ValueKey('cancel-button'),
            onPressed: _cancelRecording,
            child: const Text('やめる'),
          )
        else
          TextButton(
            key: const ValueKey('cancel-button-late'),
            onPressed: _cancelRecording,
            child: const Text('やめる'),
          ),
      ],
    );
  }

  /// 整形中。端末AI→検証ゲート→ルール整形のパイプラインが走っている間。
  /// どの経路で整えたかは画面に出さない（内部記録だけに残す）。
  /// 原文は先行保存済みで、ここでアプリを閉じても消えない（U3-04）。
  /// 待たずに先へ進む取消も置く（音声＝確認へ／文字＝保存へ。R-03）。
  Widget _buildProcessing(BuildContext context) {
    final theme = Theme.of(context);
    // 文字で書いたときは確認画面がなく、取消しても保存は止まらない
    // （ルール整形でそのまま保存される）。文言を実態に合わせる（R-03）。
    final quiet = _processingSource == FragmentSource.quiet;
    final draft = _app.store.pendingDraft;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PaperHead(date: _dateLabel(draft?.startedAt)),
        const SizedBox(height: YorunoSpace.m),
        // 話した言葉は紙に残したまま、整うのを待つ。
        Expanded(
          child: SingleChildScrollView(
            child: Align(
              alignment: Alignment.topLeft,
              child: Text(
                draft?.rawText ?? '',
                style: handStyle(context, size: 22, quiet: true),
              ),
            ),
          ),
        ),
        const SizedBox(height: YorunoSpace.l),
        const Center(
          child: LanternRecordButton(
            onTap: null,
            recording: true,
            size: 128,
            label: null,
            icon: null,
            semanticsLabel: '整えているところ',
          ),
        ),
        const SizedBox(height: YorunoSpace.l),
        Text(
          '整えているところ…',
          key: const ValueKey('processing-label'),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyLarge,
        ),
        // 長引いたときだけ、待った秒数を見せる。
        if (_processElapsed >= 3)
          Text(
            '$_processElapsed秒',
            key: const ValueKey('processing-elapsed'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
        SizedBox(
          height: 48,
          child: _processingCancelled
              ? null
              : TextButton(
                  key: const ValueKey('processing-cancel'),
                  onPressed: _cancelProcessing,
                  child: Text(quiet ? '待たずに保存する' : '待たずに確認へ進む'),
                ),
        ),
      ],
    );
  }

  /// 確認画面のプレビュー用シート（R-01）。
  /// その日の既存断片＋いま確認中の断片で、保存後の実シートと
  /// 同じ組み立てにする。新しい断片だけで仮組みすると、要約の
  /// 抽出（全断片プール＋AI選択の優先）が保存後と食い違ってしまう。
  DaySheet _previewSheetFor(Fragment preview) {
    final key = dayKeyFor(preview.createdAt);
    final existing = _app.store.sheetFor(key);
    final fragments = <Fragment>[
      if (existing != null) ...existing.fragments,
      preview,
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return DaySheet(dayKey: key, fragments: fragments);
  }

  /// 確認画面。主役は紙に残る言葉と「これで保存」。
  /// 直すのは任意なので、紙の右上に小さく置く（I-05）。
  /// 題と要約は、保存後の「1枚」と同一経路（DaySheet.summaryLines）で
  /// 描く（U3-01：確認で見たものがそのまま保存される）。
  Widget _buildReview(BuildContext context) {
    final theme = Theme.of(context);
    final preview = _buildReviewFragment(id: 'preview');
    final sheet = preview == null ? null : _previewSheetFor(preview);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PaperHead(
          date: _dateLabel(_startedAt),
          trailing: TextButton.icon(
            key: const ValueKey('edit-toggle'),
            onPressed: () => setState(() => _editing = !_editing),
            icon: Icon(_editing ? Icons.check : Icons.edit_outlined),
            label: Text(_editing ? 'できた' : '直す'),
          ),
        ),
        const SizedBox(height: YorunoSpace.m),
        Expanded(
          child: _editing
              ? _paperField(
                  context,
                  key: const ValueKey('review-field'),
                  controller: _reviewController,
                )
              : ListView(
                  children: [
                    // 認識エラーで進んできた場合は、その旨を添える（U3-02）。
                    if (_speechErrorNoticePending) ...[
                      Text(
                        '途中で聞き取りが止まったけれど、話した分は残したよ。',
                        key: const ValueKey('review-error-note'),
                        style: theme.textTheme.bodyMedium,
                      ),
                      const SizedBox(height: YorunoSpace.m),
                    ],
                    if (sheet != null) SheetWords(sheet: sheet),
                    if (_chips.isNotEmpty) ...[
                      const SizedBox(height: YorunoSpace.l),
                      ContextChips(chips: _chips, fetchedAt: _chipsFetchedAt),
                    ],
                  ],
                ),
        ),
        const SizedBox(height: YorunoSpace.m),
        FilledButton(
          key: const ValueKey('save-button'),
          onPressed: _saveReview,
          child: const Text('これで保存'),
        ),
        TextButton(
          onPressed: () async {
            // 保存しない＝下書きも破棄する（先行保存は保存の代わりではない）。
            _app.store.pendingDraft = null;
            await _app.store.save();
            await _cancelMetrics();
            if (!mounted) return;
            setState(() => _phase = _Phase.idle);
          },
          child: const Text('保存しない'),
        ),
      ],
    );
  }

  /// 紙に直接書く欄。枠は置かない。
  Widget _paperField(
    BuildContext context, {
    required Key key,
    required TextEditingController controller,
  }) {
    return TextField(
      key: key,
      controller: controller,
      maxLines: null,
      expands: true,
      autofocus: true,
      textAlignVertical: TextAlignVertical.top,
      decoration: InputDecoration(
        border: InputBorder.none,
        contentPadding: EdgeInsets.zero,
        hintText: '今日のこと',
        hintStyle: Theme.of(context)
            .textTheme
            .titleLarge
            ?.copyWith(fontSize: 20, color: quietInk(context)),
      ),
      style: handStyle(context),
    );
  }

  Widget _buildQuiet(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PaperHead(date: _dateLabel(_quietStartedAt)),
        const SizedBox(height: YorunoSpace.m),
        Expanded(
          child: _paperField(
            context,
            key: const ValueKey('quiet-field'),
            controller: _quietController,
          ),
        ),
        const SizedBox(height: YorunoSpace.m),
        // 何も書いていない間は押せない（押しても無反応、を作らない）。
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _quietController,
          builder: (context, value, _) => FilledButton(
            key: const ValueKey('quiet-save-button'),
            onPressed: value.text.trim().isEmpty ? null : _saveQuiet,
            child: const Text('これで保存'),
          ),
        ),
        TextButton(
          onPressed: () => setState(() => _phase = _Phase.idle),
          child: const Text('戻る'),
        ),
      ],
    );
  }

  /// 保存した。書いた1枚にハンコが押されて、今日が終わる。
  Widget _buildSaved(BuildContext context, bool night) {
    final theme = Theme.of(context);
    final sheet = _app.store.sheetFor(_savedDayKey);
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  PaperHead(date: formatPaperDate(DateTime.parse(_savedDayKey))),
                  const SizedBox(height: YorunoSpace.m),
                  if (sheet != null)
                    Text(sheet.title, style: handStyle(context, size: 28)),
                ],
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: YorunoSpace.l),
                child: Column(
                  children: [
                    const Hanko(stamp: true),
                    const SizedBox(height: YorunoSpace.l),
                    Semantics(
                      liveRegion: true,
                      child: _heading(
                          context, _savedAudioOnly ? '声を残したよ' : '今日は終わり'),
                    ),
                    const SizedBox(height: YorunoSpace.s),
                    Text(
                      _savedAudioOnly
                          ? '聞き取れなかったけれど、声は今日の1枚で聞けます。'
                          : (_isFirstSheet ? 'はじめての1枚が、残りました。' : 'また明日。'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyLarge
                          ?.copyWith(color: quietInk(context)),
                    ),
                  ],
                ),
              ),
              // 夜は「保存したら、それ以上何も開かずに終わる」。
              // 1枚への入口も、今日の画面へ戻るボタンも、夜は出さない（I-03／M-14）。
              // 続きを話したいときは、下の「今日」を押すか、開き直すと戻る。
              Column(
                children: [
                  if (!night) ...[
                    TextButton(
                      onPressed: () => widget.onOpenSheet(_savedDayKey),
                      child: const Text('今日の1枚を見る'),
                    ),
                    TextButton(
                      onPressed: () => setState(() => _phase = _Phase.idle),
                      child: const Text('今日の画面に戻る'),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
