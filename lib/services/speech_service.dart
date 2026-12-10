import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// 音声認識の抽象。画面とテストはこの interface だけを見る。
abstract class SpeechService {
  /// 認識が使える状態にできるか（権限・サービスの有無）。
  /// 初期化の段階で起きたエラー／状態変化も [onError]／[onStatus] へ流す。
  Future<bool> initialize({
    void Function(String message)? onError,
    void Function(String status)? onStatus,
  });

  /// 聞き取り開始。[onResult] には途中結果と最終結果が届く。
  /// 認識エラーは [onError]、自動停止などの状態変化は [onStatus]
  /// （'listening' / 'notListening' / 'done'）へ必ず届ける（I-02）。
  /// [listenFor] はこの1回の listen の上限、[pauseFor] は無音が続いたら
  /// エンジンが自動停止するまでの時間。セッション全体の管理（自動再開や
  /// 通算上限）は呼び出し側（今日画面）が行う。
  Future<void> listen({
    required void Function(String text, bool isFinal) onResult,
    required void Function(String message) onError,
    void Function(String status)? onStatus,
    Duration? listenFor,
    Duration? pauseFor,
  });

  /// 止めて最終結果を確定する。
  Future<void> stop();

  /// 破棄する（保存しない）。
  Future<void> cancel();

  bool get isListening;
}

/// 端末の音声認識（speech_to_text）実装。
/// プラグインの onError / onStatus は initialize 時に登録する仕様なので、
/// ハンドラを保持しておき、届いたものを握りつぶさず画面側へ転送する（I-02）。
class PluginSpeechService implements SpeechService {
  PluginSpeechService([SpeechToText? stt]) : _stt = stt ?? SpeechToText();

  final SpeechToText _stt;
  bool _initialized = false;
  void Function(String message)? _errorHandler;
  void Function(String status)? _statusHandler;

  @override
  Future<bool> initialize({
    void Function(String message)? onError,
    void Function(String status)? onStatus,
  }) async {
    if (onError != null) _errorHandler = onError;
    if (onStatus != null) _statusHandler = onStatus;
    if (_initialized) return true;
    try {
      _initialized = await _stt.initialize(
        onError: (SpeechRecognitionError error) {
          _errorHandler?.call(error.errorMsg);
        },
        onStatus: (String status) {
          _statusHandler?.call(status);
        },
      );
      return _initialized;
    } catch (e) {
      _errorHandler?.call('$e');
      return false;
    }
  }

  /// 無音が続いてエンジンが自動停止するまでの既定値。
  /// 寝る前に考えながら話す使い方では5秒は短く、文の途中で切れて
  /// 体感精度を大きく下げていたため10秒に延ばした（v0.1.7）。
  /// 自動停止しても画面側が自動再開して積み上げるので、長めでも実害はない。
  static const defaultPauseFor = Duration(seconds: 10);

  @override
  Future<void> listen({
    required void Function(String text, bool isFinal) onResult,
    required void Function(String message) onError,
    void Function(String status)? onStatus,
    Duration? listenFor,
    Duration? pauseFor,
  }) async {
    _errorHandler = onError;
    if (onStatus != null) _statusHandler = onStatus;
    try {
      await _stt.listen(
        onResult: (SpeechRecognitionResult result) {
          onResult(result.recognizedWords, result.finalResult);
        },
        listenOptions: SpeechListenOptions(
          partialResults: true,
          listenMode: ListenMode.dictation,
          localeId: 'ja_JP',
          listenFor: listenFor ?? const Duration(minutes: 3),
          pauseFor: pauseFor ?? defaultPauseFor,
          // autoPunctuation は speech_to_text では iOS でのみ効く設定で、
          // Android では無視される。害はないので有効にしておき、iOS 側の
          // 句読点付与に任せる（Android の句読点は認識サービス側の既定動作）。
          autoPunctuation: true,
          // onDevice は強制しない。Pixel の既定の認識サービス（ネットワーク
          // 併用）の方が日本語精度が高い前提で、端末側の選択に任せる。
          onDevice: false,
        ),
      );
    } catch (e) {
      onError('$e');
    }
  }

  @override
  Future<void> stop() => _stt.stop();

