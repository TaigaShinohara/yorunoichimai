/// 音声ファイルの録音・再生の抽象（U3-06）。
///
/// speech_to_text は文字起こしだけで、音声そのものは残らない。
/// コンセプトの最低保証「録音は失わない」を成立させるため、録音は
/// ネイティブ側（Android は MediaRecorder）で別に取り、端末内に残す。
/// 画面とテストはこの interface だけを見る（Fake は本ファイル末尾）。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 声そのものを残せる端末か。iOS は録音のネイティブ側が未実装のため、
/// 声を残す導線と設定を出さない（文字起こしは使える）。
bool get canKeepVoice => defaultTargetPlatform == TargetPlatform.android;

abstract class AudioService {
  /// [path] へ録音を開始する。マイクが取れず開始できない場合は false
  /// （呼び出し側は文字起こしだけの従来経路で続ける）。
  Future<bool> startRecording(String path);

  /// 録音を止める。ファイルが残っていれば true。
  Future<bool> stopRecording();

  /// 録音を破棄する（ファイルも消す）。
  Future<void> cancelRecording();

  bool get isRecording;

  /// [path] の再生を開始する。終わったら [onPlaybackEnded] が呼ばれる。
  Future<void> play(String path);

  /// 再生を止める。
  Future<void> stopPlayback();

  bool get isPlaying;

  /// 再生が自然に終わったときの通知（UI の表示戻し用）。
  void Function()? onPlaybackEnded;
}

/// ネイティブ実装。Android は MainActivity の MethodChannel
/// （MediaRecorder／MediaPlayer）へ橋渡しする。
/// iOS はネイティブ側が未実装のため、呼び出しは false／no-op に倒れる
/// （成立範囲は FIX_v0.1.8 に記録）。
class NativeAudioService implements AudioService {
  NativeAudioService([MethodChannel? channel])
      : _channel = channel ?? const MethodChannel('yorunoichimai/audio') {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'playbackEnded') {
        _playing = false;
        onPlaybackEnded?.call();
      }
      return null;
    });
  }

  final MethodChannel _channel;
  bool _recording = false;
  bool _playing = false;

  @override
  void Function()? onPlaybackEnded;

  @override
  Future<bool> startRecording(String path) async {
    try {
      final ok = await _channel.invokeMethod<bool>('startRecording', {
        'path': path,
      });
      _recording = ok ?? false;
      return _recording;
    } catch (_) {
      // マイク競合などで開始できない場合は、文字起こし経路を優先して続ける。
      _recording = false;
      return false;
    }
  }

  @override
  Future<bool> stopRecording() async {
    if (!_recording) return false;
    _recording = false;
    try {
      return await _channel.invokeMethod<bool>('stopRecording') ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> cancelRecording() async {
    if (!_recording) return;
    _recording = false;
    try {
      await _channel.invokeMethod<void>('cancelRecording');
    } catch (_) {}
  }

  @override
  bool get isRecording => _recording;

  @override
  Future<void> play(String path) async {
    try {
      await _channel.invokeMethod<void>('play', {'path': path});
      _playing = true;
    } catch (_) {
      _playing = false;
    }
  }

  @override
  Future<void> stopPlayback() async {
    if (!_playing) return;
    _playing = false;
    try {
      await _channel.invokeMethod<void>('stopPlayback');
    } catch (_) {}
  }

  @override
  bool get isPlaying => _playing;
}

/// テスト用フェイク。録音・再生の呼び出しを記録し、実ファイルには触らない。
/// [startOk] が false なら「マイクが取れず録音できない端末」を再現する。
class FakeAudioService implements AudioService {
  FakeAudioService({this.startOk = true});

  final bool startOk;
  bool _recording = false;
  bool _playing = false;

  int startCalls = 0;
  int stopCalls = 0;
  int cancelCalls = 0;
  int playCalls = 0;
  String? lastRecordPath;
  String? lastPlayPath;

  @override
  void Function()? onPlaybackEnded;

  @override
  Future<bool> startRecording(String path) async {
    startCalls++;
    lastRecordPath = path;
    _recording = startOk;
    return startOk;
  }

  @override
  Future<bool> stopRecording() async {
    stopCalls++;
    final was = _recording;
    _recording = false;
    return was;
  }

  @override
  Future<void> cancelRecording() async {
    cancelCalls++;
    _recording = false;
  }

  @override
  bool get isRecording => _recording;

  @override
  Future<void> play(String path) async {
    playCalls++;
    lastPlayPath = path;
    _playing = true;
  }

  @override
  Future<void> stopPlayback() async {
    _playing = false;
  }

  @override
  bool get isPlaying => _playing;

  /// テストから再生終了を再現する。
  void simulatePlaybackEnded() {
    _playing = false;
    onPlaybackEnded?.call();
  }
}
