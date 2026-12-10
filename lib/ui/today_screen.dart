import 'dart:async';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/day_boundary.dart';
import '../core/text_formatter.dart';
import '../core/transcript_buffer.dart';
import '../data/journal.dart';
import '../services/on_device_ai.dart';
import '../services/speech_service.dart';
import 'kami_to_akari.dart';

enum _Phase { idle, recording, processing, review, quiet, saved }

/// 認識に失敗したときの通知文。録音中のエラー・空結果・初期化失敗の
/// すべてで同じ文を出す（N-03：初期化失敗時もこの文で統一する）。
const _speechFailureNotice =
    'うまく聞き取れなかったみたい。もう一度話すか、静かモードで書くこともできます。';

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
  });

  final AppState state;
  final void Function(String dayKey) onOpenSheet;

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
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _processTicker?.cancel();
    _reviewController.dispose();
    _quietController.dispose();
    super.dispose();
  }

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
      _phase = _Phase.saved;
    });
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
    setState(() => _phase = _Phase.saved);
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
    setState(() => _phase = _Phase.saved);
  }

  @override
  Widget build(BuildContext context) {
    final night = _app.isNight();
    return AnimatedContainer(
      // 動きを減らす設定のときは地の切替も即時にする（M-07）。
      duration: MediaQuery.of(context).disableAnimations
          ? Duration.zero
          : const Duration(milliseconds: 400),
      // 地は和紙（夜は夜の紙）。紙目はその上にごく薄く敷く。
      color: night ? YorunoColors.nightPaper : YorunoColors.washi,
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(painter: PaperGrainPainter(night: night)),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
              child: switch (_phase) {
                _Phase.idle => _buildIdle(context, night),
                _Phase.recording => _buildRecording(context, night),
                _Phase.processing => _buildProcessing(context, night),
                _Phase.review => _buildReview(context, night),
                _Phase.quiet => _buildQuiet(context, night),
                _Phase.saved => _buildSaved(context, night),
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildIdle(BuildContext context, bool night) {
    final theme = Theme.of(context);
    // 文字は墨一色（夜は暖かい紙白）。階層は大きさと太さだけ。
    final ink = theme.colorScheme.onSurface;
    final yesterdayKey =
        dayKeyOf(journalDayFor(_app.clock()).subtract(const Duration(days: 1)));
    final hasYesterday = _app.store.sheetFor(yesterdayKey) != null;
    return SingleChildScrollView(
      child: Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            TextButton.icon(
              key: const ValueKey('night-toggle'),
              onPressed: () => _app.setManualNight(!night),
              icon: Icon(night ? Icons.wb_sunny_outlined : Icons.nightlight_round,
                  color: ink),
              label: Text(night ? '昼仕様に戻す' : '夜仕様にする', style: TextStyle(color: ink)),
            ),
          ],
        ),
        const SizedBox(height: 20),
        Text(
          night ? '今日を終わらせる' : '今日のことを、声で',
          style: theme.textTheme.titleLarge?.copyWith(color: ink),
        ),
        // 夜は「今日を終わらせる」の一言だけ。副文は昼だけ出す（M-10）。
        if (!night) ...[
          const SizedBox(height: 8),
          Text(
            '書かなくていい。話せば今日は終わる',
            style: theme.textTheme.bodyMedium?.copyWith(color: ink.withValues(alpha: 0.75)),
          ),
        ],
        const SizedBox(height: 24),
        // 録音ボタンは提灯の灯り。画面で光るのはここだけ。
        LanternRecordButton(onTap: _startRecording),
        // 初回だけ、マイク許可の前に一文を挟む（U3-15）。
        if (!_app.store.micIntroShown) ...[
          const SizedBox(height: 6),
          Text(
            'はじめてのときは、マイクの許可を聞かれます。',
            key: const ValueKey('mic-intro'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: ink),
          ),
        ],
        // 端末AIの準備ができる間、初回だけ小さく知らせる（U3-05）。
        if (_showAiPrepareHint) ...[
          const SizedBox(height: 12),
          Text(
            '端末AIの準備ができます（振り返りの「端末AI」から）。',
            key: const ValueKey('ai-prepare-hint'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: ink),
          ),
        ],
        // 端末適応が発動したら、一度だけ小さく知らせる（R-02）。
        // 戻す手段は振り返りの設定節にあることを添える。
        // 設定節から同時録音に戻したら、表示もその場で消える（R2-01）。
        if (_showParallelAudioNote && !_app.store.parallelAudioOk) ...[
          const SizedBox(height: 12),
          Text(
            'この端末では、聞き取りと声の同時録音がうまくいかなかったので、次からは聞き取りを優先します。振り返りの「設定」から、同時録音に戻せます。',
            key: const ValueKey('parallel-audio-off-note'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(color: ink),
          ),
        ],
        if (_speechUnavailable) ...[
          const SizedBox(height: 20),
          Text(
            'この端末では音声認識が使えなかったので、文字で書く入口を用意しています。',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: ink),
          ),
        ],
        if (_notice != null) ...[
          const SizedBox(height: 20),
          Container(
            key: const ValueKey('speech-notice'),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: theme.colorScheme.errorContainer,
              // 角丸はアプリの言語（4px）に揃える（M-03）。
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              _notice!,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
          ),
          // 許可し直す方法への案内（U3-15：復帰導線）。
          if (_showPermissionHint) ...[
            const SizedBox(height: 10),
            Text(
              'マイクの許可が必要なときは、端末の設定 → アプリ → よるの1まい → 権限 から許可できます。',
              key: const ValueKey('permission-hint'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: ink),
            ),
          ],
          // 聞き取りができなかった夜に、声だけでも残す導線（U3-06）。
          if (_showAudioFallback) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const ValueKey('audio-fallback-button'),
              onPressed: _startAudioOnlyRecording,
              icon: Icon(Icons.mic_outlined, color: ink),
              label: Text('音声だけでも残す', style: TextStyle(color: ink)),
            ),
          ],
        ],
        const SizedBox(height: 24),
        TextButton.icon(
          key: const ValueKey('quiet-button'),
          onPressed: () => setState(() {
            _notice = null;
            _showAudioFallback = false;
            _quietStartedAt = _app.clock();
            _phase = _Phase.quiet;
          }),
          icon: Icon(Icons.edit_outlined, color: ink),
          label: Text('静かモード（文字で書く）', style: TextStyle(color: ink)),
        ),
        // 昼の補助は「文脈チップ＋昨日の1枚への入口」だけ（I-09）。
        // 夜はチップも最小限にし、導線を録音に絞る（I-03）。
        if (!night && _idleChips.isNotEmpty) ...[
          const SizedBox(height: 16),
          // 出典はチップと同格にせず、小さな注記へ弱める（M-04）。
          ContextChips(
            key: const ValueKey('today-chips'),
            chips: _idleChips,
            centered: true,
          ),
        ],
        if (!night && hasYesterday)
          TextButton(
            key: const ValueKey('yesterday-button'),
            onPressed: () => widget.onOpenSheet(yesterdayKey),
            child: const Text('昨日の1枚'),
          ),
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

  Widget _buildRecording(BuildContext context, bool night) {
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onSurface;
    final earlyCancel = _elapsedSeconds < 10;
    return Column(
      children: [
        const SizedBox(height: 24),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.fiber_manual_record, color: theme.colorScheme.primary, size: 16),
            const SizedBox(width: 8),
            Text(
              _audioOnlyMode
                  ? '声だけを残しています $_elapsedSeconds秒'
                  : '聞き取り中 $_elapsedSeconds秒',
              style: theme.textTheme.titleMedium?.copyWith(color: ink),
            ),
          ],
        ),
        // 継ぎ目と上限の予告は、静けさを壊さない小ささで（U3-13）。
        if (!_audioOnlyMode && _justRestarted) ...[
          const SizedBox(height: 6),
          Text(
            '聞き取りを続けています',
            key: const ValueKey('restart-note'),
            style: theme.textTheme.bodySmall?.copyWith(color: ink),
          ),
        ],
        if (_elapsedSeconds >= 150) ...[
          const SizedBox(height: 6),
          Text(
            'まもなく3分です。話し終えたら「止める」を押してね',
            key: const ValueKey('cap-note'),
            style: theme.textTheme.bodySmall?.copyWith(color: ink),
          ),
        ],
        const SizedBox(height: 24),
        // 録音中は灯りがゆっくり明滅する（呼吸に近い弱い鼓動）。
        const LanternRecordButton(onTap: null, recording: true, size: 128, label: null),
        const SizedBox(height: 24),
        Expanded(
          child: SingleChildScrollView(
            child: Text(
              _audioOnlyMode
                  ? '声だけを残しています。話し終えたら「止める」を押してね。'
                  : (_liveText.isEmpty ? '話してみて' : _liveText),
              style: theme.textTheme.bodyLarge?.copyWith(color: ink),
            ),
          ),
        ),
        if (earlyCancel) ...[
          SizedBox(
            width: double.infinity,
            height: 64,
            child: OutlinedButton(
              key: const ValueKey('cancel-button'),
              onPressed: _cancelRecording,
              // 括弧書きは開発側の都合の説明なので出さない（M-11）。大きさは変えない。
              child: const Text('やめる', style: TextStyle(fontSize: 18)),
            ),
          ),
          const SizedBox(height: 12),
        ],
        SizedBox(
          width: double.infinity,
          height: 64,
          child: FilledButton(
            key: const ValueKey('stop-button'),
            onPressed: _stopRecording,
            child: const Text('止める', style: TextStyle(fontSize: 20)),
          ),
        ),
        if (!earlyCancel) ...[
          const SizedBox(height: 8),
          TextButton(
            key: const ValueKey('cancel-button-late'),
            onPressed: _cancelRecording,
            child: const Text('やめる'),
          ),
        ],
        const SizedBox(height: 8),
      ],
    );
  }

  /// 整形中。端末AI→検証ゲート→ルール整形のパイプラインが走っている間。
  /// どの経路で整えたかは画面に出さない（内部記録だけに残す）。
  /// 原文は先行保存済みで、ここでアプリを閉じても消えない（U3-04）。
  /// 待たずに先へ進む取消も置く（音声＝確認へ／静かモード＝保存へ。R-03）。
  Widget _buildProcessing(BuildContext context, bool night) {
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onSurface;
    // 静かモードには確認画面がなく、取消しても保存は止まらない
    // （ルール整形でそのまま保存される）。文言を実態に合わせる（R-03）。
    final quiet = _processingSource == FragmentSource.quiet;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const LanternRecordButton(onTap: null, recording: true, size: 128, label: null),
        const SizedBox(height: 24),
        Text(
          '整えているところ…',
          key: const ValueKey('processing-label'),
          style: theme.textTheme.titleMedium?.copyWith(color: ink),
        ),
        const SizedBox(height: 8),
        Text(
          _processingCancelled
              ? (quiet
                  ? 'いつもの整え方で、そのまま保存します'
                  : 'いつもの整え方で、確認へ進みます')
              : '$_processElapsed秒',
          key: const ValueKey('processing-elapsed'),
          style: theme.textTheme.bodySmall?.copyWith(color: ink),
        ),
        const SizedBox(height: 16),
        if (!_processingCancelled)
          TextButton(
            key: const ValueKey('processing-cancel'),
            onPressed: _cancelProcessing,
            child: Text(quiet ? '待たずに保存する' : '待たずに確認へ進む'),
          ),
      ],
    );
  }

  /// 確認画面。主役は「要約」と「これで保存」。
  /// 編集は任意の折りたたみに下げ、体験の中心を「話す→保存」に戻す（I-05）。
  /// 要約の表示は、保存後の「1枚」と同一経路（DaySheet.summaryLines）で
  /// 描く（U3-01：確認で見た要約がそのまま保存される）。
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

  Widget _buildReview(BuildContext context, bool night) {
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onSurface;
    final preview = _buildReviewFragment(id: 'preview');
    final summary = preview == null
        ? const <SheetSummaryLine>[]
        : _previewSheetFor(preview).summaryLines();
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('今日の1枚（下書き）', style: theme.textTheme.titleLarge?.copyWith(color: ink)),
          // 認識エラーで進んできた場合は、その旨を添える（U3-02）。
          if (_speechErrorNoticePending) ...[
            const SizedBox(height: 8),
            Text(
              '途中で聞き取りが止まったけれど、話した分は残したよ。',
              key: const ValueKey('review-error-note'),
              style: theme.textTheme.bodyMedium?.copyWith(color: ink),
            ),
          ],
          const SizedBox(height: 12),
          Text('要約（発話からの抽出）', style: theme.textTheme.titleMedium?.copyWith(color: ink)),
          const SizedBox(height: 6),
          if (summary.isEmpty)
            Text('（要約できる文がありませんでした）', style: TextStyle(color: ink))
          else
            for (final line in summary)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text('・${line.text}',
                    style: theme.textTheme.bodyLarge?.copyWith(color: ink)),
              ),
          if (_chips.isNotEmpty) ...[
            const SizedBox(height: 12),
            ContextChips(chips: _chips),
          ],
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            height: 60,
            child: FilledButton(
              key: const ValueKey('save-button'),
              onPressed: _saveReview,
              child: const Text('これで保存', style: TextStyle(fontSize: 19)),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '原文はそのまま残ります。直した場合は、整えた本文として別に残します。',
            style: theme.textTheme.bodySmall?.copyWith(color: ink),
          ),
          const SizedBox(height: 12),
          Material(
            type: MaterialType.transparency,
            child: ExpansionTile(
            key: const ValueKey('edit-toggle'),
            title: Text('文を直す（任意）', style: TextStyle(color: ink)),
            children: [
              TextField(
                key: const ValueKey('review-field'),
                controller: _reviewController,
                maxLines: 6,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(border: OutlineInputBorder()),
                style: TextStyle(color: ink),
              ),
              const SizedBox(height: 8),
            ],
            ),
          ),
          Center(
            child: TextButton(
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
          ),
        ],
      ),
    );
  }

  Widget _buildQuiet(BuildContext context, bool night) {
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onSurface;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('静かモード', style: theme.textTheme.titleLarge?.copyWith(color: ink)),
        const SizedBox(height: 8),
        Text('声を出せない夜のための入口です。書いた内容も同じ「1枚」に入ります。',
            style: theme.textTheme.bodySmall?.copyWith(color: ink)),
        const SizedBox(height: 12),
        Expanded(
          child: TextField(
            key: const ValueKey('quiet-field'),
            controller: _quietController,
            maxLines: null,
            expands: true,
            autofocus: true,
            textAlignVertical: TextAlignVertical.top,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              hintText: '今日のこと',
            ),
            style: TextStyle(color: ink),
          ),
        ),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          height: 60,
          child: FilledButton(
            key: const ValueKey('quiet-save-button'),
            onPressed: _saveQuiet,
            child: const Text('保存', style: TextStyle(fontSize: 19)),
          ),
        ),
        Center(
          child: TextButton(
            onPressed: () => setState(() => _phase = _Phase.idle),
            child: const Text('戻る'),
          ),
        ),
      ],
    );
  }

  Widget _buildSaved(BuildContext context, bool night) {
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onSurface;
    final todayKey = dayKeyFor(_app.clock());
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.check_circle_outline, size: 72, color: theme.colorScheme.primary),
        const SizedBox(height: 16),
        Text(
          _savedAudioOnly ? '声を残したよ' : '保存したよ',
          style: theme.textTheme.headlineSmall?.copyWith(color: ink),
        ),
        const SizedBox(height: 8),
        Text(
          _savedAudioOnly
              ? '聞き取りはできなかったけれど、声は「今日の1枚」に残っています。'
              : '今日は終わり。また明日。',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(color: ink),
        ),
        // 夜は「保存したら、それ以上何も開かずに終わる」。
        // 1枚への入口も、今日の画面へ戻るボタンも、夜は出さない（I-03／M-14）。
        // 移動が要るときは下部ナビが常にあるので、行き止まりにはならない。
        if (!night) ...[
          const SizedBox(height: 24),
          TextButton(
            onPressed: () => widget.onOpenSheet(todayKey),
            child: const Text('今日の1枚を見る'),
          ),
          TextButton(
            onPressed: () => setState(() => _phase = _Phase.idle),
            child: const Text('今日の画面に戻る'),
          ),
        ],
      ],
    );
  }
}
