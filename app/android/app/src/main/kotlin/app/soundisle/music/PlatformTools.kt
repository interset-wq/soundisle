package app.soundisle.music

import android.app.Activity
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Android platform codec bridge for the toolbox.
 *
 * Decodes audio with MediaExtractor/MediaCodec and writes PCM WAV or AAC M4A
 * through MediaCodec/MediaMuxer. Trimming, fades, channel mixing and sample
 * rate conversion run on device without shipping ffmpeg.
 */
class PlatformTools(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, "app.soundisle/tools")
    private val main = Handler(Looper.getMainLooper())
    private val executor = Executors.newSingleThreadExecutor()
    private val active = ConcurrentHashMap<String, AtomicBoolean>()

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "capabilities" -> result.success(capabilities())
            "inspect" -> {
                val path = call.argument<String>("path") ?: ""
                Thread {
                    try {
                        val info = inspect(path)
                        main.post { result.success(info) }
                    } catch (error: ToolFailure) {
                        main.post { result.error(error.kind, error.message, null) }
                    } catch (error: Throwable) {
                        main.post { result.error("io", error.message ?: "无法读取媒体信息", null) }
                    }
                }.start()
            }
            "stageInput" -> {
                val path = call.argument<String>("path") ?: ""
                Thread {
                    try {
                        val staged = stageInput(path)
                        main.post { result.success(staged) }
                    } catch (error: ToolFailure) {
                        main.post { result.error(error.kind, error.message, null) }
                    } catch (error: Throwable) {
                        main.post { result.error("io", error.message ?: "无法读取所选文件", null) }
                    }
                }.start()
            }
            "execute" -> execute(call, result)
            "cancel" -> {
                val id = call.argument<String>("id") ?: ""
                active[id]?.set(true)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun execute(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id") ?: ""
        val kind = call.argument<String>("kind") ?: ""
        val input = call.argument<String>("input") ?: ""
        val outputPath = call.argument<String>("outputPath") ?: ""
        val rawOptions = call.argument<Map<*, *>>("options") ?: emptyMap<String, Any>()
        val options = rawOptions.entries.associate { "${it.key}" to it.value }
        if (id.isBlank() || kind.isBlank() || input.isBlank() || outputPath.isBlank()) {
            result.error("io", "缺少转码参数", null)
            return
        }
        val cancel = AtomicBoolean(false)
        active[id] = cancel
        executor.execute {
            try {
                val notes = processJob(id, kind, input, outputPath, options, cancel)
                main.post { result.success(mapOf("notes" to notes)) }
            } catch (error: CanceledFailure) {
                deleteQuietly(outputPath)
                main.post { result.error("canceled", "已取消", null) }
            } catch (error: ToolFailure) {
                deleteQuietly(outputPath)
                main.post { result.error(error.kind, error.message, null) }
            } catch (error: Throwable) {
                deleteQuietly(outputPath)
                main.post { result.error("io", error.message ?: "平台编解码失败", null) }
            } finally {
                active.remove(id)
            }
        }
    }

    private fun reportProgress(id: String, value: Double) {
        main.post {
            runCatching {
                channel.invokeMethod("progress", mapOf("id" to id, "progress" to value))
            }
        }
    }

    private fun processJob(
        id: String,
        kind: String,
        input: String,
        outputPath: String,
        options: Map<String, Any?>,
        cancel: AtomicBoolean,
    ): List<String> {
        val format = (options["format"] as? String)?.lowercase()?.trim().orEmpty()
        if (format != "m4a" && format != "wav") {
            throw ToolFailure("unsupported", "平台编解码器仅支持输出 M4A (AAC) 或 WAV")
        }
        if (kind != "convert" && kind != "trim" && kind != "extract") {
            throw ToolFailure("unsupported", "不支持的工具类型")
        }
        if (!input.startsWith("content://") && !File(input).exists()) {
            throw ToolFailure("io", "输入文件不存在")
        }
        val output = File(outputPath)
        output.parentFile?.mkdirs()
        deleteQuietly(outputPath)

        val bitrate = intOption(options, "bitrateKbps", 192).coerceIn(32, 320)
        val requestedRate = intOption(options, "sampleRate", 0)
        val channelMode = (options["channels"] as? String)?.lowercase() ?: "keep"
        val fadeInMs = intOption(options, "fadeInMs", 0).coerceAtLeast(0)
        val fadeOutMs = intOption(options, "fadeOutMs", 0).coerceAtLeast(0)
        val requestedTrack = intOption(options, "track", 0)
        val startMs = intOption(options, "startMs", 0).coerceAtLeast(0)
        var endMs = intOption(options, "endMs", 0)

        val extractor = openExtractor(input)
        var decoder: MediaCodec? = null
        var pipeline: PcmPipeline? = null
        try {
            val audioTracks = mutableListOf<Int>()
            for (i in 0 until extractor.trackCount) {
                val mime = extractor.getTrackFormat(i).getString(MediaFormat.KEY_MIME).orEmpty()
                if (mime.startsWith("audio/")) audioTracks.add(i)
            }
            val ordinal = if (kind == "extract") requestedTrack else 0
            if (ordinal < 0 || ordinal >= audioTracks.size) {
                throw ToolFailure(
                    "unsupported",
                    if (audioTracks.isEmpty()) "该文件没有音频轨道" else "所选音轨不存在",
                )
            }
            val trackIndex = audioTracks[ordinal]
            val trackFormat = extractor.getTrackFormat(trackIndex)
            val mime = trackFormat.getString(MediaFormat.KEY_MIME).orEmpty()
            val durationMs = mediaDurationMs(input, trackFormat)
            if (kind == "trim") {
                if (endMs <= startMs) throw ToolFailure("unsupported", "选区为空")
                if (durationMs > 0 && startMs >= durationMs) {
                    throw ToolFailure("unsupported", "开始时间超出音频时长")
                }
                if (durationMs > 0 && endMs > durationMs) endMs = durationMs.toInt()
            }

            extractor.selectTrack(trackIndex)
            decoder = try {
                MediaCodec.createDecoderByType(mime)
            } catch (_: Throwable) {
                throw ToolFailure("unsupported", "设备缺少 $mime 解码器")
            }
            decoder.configure(trackFormat, null, null, 0)
            decoder.start()

            val progress = ProgressReporter(
                durationMs = if (durationMs > 0) durationMs else endMs.toLong(),
                kind = kind,
                startMs = startMs,
                endMs = endMs,
            ) { value -> reportProgress(id, value) }
            pipeline = PcmPipeline(
                kind = kind,
                startMs = startMs,
                endMs = endMs,
                fadeInMs = fadeInMs,
                fadeOutMs = fadeOutMs,
                requestedRate = requestedRate,
                channelMode = channelMode,
                cancel = { cancel.get() },
            ) { sampleRate, channels ->
                if (format == "wav") {
                    WavSink(output, sampleRate, channels)
                } else {
                    AacSink(output, bitrate, sampleRate, channels) { cancel.get() }
                }
            }

            val info = MediaCodec.BufferInfo()
            var inputDone = false
            var outputDone = false
            var idleLoops = 0
            while (!outputDone) {
                if (cancel.get()) throw CanceledFailure()
                var progressed = false
                if (!inputDone) {
                    val inIndex = decoder.dequeueInputBuffer(10_000)
                    if (inIndex >= 0) {
                        val buffer = decoder.getInputBuffer(inIndex)
                            ?: throw ToolFailure("io", "无法读取解码输入缓冲")
                        buffer.clear()
                        val sampleSize = try {
                            extractor.readSampleData(buffer, 0)
                        } catch (_: Throwable) {
                            throw ToolFailure("corrupt", "输入文件损坏或无法解析")
                        }
                        if (sampleSize < 0) {
                            decoder.queueInputBuffer(
                                inIndex, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                            )
                            inputDone = true
                        } else {
                            val pts = extractor.sampleTime
                            decoder.queueInputBuffer(
                                inIndex, 0, sampleSize, if (pts < 0) 0 else pts, 0,
                            )
                            extractor.advance()
                        }
                        progressed = true
                    }
                }
                val outIndex = decoder.dequeueOutputBuffer(info, 10_000)
                when {
                    outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        pipeline.configure(decoder.outputFormat)
                        progressed = true
                    }
                    outIndex >= 0 -> {
                        val buffer = decoder.getOutputBuffer(outIndex)
                        val outputFormat = decoder.outputFormat
                        if (buffer != null && info.size > 0) {
                            buffer.position(0)
                            buffer.limit(info.size)
                            val pcm = pipeline.process(buffer, outputFormat)
                            progress.advance(pipeline.decodedSourceFrames, pipeline.sourceSampleRate)
                            if (pcm != null && pcm.second > 0) {
                                pipeline.sink()?.write(pcm.first, pcm.second)
                            }
                        } else {
                            pipeline.configure(outputFormat)
                        }
                        decoder.releaseOutputBuffer(outIndex, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) {
                            outputDone = true
                        }
                        progressed = true
                    }
                }
                if (!progressed) {
                    idleLoops++
                    if (idleLoops > 15_000) throw ToolFailure("corrupt", "解码超时或输入文件损坏")
                    Thread.sleep(2)
                } else {
                    idleLoops = 0
                }
            }
            if (cancel.get()) throw CanceledFailure()
            val sink = pipeline.sink()
            if (sink == null) throw ToolFailure("corrupt", "无法解码音频数据")
            val tail = pipeline.flush()
            if (tail != null && tail.second > 0) sink.write(tail.first, tail.second)
            sink.finish()
            if (!output.exists() || output.length() <= 0L) {
                throw ToolFailure("io", "没有生成输出文件")
            }
            progress.complete()
            return listOf("平台编解码器不写入标题与内嵌封面标签")
        } catch (error: Throwable) {
            try { pipeline?.abortSink() } catch (_: Throwable) {}
            deleteQuietly(outputPath)
            if (error is ToolFailure) throw error
            if (error is CanceledFailure) throw error
            throw ToolFailure("io", error.message ?: "平台编解码失败")
        } finally {
            try { decoder?.stop() } catch (_: Throwable) {}
            try { decoder?.release() } catch (_: Throwable) {}
            try { extractor.release() } catch (_: Throwable) {}
        }
    }

    private fun mediaDurationMs(path: String, format: MediaFormat): Long {
        val fromFormat = try {
            if (format.containsKey(MediaFormat.KEY_DURATION)) {
                format.getLong(MediaFormat.KEY_DURATION) / 1000L
            } else 0L
        } catch (_: Throwable) {
            0L
        }
        if (fromFormat > 0) return fromFormat
        val retriever = MediaMetadataRetriever()
        return try {
            if (path.startsWith("content://")) {
                retriever.setDataSource(activity, Uri.parse(path))
            } else {
                retriever.setDataSource(path)
            }
            retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull() ?: 0L
        } catch (_: Throwable) {
            0L
        } finally {
            try { retriever.release() } catch (_: Throwable) {}
        }
    }

    private fun inspect(path: String): Map<String, Any?> {
        if (path.isBlank()) throw ToolFailure("io", "缺少文件路径")
        if (!path.startsWith("content://") && !File(path).exists()) {
            throw ToolFailure("io", "文件不存在")
        }
        val retriever = MediaMetadataRetriever()
        var title = ""
        var durationMs = 0L
        try {
            if (path.startsWith("content://")) {
                retriever.setDataSource(activity, Uri.parse(path))
            } else {
                retriever.setDataSource(path)
            }
            title = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_TITLE).orEmpty()
            durationMs = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                ?.toLongOrNull() ?: 0L
        } finally {
            try { retriever.release() } catch (_: Throwable) {}
        }
        val tracks = mutableListOf<Map<String, Any>>()
        val extractor = openExtractor(path)
        try {
            var ordinal = 0
            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME).orEmpty()
                if (!mime.startsWith("audio/")) continue
                val track = mutableMapOf<String, Any>(
                    "index" to ordinal,
                    "codec" to codecName(mime),
                )
                if (format.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                    track["channels"] = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                }
                if (format.containsKey(MediaFormat.KEY_BIT_RATE)) {
                    val bitrate = format.getInteger(MediaFormat.KEY_BIT_RATE)
                    if (bitrate > 0) track["bitrateKbps"] = bitrate / 1000
                }
                if (format.containsKey(MediaFormat.KEY_LANGUAGE)) {
                    track["language"] = format.getString(MediaFormat.KEY_LANGUAGE).orEmpty()
                }
                format.getString("title")?.let { if (it.isNotBlank()) track["title"] = it }
                tracks.add(track)
                ordinal++
            }
        } finally {
            try { extractor.release() } catch (_: Throwable) {}
        }
        return mapOf(
            "path" to path,
            "title" to title,
            "durationMs" to durationMs,
            "audioTracks" to tracks,
        )
    }

    private fun codecName(mime: String): String {
        val short = mime.substringAfter('/')
        return when (short) {
            "mp4a-latm" -> "aac"
            "mpeg" -> "mp3"
            else -> short
        }
    }

    private fun openExtractor(path: String): MediaExtractor {
        val extractor = MediaExtractor()
        try {
            if (path.startsWith("content://")) {
                extractor.setDataSource(activity, Uri.parse(path), null)
            } else {
                extractor.setDataSource(path)
            }
        } catch (_: Throwable) {
            try { extractor.release() } catch (_: Throwable) {}
            throw ToolFailure("corrupt", "输入文件损坏或无法解析")
        }
        return extractor
    }

    private fun stageInput(path: String): String {
        if (!path.startsWith("content://")) return path
        val uri = Uri.parse(path)
        val resolver = activity.contentResolver
        var name = ""
        try {
            resolver.query(
                uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (index >= 0) name = cursor.getString(index).orEmpty()
                }
            }
        } catch (_: Throwable) {}
        val mime = resolver.getType(uri).orEmpty()
        if (name.isBlank()) {
            name = "picked-${System.currentTimeMillis()}.${extensionForMime(mime)}"
        } else if (!name.contains('.')) {
            name = "$name.${extensionForMime(mime)}"
        }
        val safeName = name.replace(Regex("[\\\\/:*?\"<>|\\u0000]"), "_").ifBlank { "picked.bin" }
        val dir = File(activity.cacheDir, "tool-inputs").apply { mkdirs() }
        val target = File(dir, "${System.currentTimeMillis()}-$safeName")
        val input = resolver.openInputStream(uri) ?: throw ToolFailure("io", "无法读取所选文件")
        input.use { source ->
            FileOutputStream(target).use { dest -> source.copyTo(dest, 64 * 1024) }
        }
        return target.absolutePath
    }

    private fun extensionForMime(mime: String): String = when (mime.lowercase()) {
        "audio/mpeg" -> "mp3"
        "audio/mp4", "audio/x-m4a", "audio/m4a" -> "m4a"
        "audio/aac" -> "aac"
        "audio/flac", "audio/x-flac" -> "flac"
        "audio/wav", "audio/x-wav" -> "wav"
        "audio/ogg" -> "ogg"
        "audio/opus" -> "opus"
        "video/mp4" -> "mp4"
        "video/quicktime" -> "mov"
        "video/x-matroska" -> "mkv"
        "video/webm" -> "webm"
        "video/x-flv" -> "flv"
        else -> "bin"
    }

    private fun capabilities(): Map<String, Any> {
        val encoders = HashSet<String>()
        val decoders = HashSet<String>()
        try {
            for (info in MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos) {
                val target = if (info.isEncoder) encoders else decoders
                for (type in info.supportedTypes) target.add(type.lowercase())
            }
        } catch (_: Throwable) {}
        val aacEncoder = encoders.contains(MediaFormat.MIMETYPE_AUDIO_AAC)
        val outputs = mutableListOf<Map<String, Any>>()
        outputs.add(buildOutput("m4a", "M4A (AAC)", "MediaCodec AAC", true, aacEncoder, "设备缺少 AAC 编码器"))
        outputs.add(buildOutput("wav", "WAV", "PCM 16-bit", false, true, ""))
        val inputs = mutableListOf<Map<String, Any>>()
        fun addInput(ext: String, kind: String, available: Boolean, reason: String) {
            val item = mutableMapOf<String, Any>(
                "ext" to ext,
                "kind" to kind,
                "available" to available,
            )
            if (!available) item["reason"] = reason
            inputs.add(item)
        }
        val hasMp3 = decoders.contains(MediaFormat.MIMETYPE_AUDIO_MPEG)
        val hasAac = decoders.contains(MediaFormat.MIMETYPE_AUDIO_AAC) ||
            decoders.contains("audio/alac")
        val hasFlac = decoders.contains(MediaFormat.MIMETYPE_AUDIO_FLAC)
        val hasVorbis = decoders.contains(MediaFormat.MIMETYPE_AUDIO_VORBIS)
        val hasOpus = decoders.contains("audio/opus")
        addInput("mp3", "audio", hasMp3, "设备缺少 MP3 解码器")
        addInput("m4a", "audio", hasAac, "设备缺少 AAC 解码器")
        addInput("aac", "audio", hasAac, "设备缺少 AAC 解码器")
        addInput("flac", "audio", hasFlac, "设备缺少 FLAC 解码器")
        addInput("wav", "audio", true, "")
        addInput("ogg", "audio", hasVorbis || hasOpus, "设备缺少 Vorbis/Opus 解码器")
        addInput("opus", "audio", hasOpus, "设备缺少 Opus 解码器")
        addInput("wma", "audio", false, "Android 平台解码器不支持 .wma 文件")
        addInput("ape", "audio", false, "Android 平台解码器不支持 .ape 文件")
        addInput("mp4", "video", true, "")
        addInput("mkv", "video", true, "")
        addInput("mov", "video", true, "")
        addInput("flv", "video", false, "Android 平台解码器不支持 .flv 文件")
        addInput("webm", "video", hasVorbis || hasOpus, "设备缺少 WebM 音频解码器")
        addInput("ts", "video", true, "")
        return mapOf(
            "engine" to "platform",
            "platform" to "android",
            "engineVersion" to "Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})",
            "outputFormats" to outputs,
            "inputFormats" to inputs,
            "message" to "使用 Android 平台编解码器（MediaCodec/MediaMuxer）：支持输出 M4A (AAC) 与 WAV，不写入标题与封面标签；MP3/FLAC/OGG 输出在手机上不可用。",
        )
    }

    private fun buildOutput(
        id: String,
        label: String,
        encoder: String,
        lossy: Boolean,
        available: Boolean,
        reason: String,
    ): Map<String, Any> {
        val item = mutableMapOf<String, Any>(
            "id" to id,
            "label" to label,
            "encoder" to encoder,
            "lossy" to lossy,
            "supportsCover" to false,
            "available" to available,
        )
        if (!available) item["reason"] = reason
        return item
    }

    private fun intOption(options: Map<String, Any?>, key: String, fallback: Int): Int {
        return when (val value = options[key]) {
            is Number -> value.toInt()
            is String -> value.toIntOrNull() ?: fallback
            else -> fallback
        }
    }

    private fun deleteQuietly(path: String) {
        try {
            val file = File(path)
            if (file.exists()) file.delete()
        } catch (_: Throwable) {}
    }

    private class ToolFailure(val kind: String, override val message: String) : Exception(message)
    private class CanceledFailure : Exception("canceled")

    private class ProgressReporter(
        private val durationMs: Long,
        private val kind: String,
        private val startMs: Int,
        private val endMs: Int,
        private val report: (Double) -> Unit,
    ) {
        private var lastSent = 0L
        private var lastValue = -1.0

        fun advance(decodedFrames: Long, sampleRate: Int) {
            if (sampleRate <= 0 || durationMs <= 0) return
            val now = System.currentTimeMillis()
            if (now - lastSent < 200) return
            val positionMs = min(durationMs, decodedFrames * 1000L / sampleRate)
            val value = if (kind == "trim") {
                val clip = max(1, endMs - startMs).toDouble()
                ((positionMs - startMs) / clip).coerceIn(0.0, 0.98)
            } else {
                (positionMs.toDouble() / durationMs).coerceIn(0.0, 0.98)
            }
            if (value - lastValue >= 0.01 || value >= 0.98) {
                lastValue = value
                lastSent = now
                report(value)
            }
        }

        fun complete() = report(1.0)
    }

    private interface PcmSink {
        fun write(samples: ShortArray, frames: Int)
        fun finish()
        fun abort()
    }

    private class WavSink(
        private val file: File,
        private val sampleRate: Int,
        private val channels: Int,
    ) : PcmSink {
        private val raf = RandomAccessFile(file, "rw")
        private var dataBytes = 0L
        private var finished = false

        init {
            raf.setLength(0)
            raf.write(ByteArray(44))
        }

        override fun write(samples: ShortArray, frames: Int) {
            val count = frames * channels
            if (count <= 0) return
            val buffer = ByteBuffer.allocate(count * 2).order(ByteOrder.LITTLE_ENDIAN)
            for (i in 0 until count) buffer.putShort(samples[i])
            raf.write(buffer.array())
            dataBytes += count * 2L
        }

        override fun finish() {
            if (finished) return
            finished = true
            val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
            header.put("RIFF".toByteArray(Charsets.US_ASCII))
            header.putInt((36 + dataBytes).toInt())
            header.put("WAVE".toByteArray(Charsets.US_ASCII))
            header.put("fmt ".toByteArray(Charsets.US_ASCII))
            header.putInt(16)
            header.putShort(1)
            header.putShort(channels.toShort())
            header.putInt(sampleRate)
            header.putInt(sampleRate * channels * 2)
            header.putShort((channels * 2).toShort())
            header.putShort(16)
            header.put("data".toByteArray(Charsets.US_ASCII))
            header.putInt(dataBytes.toInt())
            raf.seek(0)
            raf.write(header.array())
            raf.close()
        }

        override fun abort() {
            if (!finished) {
                finished = true
                try { raf.close() } catch (_: Throwable) {}
            }
        }
    }

    private class AacSink(
        private val file: File,
        bitrateKbps: Int,
        private val sampleRate: Int,
        private val channels: Int,
        private val cancel: () -> Boolean,
    ) : PcmSink {
        private val encoder: MediaCodec
        private val muxer: MediaMuxer
        private val info = MediaCodec.BufferInfo()
        private val frameBytes = channels * 2
        private var totalSamplesFed = 0L
        private var trackIndex = -1
        private var muxerStarted = false
        private var finished = false

        init {
            encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
            val format = MediaFormat.createAudioFormat(
                MediaFormat.MIMETYPE_AUDIO_AAC, sampleRate, channels,
            )
            format.setInteger(
                MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC,
            )
            format.setInteger(MediaFormat.KEY_BIT_RATE, bitrateKbps * 1000)
            encoder.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            encoder.start()
            muxer = MediaMuxer(file.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        }

        override fun write(samples: ShortArray, frames: Int) {
            if (frames <= 0) return
            val bytes = ByteBuffer.allocate(frames * frameBytes).order(ByteOrder.LITTLE_ENDIAN)
            for (i in 0 until frames * channels) bytes.putShort(samples[i])
            val data = bytes.array()
            var offset = 0
            while (offset < data.size) {
                if (cancel()) throw CanceledFailure()
                val inIndex = encoder.dequeueInputBuffer(10_000)
                if (inIndex < 0) {
                    drain(false)
                    continue
                }
                val buffer = encoder.getInputBuffer(inIndex)
                    ?: throw ToolFailure("io", "无法写入编码缓冲")
                buffer.clear()
                val capacity = (buffer.capacity() / frameBytes) * frameBytes
                if (capacity <= 0) throw ToolFailure("io", "编码缓冲过小")
                val size = min(capacity, data.size - offset)
                buffer.put(data, offset, size)
                val ptsUs = totalSamplesFed * 1_000_000L / sampleRate
                encoder.queueInputBuffer(inIndex, 0, size, ptsUs, 0)
                offset += size
                totalSamplesFed += (size / frameBytes).toLong()
                drain(false)
            }
        }

        private fun drain(endOfStream: Boolean) {
            val deadline = System.currentTimeMillis() + 30_000
            while (true) {
                if (cancel()) throw CanceledFailure()
                val outIndex = encoder.dequeueOutputBuffer(
                    info, if (endOfStream) 10_000 else 0,
                )
                if (outIndex == MediaCodec.INFO_TRY_AGAIN_LATER) {
                    if (!endOfStream) return
                    if (System.currentTimeMillis() > deadline) {
                        throw ToolFailure("io", "音频编码超时")
                    }
                    continue
                }
                if (outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    if (!muxerStarted) {
                        trackIndex = muxer.addTrack(encoder.outputFormat)
                        muxer.start()
                        muxerStarted = true
                    }
                    continue
                }
                if (outIndex == MediaCodec.INFO_OUTPUT_BUFFERS_CHANGED) continue
                if (outIndex < 0) continue
                val buffer = encoder.getOutputBuffer(outIndex)
                    ?: throw ToolFailure("io", "无法读取编码输出")
                val config = info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0
                if (info.size > 0 && !config) {
                    if (!muxerStarted) {
                        trackIndex = muxer.addTrack(encoder.outputFormat)
                        muxer.start()
                        muxerStarted = true
                    }
                    buffer.position(info.offset)
                    buffer.limit(info.offset + info.size)
                    muxer.writeSampleData(trackIndex, buffer, info)
                }
                encoder.releaseOutputBuffer(outIndex, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
            }
        }

        override fun finish() {
            if (finished) return
            if (totalSamplesFed <= 0) throw ToolFailure("corrupt", "没有解码到音频数据")
            val inIndex = encoder.dequeueInputBuffer(10_000)
            if (inIndex >= 0) {
                val ptsUs = totalSamplesFed * 1_000_000L / sampleRate
                encoder.queueInputBuffer(
                    inIndex, 0, 0, ptsUs, MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                )
            }
            drain(true)
            finished = true
            try { encoder.stop() } catch (_: Throwable) {}
            encoder.release()
            if (muxerStarted) {
                try { muxer.stop() } catch (_: Throwable) {}
            }
            muxer.release()
        }

        override fun abort() {
            if (finished) return
            finished = true
            try { encoder.stop() } catch (_: Throwable) {}
            try { encoder.release() } catch (_: Throwable) {}
            try {
                if (muxerStarted) muxer.stop()
            } catch (_: Throwable) {}
            try { muxer.release() } catch (_: Throwable) {}
        }
    }

    private class LinearResampler(
        private val channels: Int,
        sourceRate: Int,
        targetRate: Int,
    ) {
        private val ratio = sourceRate.toDouble() / targetRate.toDouble()
        private var pos = 0.0
        private var prev: FloatArray? = null
        private var chunkStart = 0L
        private var totalFrames = 0L

        fun process(input: FloatArray, frames: Int): FloatArray {
            if (frames <= 0) return FloatArray(0)
            val start = chunkStart
            val end = start + frames
            val capacity = max(4, ((frames / ratio) + 4).toInt()) * channels
            val out = FloatBuilder(capacity)
            while (pos < end - 1) {
                val base = kotlin.math.floor(pos).toLong()
                val frac = (pos - base).toFloat()
                val nextIndex = base + 1
                for (c in 0 until channels) {
                    val s0 = sampleAt(base, c, input, start, frames)
                    val s1 = sampleAt(nextIndex, c, input, start, frames)
                    out.add(s0 + (s1 - s0) * frac)
                }
                pos += ratio
            }
            prev = FloatArray(channels) { c -> input[(frames - 1) * channels + c] }
            chunkStart = end
            totalFrames += frames
            return out.toArray()
        }

        private fun sampleAt(
            index: Long,
            channel: Int,
            input: FloatArray,
            start: Long,
            frames: Int,
        ): Float {
            if (index == start - 1 && prev != null) return prev!![channel]
            val local = (index - start).toInt()
            if (local in 0 until frames) return input[local * channels + channel]
            return 0f
        }

        fun flush(): FloatArray {
            val last = prev ?: return FloatArray(0)
            val out = FloatBuilder(channels * 2)
            while (pos < totalFrames) {
                for (c in 0 until channels) out.add(last[c])
                pos += ratio
            }
            return out.toArray()
        }
    }

    private class FloatBuilder(initial: Int) {
        private var data = FloatArray(max(4, initial))
        private var size = 0

        fun add(value: Float) {
            if (size == data.size) data = data.copyOf(data.size * 2)
            data[size++] = value
        }

        fun toArray(): FloatArray = data.copyOf(size)
    }

    private class PcmPipeline(
        private val kind: String,
        startMs: Int,
        endMs: Int,
        private val fadeInMs: Int,
        private val fadeOutMs: Int,
        private val requestedRate: Int,
        private val channelMode: String,
        private val cancel: () -> Boolean,
        private val sinkFactory: (Int, Int) -> PcmSink,
    ) {
        private var configured = false
        private var srcRate = 0
        private var srcChannels = 0
        private var dstRate = 0
        private var dstChannels = 0
        private var pcmEncoding = AudioFormat.ENCODING_PCM_16BIT
        private var resampler: LinearResampler? = null
        private var sink: PcmSink? = null
        private var sinkFinished = false
        private var skipFrames = 0L
        private var clipFrames = Long.MAX_VALUE
        private var totalOutFrames = 0.0
        private var sourceFramesSeen = 0L
        private var clipFramesConsumed = 0L
        private var outputFramesEmitted = 0L
        var decodedSourceFrames = 0L
            private set
        val sourceSampleRate: Int
            get() = srcRate

        init {
            if (kind == "trim") {
                skipFrames = startMs.toLong()
                clipFrames = max(1, endMs - startMs).toLong()
            }
        }

        fun configure(outputFormat: MediaFormat) {
            if (configured) return
            srcRate = outputFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            srcChannels = outputFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1)
            if (outputFormat.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                pcmEncoding = outputFormat.getInteger(MediaFormat.KEY_PCM_ENCODING)
            }
            dstRate = if (requestedRate > 0) requestedRate else srcRate
            dstChannels = when (channelMode) {
                "mono" -> 1
                "stereo" -> 2
                else -> srcChannels.coerceIn(1, 2)
            }
            if (kind == "trim") {
                skipFrames = skipFrames * srcRate / 1000L
                clipFrames = clipFrames * srcRate / 1000L
                totalOutFrames = clipFrames.toDouble() * dstRate / srcRate
            }
            if (dstRate != srcRate) {
                resampler = LinearResampler(dstChannels, srcRate, dstRate)
            }
            configured = true
        }

        fun sink(): PcmSink? {
            if (!configured) return null
            if (sink == null) sink = sinkFactory(dstRate, dstChannels)
            return sink
        }

        fun process(buffer: ByteBuffer, outputFormat: MediaFormat): Pair<ShortArray, Int>? {
            if (!configured) configure(outputFormat)
            if (!configured || srcChannels <= 0 || srcRate <= 0) return null
            if (cancel()) throw CanceledFailure()
            val slice = buffer.slice().order(ByteOrder.LITTLE_ENDIAN)
            val samples: FloatArray
            val frames: Int
            if (pcmEncoding == AudioFormat.ENCODING_PCM_FLOAT) {
                val fb = slice.asFloatBuffer()
                val count = fb.remaining()
                if (count <= 0) return null
                frames = count / srcChannels
                samples = FloatArray(frames * srcChannels)
                fb.get(samples, 0, frames * srcChannels)
            } else {
                val sb = slice.asShortBuffer()
                val count = sb.remaining()
                if (count <= 0) return null
                frames = count / srcChannels
                samples = FloatArray(frames * srcChannels)
                for (i in 0 until frames * srcChannels) {
                    samples[i] = sb.get(i) / 32768f
                }
            }
            if (frames <= 0) return null
            val startSeen = sourceFramesSeen
            sourceFramesSeen += frames
            decodedSourceFrames += frames
            var begin = 0
            var end = frames
            if (kind == "trim") {
                if (startSeen + frames <= skipFrames) return null
                if (startSeen < skipFrames) {
                    begin = (skipFrames - startSeen).toInt().coerceAtMost(frames)
                }
                val remaining = clipFrames - clipFramesConsumed
                if (remaining <= 0) return null
                val available = (end - begin).toLong()
                val take = min(available, remaining).toInt()
                end = begin + take
                if (end <= begin) return null
                clipFramesConsumed += (end - begin).toLong()
            }
            val mixed = mixChannels(samples, begin, end - begin)
            val resampled = resampler?.process(mixed, end - begin) ?: mixed
            val outFrames = resampled.size / dstChannels
            if (outFrames <= 0) return null
            return applyFades(resampled, outFrames)
        }

        private fun mixChannels(input: FloatArray, startFrame: Int, frameCount: Int): FloatArray {
            val out = FloatArray(frameCount * dstChannels)
            if (dstChannels == srcChannels) {
                System.arraycopy(
                    input, startFrame * srcChannels, out, 0, frameCount * srcChannels,
                )
                return out
            }
            for (f in 0 until frameCount) {
                val srcBase = (startFrame + f) * srcChannels
                val dstBase = f * dstChannels
                if (dstChannels == 1) {
                    var sum = 0f
                    for (c in 0 until srcChannels) sum += input[srcBase + c]
                    out[dstBase] = sum / srcChannels
                } else {
                    if (srcChannels == 1) {
                        val mono = input[srcBase]
                        out[dstBase] = mono
                        out[dstBase + 1] = mono
                    } else {
                        out[dstBase] = input[srcBase]
                        out[dstBase + 1] = input[srcBase + 1]
                    }
                }
            }
            return out
        }

        private fun applyFades(input: FloatArray, frames: Int): Pair<ShortArray, Int> {
            val shorts = ShortArray(frames * dstChannels)
            val fadeInFrames = fadeInMs.toDouble() * dstRate / 1000.0
            val fadeOutFrames = fadeOutMs.toDouble() * dstRate / 1000.0
            val fadeOutStart = totalOutFrames - fadeOutFrames
            for (f in 0 until frames) {
                val frameIndex = outputFramesEmitted + f
                var gain = 1.0
                if (fadeInFrames > 0 && frameIndex < fadeInFrames) {
                    gain *= frameIndex / fadeInFrames
                }
                if (fadeOutFrames > 0 && totalOutFrames > 0 && frameIndex >= fadeOutStart) {
                    gain *= ((totalOutFrames - frameIndex) / fadeOutFrames).coerceIn(0.0, 1.0)
                }
                for (c in 0 until dstChannels) {
                    val value = (input[f * dstChannels + c] * gain * 32767.0)
                        .roundToInt().coerceIn(-32768, 32767)
                    shorts[f * dstChannels + c] = value.toShort()
                }
            }
            outputFramesEmitted += frames
            return Pair(shorts, frames)
        }

        fun flush(): Pair<ShortArray, Int>? {
            val tail = resampler?.flush() ?: return null
            val frames = tail.size / dstChannels
            if (frames <= 0) return null
            return applyFades(tail, frames)
        }

        fun abortSink() {
            if (sinkFinished) return
            sinkFinished = true
            try { sink?.abort() } catch (_: Throwable) {}
        }
    }
}
