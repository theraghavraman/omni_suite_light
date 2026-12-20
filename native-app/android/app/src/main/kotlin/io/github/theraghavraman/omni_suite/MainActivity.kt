package io.github.theraghavraman.omni_suite

import android.media.MediaCodecList
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.SonicAudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.Presentation
import androidx.media3.effect.SpeedChangeEffect
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.math.abs

/**
 * Native services the Dart side calls on Android: video encoding with Media3 Transformer,
 * which drives the phone's MediaCodec video chip. Cutting, speed changes and resizing
 * happen in the same pass.
 */
@OptIn(UnstableApi::class)
class MainActivity : FlutterActivity() {
    private val handler = Handler(Looper.getMainLooper())
    private var transformer: Transformer? = null
    private var pending: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "omni/native")
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                // Media3 reads most containers; anything it can't is retried through FFmpeg.
                "videoReadable" -> result.success(true)
                "encodeVideo" -> {
                    val args = call.arguments as? Map<*, *>
                    if (args == null) {
                        result.error("bad_args", "No video settings were given.", null)
                    } else {
                        try {
                            encode(args, channel, result)
                        } catch (e: Exception) {
                            clearJob()
                            result.error("video_failed", e.message ?: "The conversion could not start.", null)
                        }
                    }
                }
                "cancelVideo" -> {
                    transformer?.cancel()
                    val waiting = pending
                    clearJob()
                    waiting?.error("video_failed", "Cancelled.", null)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun clearJob() {
        transformer = null
        pending = null
    }

    private fun encode(args: Map<*, *>, channel: MethodChannel, result: MethodChannel.Result) {
        if (transformer != null) {
            result.error("busy", "Another video is still being converted.", null)
            return
        }
        val input = args["input"] as String
        val output = args["output"] as String
        val start = (args["start"] as Number?)?.toDouble()
        val end = (args["end"] as Number?)?.toDouble()
        val speed = (args["speed"] as Number?)?.toFloat() ?: 1f
        val mute = args["mute"] as Boolean? ?: false
        val height = (args["height"] as Number?)?.toInt()
        val bitrate = (args["bitrate"] as Number?)?.toInt() ?: 4_000_000

        val clipping = MediaItem.ClippingConfiguration.Builder()
        if (start != null && start > 0) clipping.setStartPositionMs((start * 1000).toLong())
        if (end != null) clipping.setEndPositionMs((end * 1000).toLong())
        val item = MediaItem.Builder()
            .setUri(Uri.fromFile(File(input)))
            .setClippingConfiguration(clipping.build())
            .build()

        val videoEffects = mutableListOf<Effect>()
        val audioProcessors = mutableListOf<AudioProcessor>()
        if (abs(speed - 1f) > 0.0001f) {
            videoEffects.add(SpeedChangeEffect(speed))
            audioProcessors.add(SonicAudioProcessor().apply {
                setSpeed(speed)
                setPitch(1f)
            })
        }
        if (height != null) videoEffects.add(Presentation.createForHeight(height))

        val edited = EditedMediaItem.Builder(item)
            .setRemoveAudio(mute)
            .setEffects(Effects(audioProcessors, videoEffects))
            .build()

        val encoderFactory = DefaultEncoderFactory.Builder(applicationContext)
            .setRequestedVideoEncoderSettings(VideoEncoderSettings.Builder().setBitrate(bitrate).build())
            .setEnableFallback(true)
            .build()

        File(output).delete()
        val job = Transformer.Builder(applicationContext)
            .setVideoMimeType(MimeTypes.VIDEO_H264)
            .setAudioMimeType(MimeTypes.AUDIO_AAC)
            .setEncoderFactory(encoderFactory)
            .addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                    val reply = pending ?: return
                    clearJob()
                    val name = exportResult.videoEncoderName ?: ""
                    reply.success(mapOf("hardware" to isHardwareEncoder(name), "encoder" to name))
                }

                override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                    val reply = pending ?: return
                    clearJob()
                    File(output).delete()
                    reply.error("video_failed", exportException.message ?: "The conversion stopped.", exportException.errorCode.toString())
                }
            })
            .build()
        transformer = job
        pending = result
        job.start(edited, output)

        val progress = ProgressHolder()
        handler.postDelayed(object : Runnable {
            override fun run() {
                if (transformer !== job) return
                if (job.getProgress(progress) == Transformer.PROGRESS_STATE_AVAILABLE) {
                    channel.invokeMethod("videoProgress", progress.progress / 100.0)
                }
                handler.postDelayed(this, 250)
            }
        }, 250)
    }

    private fun isHardwareEncoder(name: String): Boolean {
        if (name.isEmpty()) return false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val info = MediaCodecList(MediaCodecList.ALL_CODECS).codecInfos.firstOrNull { it.name == name }
            if (info != null) return info.isHardwareAccelerated
        }
        val lower = name.lowercase()
        return !(lower.startsWith("omx.google.") || lower.startsWith("c2.android.") || lower.contains(".sw."))
    }
}