  @override
  Future<void> cancel() => _stt.cancel();

  @override
  bool get isListening => _stt.isListening;
}

/// テスト用フェイク。利用可否と結果を差し替えられる。
/// [failWithError] を渡すと listen の直後にそのエラーを届ける（I-02の回帰用）。
///
/// [segments] を渡すと「セグメント脚本モード」になる：listen のたびに
/// 次のセグメントを途中結果→最終結果の順で届け、最後に 'done'
/// （エンジンの自動停止）を通知する。これで「複数セグメント＋途中自動停止
/// →画面側の自動再開」のシナリオを通しでテストできる（v0.1.7）。
/// セグメントを使い切った後は、[doneWhenExhausted] が true なら
/// 結果なしで即 'done' を返し続け（再開が進展しないケースの再現）、
/// false なら聞き取り中のまま黙る（利用者が「止める」を押す想定）。
/// 脚本モードの届け出は、実機のプラットフォーム通知と同じく
/// 非同期（マイクロタスク）で行う。
class FakeSpeechService implements SpeechService {
  FakeSpeechService({
    this.available = true,
    this.scriptedText = '今日は買い物に行った。',
    this.failWithError,
    this.segments,
    this.doneWhenExhausted = false,
    this.errorAfterSegments,
  });

  final bool available;
  final String scriptedText;
  final String? failWithError;

  /// セグメント脚本（null なら従来モード）。
  final List<String>? segments;

  /// 脚本モードで、この件数のセグメントを届けた後にエラーを届ける
  /// （U3-02 の回帰用：「途中まで話した後にエラー」を再現する）。
  /// エラー文は [failWithError]（無ければ 'error_no_match'）。
  final int? errorAfterSegments;

  /// 脚本を使い切った後の listen で、結果なしの 'done' を返すか。
  final bool doneWhenExhausted;

  bool _listening = false;
  int _segmentIndex = 0;

  /// stop()/cancel() が呼ばれた回数（N-03 の回帰テスト用）。
  int stopCalls = 0;
  int cancelCalls = 0;

  /// listen() が呼ばれた回数と、最後に渡されたオプション（再開回帰用）。
  int listenCalls = 0;
  Duration? lastListenFor;
  Duration? lastPauseFor;

  void Function(String text, bool isFinal)? _onResult;

  @override
  Future<bool> initialize({
    void Function(String message)? onError,
    void Function(String status)? onStatus,
  }) async =>
      available;

  @override
  Future<void> listen({
    required void Function(String text, bool isFinal) onResult,
    required void Function(String message) onError,
    void Function(String status)? onStatus,
    Duration? listenFor,
    Duration? pauseFor,
  }) async {
    listenCalls++;
    lastListenFor = listenFor;
    lastPauseFor = pauseFor;
    final error = failWithError;
    if (error != null && segments == null) {
      _listening = false;
      onError(error);
      onStatus?.call('done');
      return;
    }
    _listening = true;
    _onResult = onResult;
    onStatus?.call('listening');
    final script = segments;
    if (script == null) {
      onResult(scriptedText, false);
      return;
    }
    // 脚本モード：実機同様に非同期で届ける（再開チェーンが同期再入しない）。
    Future.microtask(() {
      if (!_listening) return;
      final errorAt = errorAfterSegments;
      if (errorAt != null && _segmentIndex >= errorAt) {
        // 途中まで話した後にエラー（U3-02 の再現）。
        _listening = false;
        onError(failWithError ?? 'error_no_match');
        return;
      }
      if (_segmentIndex < script.length) {
        final segment = script[_segmentIndex++];
        onResult(segment, false);
        onResult(segment, true);
        _listening = false;
        onStatus?.call('done');
      } else if (doneWhenExhausted) {
        _listening = false;
        onStatus?.call('done');
      }
      // 脚本が尽きて doneWhenExhausted でなければ聞き取り中のまま。
    });
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    _listening = false;
    // 脚本モードでは最終結果は listen 中に届け済みなので、stop では足さない。
    if (segments == null) {
      _onResult?.call(scriptedText, true);
    }
  }

  @override
  Future<void> cancel() async {
    cancelCalls++;
    _listening = false;
  }

  @override
  bool get isListening => _listening;
}
