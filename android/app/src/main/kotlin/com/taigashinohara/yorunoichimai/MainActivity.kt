package com.taigashinohara.yorunoichimai

import android.content.Intent
import android.content.IntentFilter
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.os.BatteryManager
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

// 夜仕様の「状態評価」に必要な充電状態を返すための小さな橋渡し。
// battery_plus 等のプラグインに頼らず、BatteryManager の sticky intent から
// 「いま充電中かどうか」だけを読む（充電開始イベントではなく状態）。
//
// あわせて、音声ファイルの録音・再生（U3-06）の橋渡しも持つ。
// speech_to_text は文字起こしだけで音声が残らないため、MediaRecorder で
// 別に録音して端末内に残し、認識が失敗した夜でも「音声だけの1枚」を
// 成立させる。再生は MediaPlayer で最小限（再生／停止）だけ行う。
class MainActivity : FlutterActivity() {
    private var audioChannel: MethodChannel? = null
    private var recorder: MediaRecorder? = null
    private var recorderFile: File? = null
    private var player: MediaPlayer? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "yorunoichimai/device")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isCharging" -> result.success(currentIsCharging())
                    else -> result.notImplemented()
                }
            }
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "yorunoichimai/audio")
        audioChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "startRecording" -> {
                    val path = call.argument<String>("path")
                    result.success(path != null && startRecording(path))
                }
                "stopRecording" -> result.success(stopRecording())
                "cancelRecording" -> {
                    cancelRecording()
                    result.success(null)
                }
                "play" -> {
                    val path = call.argument<String>("path")
                    if (path != null) play(path)
                    result.success(null)
                }
                "stopPlayback" -> {
                    stopPlayback()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onDestroy() {
        cancelRecording()
        stopPlayback()
        super.onDestroy()
    }

    private fun currentIsCharging(): Boolean? {
        val intent: Intent? = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        if (intent == null) return null
        val status = intent.getIntExtra(BatteryManager.EXTRA_STATUS, -1)
        return status == BatteryManager.BATTERY_STATUS_CHARGING ||
            status == BatteryManager.BATTERY_STATUS_FULL
    }

    // --- 録音（MediaRecorder、AAC/m4a） ---

    private fun startRecording(path: String): Boolean {
        cancelRecording()
        return try {
            val file = File(path)
            file.parentFile?.mkdirs()
            val rec = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                MediaRecorder(this)
            } else {
                @Suppress("DEPRECATION")
                MediaRecorder()
            }
            rec.setAudioSource(MediaRecorder.AudioSource.MIC)
            rec.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            rec.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            rec.setAudioEncodingBitRate(64000)
            rec.setAudioSamplingRate(44100)
            rec.setOutputFile(file.absolutePath)
            rec.prepare()
            rec.start()
            recorder = rec
            recorderFile = file
            true
        } catch (e: Exception) {
            // マイク競合（音声認識が使用中）などで開始できない場合は false。
            // 呼び出し側は文字起こしの経路だけで続ける。
            recorder = null
            recorderFile = null
            false
        }
    }

    private fun stopRecording(): Boolean {
        val rec = recorder ?: return false
        recorder = null
        val file = recorderFile
        recorderFile = null
        return try {
            rec.stop()
            rec.release()
            file != null && file.exists() && file.length() > 0
        } catch (e: Exception) {
            try {
                rec.release()
            } catch (_: Exception) {
            }
            // 極端に短い録音は stop で例外になる。その場合はファイルも消す。
            file?.delete()
            false
        }
    }

    private fun cancelRecording() {
        val rec = recorder ?: return
        recorder = null
        val file = recorderFile
        recorderFile = null
        try {
            rec.stop()
        } catch (_: Exception) {
        }
        try {
            rec.release()
        } catch (_: Exception) {
        }
        file?.delete()
    }

    // --- 再生（MediaPlayer） ---

    private fun play(path: String) {
        stopPlayback()
        try {
            val mp = MediaPlayer()
            mp.setDataSource(path)
            mp.setOnCompletionListener {
                stopPlayback()
                audioChannel?.invokeMethod("playbackEnded", null)
            }
            mp.prepare()
            mp.start()
            player = mp
        } catch (e: Exception) {
            player = null
            audioChannel?.invokeMethod("playbackEnded", null)
        }
    }

    private fun stopPlayback() {
        val mp = player ?: return
        player = null
        try {
            if (mp.isPlaying) mp.stop()
        } catch (_: Exception) {
        }
        try {
            mp.release()
        } catch (_: Exception) {
        }
    }
}
