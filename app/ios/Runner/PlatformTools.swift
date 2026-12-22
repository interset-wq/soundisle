import AVFoundation
import CoreMedia
import Flutter
import Foundation
import UIKit

/// iOS platform codec bridge for the toolbox.
///
/// Uses AVFoundation (AVAssetReader/AVAssetWriter) to decode, trim, fade,
/// resample and encode on device to AAC M4A or PCM WAV without spawning
/// processes (which iOS forbids) or bundling ffmpeg.
final class PlatformTools: NSObject {
    private let channel: FlutterMethodChannel
    private let queue = DispatchQueue(label: "app.soundisle.tools", qos: .userInitiated)
    private let lock = NSLock()
    private var cancelFlags: [String: Bool] = [:]

    init(messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(
            name: "app.soundisle/tools",
            binaryMessenger: messenger
        )
        super.init()
        channel.setMethodCallHandler { [weak self] call, result in
            self?.handle(call, result)
        }
    }

    private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        switch call.method {
        case "capabilities":
            result(capabilities())
        case "inspect":
            let args = call.arguments as? [String: Any] ?? [:]
            let path = args["path"] as? String ?? ""
            queue.async { [weak self] in
                guard let self else { return }
                do {
                    let info = try self.inspect(path: path)
                    DispatchQueue.main.async { result(info) }
                } catch let error as ToolError {
                    DispatchQueue.main.async {
                        result(FlutterError(code: error.kind, message: error.message, details: nil))
                    }
                } catch {
                    DispatchQueue.main.async {
                        result(FlutterError(code: "io", message: error.localizedDescription, details: nil))
                    }
                }
            }
        case "stageInput":
            let args = call.arguments as? [String: Any] ?? [:]
            result(args["path"] as? String ?? "")
        case "execute":
            execute(call, result)
        case "cancel":
            let args = call.arguments as? [String: Any] ?? [:]
            let id = args["id"] as? String ?? ""
            lock.lock()
            cancelFlags[id] = true
            lock.unlock()
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func execute(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        let id = args["id"] as? String ?? ""
        let kind = args["kind"] as? String ?? ""
        let input = args["input"] as? String ?? ""
        let outputPath = args["outputPath"] as? String ?? ""
        let options = args["options"] as? [String: Any] ?? [:]
        if id.isEmpty || kind.isEmpty || input.isEmpty || outputPath.isEmpty {
            result(FlutterError(code: "io", message: "缺少转码参数", details: nil))
            return
        }
        lock.lock()
        cancelFlags[id] = false
        lock.unlock()
        queue.async { [weak self] in
            guard let self else { return }
            do {
                let notes = try self.processJob(
                    id: id,
                    kind: kind,
                    input: input,
                    outputPath: outputPath,
                    options: options
                )
                DispatchQueue.main.async { result(["notes": notes]) }
            } catch is CanceledError {
                try? FileManager.default.removeItem(atPath: outputPath)
                DispatchQueue.main.async {
                    result(FlutterError(code: "canceled", message: "已取消", details: nil))
                }
            } catch let error as ToolError {
                try? FileManager.default.removeItem(atPath: outputPath)
                DispatchQueue.main.async {
                    result(FlutterError(code: error.kind, message: error.message, details: nil))
                }
            } catch {
                try? FileManager.default.removeItem(atPath: outputPath)
                DispatchQueue.main.async {
                    result(FlutterError(
                        code: "io",
                        message: error.localizedDescription,
                        details: nil
                    ))
                }
            }
            self.lock.lock()
            self.cancelFlags.removeValue(forKey: id)
            self.lock.unlock()
        }
    }

    private func isCanceled(_ id: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelFlags[id] == true
    }

    private func reportProgress(_ id: String, _ value: Double) {
        DispatchQueue.main.async { [weak self] in
            self?.channel.invokeMethod(
                "progress",
                arguments: ["id": id, "progress": min(max(value, 0.0), 0.99)]
            )
        }
    }

    private func capabilities() -> [String: Any] {
        let outputs: [[String: Any]] = [
            [
                "id": "m4a",
                "label": "M4A (AAC)",
                "encoder": "AVFoundation AAC",
                "lossy": true,
                "supportsCover": false,
                "available": true,
            ],
            [
                "id": "wav",
                "label": "WAV",
                "encoder": "PCM 16-bit",
                "lossy": false,
                "supportsCover": false,
                "available": true,
            ],
        ]
        var inputs: [[String: Any]] = []
        func addInput(_ ext: String, _ kind: String, _ available: Bool, _ reason: String) {
            var item: [String: Any] = [
                "ext": ext,
                "kind": kind,
                "available": available,
            ]
            if !available { item["reason"] = reason }
            inputs.append(item)
        }
        addInput("mp3", "audio", true, "")
        addInput("m4a", "audio", true, "")
        addInput("aac", "audio", true, "")
        addInput("flac", "audio", true, "")
        addInput("wav", "audio", true, "")
        addInput("ogg", "audio", false, "iOS 系统解码器不支持 .ogg 文件")
        addInput("opus", "audio", false, "iOS 系统解码器不支持 .opus 文件")
        addInput("wma", "audio", false, "iOS 系统解码器不支持 .wma 文件")
        addInput("ape", "audio", false, "iOS 系统解码器不支持 .ape 文件")
        addInput("mp4", "video", true, "")
        addInput("mov", "video", true, "")
        addInput("mkv", "video", false, "iOS 系统解码器不支持 .mkv 文件")
        addInput("flv", "video", false, "iOS 系统解码器不支持 .flv 文件")
        addInput("webm", "video", false, "iOS 系统解码器不支持 .webm 文件")
        addInput("ts", "video", false, "iOS 系统解码器不支持 .ts 文件")
        return [
            "engine": "platform",
            "platform": "ios",
            "engineVersion": "iOS \(UIDevice.current.systemVersion) · AVFoundation",
            "outputFormats": outputs,
            "inputFormats": inputs,
            "message": "使用 iOS 平台编解码器（AVFoundation）：支持输出 M4A (AAC) 与 WAV，不写入标题与封面标签；MP3/FLAC/OGG 输出在手机上不可用。",
        ]
    }

    private func inspect(path: String) throws -> [String: Any] {
        if path.isEmpty { throw ToolError("io", "缺少文件路径") }
        let url = URL(fileURLWithPath: path)
        if !FileManager.default.fileExists(atPath: path) {
            throw ToolError("io", "文件不存在")
        }
        let asset = AVURLAsset(url: url)
        let durationMs = Int((asset.duration.seconds.isFinite ? asset.duration.seconds : 0) * 1000)
        var title = ""
        for item in asset.commonMetadata {
            if item.commonKey == .commonKeyTitle, let value = item.value as? String {
                title = value
                break
            }
        }
        var tracks: [[String: Any]] = []
        for (index, track) in asset.tracks(withMediaType: .audio).enumerated() {
            var trackDict: [String: Any] = ["index": index]
            if let desc = (track.formatDescriptions as? [CMFormatDescription])?.first {
                let codec = fourCCString(CMFormatDescriptionGetMediaSubType(desc))
                trackDict["codec"] = codecName(codec)
                if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
                    trackDict["channels"] = Int(asbd.mChannelsPerFrame)
                }
            }
            let bitrate = Int(track.estimatedDataRate / 1000)
            if bitrate > 0 { trackDict["bitrateKbps"] = bitrate }
            if let language = track.languageCode, !language.isEmpty {
                trackDict["language"] = language
            }
            for item in track.metadata {
                if item.commonKey == .commonKeyTitle, let value = item.value as? String {
                    trackDict["title"] = value
                }
            }
            tracks.append(trackDict)
        }
        return [
            "path": path,
            "title": title,
            "durationMs": durationMs,
            "audioTracks": tracks,
        ]
    }

    private func fourCCString(_ code: FourCharCode) -> String {
        let bytes: [UInt8] = [
            UInt8((code >> 24) & 0xFF),
            UInt8((code >> 16) & 0xFF),
            UInt8((code >> 8) & 0xFF),
            UInt8(code & 0xFF),
        ]
        return String(bytes: bytes, encoding: .ascii) ?? "unknown"
    }

    private func codecName(_ code: String) -> String {
        switch code.lowercased() {
        case "mp4a": return "aac"
        case ".mp3": return "mp3"
        case "flac": return "flac"
        case "lpcm": return "pcm"
        case "alac": return "alac"
        default: return code.trimmingCharacters(in: .whitespaces)
        }
    }

    private func intOption(_ options: [String: Any], _ key: String, _ fallback: Int) -> Int {
        if let number = options[key] as? NSNumber { return number.intValue }
        if let text = options[key] as? String, let value = Int(text) { return value }
        return fallback
    }

    private func processJob(
        id: String,
        kind: String,
        input: String,
        outputPath: String,
        options: [String: Any]
    ) throws -> [String] {
        let format = (options["format"] as? String ?? "").lowercased()
        if format != "m4a" && format != "wav" {
            throw ToolError("unsupported", "平台编解码器仅支持输出 M4A (AAC) 或 WAV")
        }
        if kind != "convert" && kind != "trim" && kind != "extract" {
            throw ToolError("unsupported", "不支持的工具类型")
        }
        let inputURL = URL(fileURLWithPath: input)
        if !FileManager.default.fileExists(atPath: input) {
            throw ToolError("io", "输入文件不存在")
        }
        let outputURL = URL(fileURLWithPath: outputPath)
        try FileManager.default.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? FileManager.default.removeItem(at: outputURL)

        let bitrate = min(max(intOption(options, "bitrateKbps", 192), 32), 320)
        let requestedRate = intOption(options, "sampleRate", 0)
        let channelMode = (options["channels"] as? String ?? "keep").lowercased()
        let fadeInMs = max(intOption(options, "fadeInMs", 0), 0)
        let fadeOutMs = max(intOption(options, "fadeOutMs", 0), 0)
        let requestedTrack = intOption(options, "track", 0)
        let startMs = max(intOption(options, "startMs", 0), 0)
        var endMs = intOption(options, "endMs", 0)

        let asset = AVURLAsset(url: inputURL)
        let audioTracks = asset.tracks(withMediaType: .audio)
        let ordinal = kind == "extract" ? requestedTrack : 0
        if ordinal < 0 || ordinal >= audioTracks.count {
            throw ToolError("unsupported", audioTracks.isEmpty ? "该文件没有音频轨道" : "所选音轨不存在")
        }
        let track = audioTracks[ordinal]
        let durationMs = Int((asset.duration.seconds.isFinite ? asset.duration.seconds : 0) * 1000)
        var clipMs = durationMs
        var startTime = CMTime.zero
        if kind == "trim" {
            if endMs <= startMs { throw ToolError("unsupported", "选区为空") }
            if durationMs > 0 && startMs >= durationMs {
                throw ToolError("unsupported", "开始时间超出音频时长")
            }
            if durationMs > 0 && endMs > durationMs { endMs = durationMs }
            clipMs = endMs - startMs
            startTime = CMTime(value: CMTimeValue(startMs), timescale: 1000)
        } else if durationMs > 0 {
            clipMs = durationMs
        }

        var sourceRate: Double = 44100
        var sourceChannels = 2
        if let desc = (track.formatDescriptions as? [CMFormatDescription])?.first,
           let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee {
            if asbd.mSampleRate > 0 { sourceRate = asbd.mSampleRate }
            if asbd.mChannelsPerFrame > 0 {
                sourceChannels = min(max(Int(asbd.mChannelsPerFrame), 1), 2)
            }
        }
        let targetRate = requestedRate > 0 ? requestedRate : Int(sourceRate.rounded())
        let targetChannels: Int
        switch channelMode {
        case "mono": targetChannels = 1
        case "stereo": targetChannels = 2
        default: targetChannels = sourceChannels
        }

        let reader: AVAssetReader
        do {
            reader = try AVAssetReader(asset: asset)
        } catch {
            throw ToolError("corrupt", "输入文件损坏或无法解析")
        }
        let pcmSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: targetRate,
            AVNumberOfChannelsKey: targetChannels,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let readerOutput = AVAssetReaderAudioMixOutput(
            audioTracks: [track],
            audioSettings: pcmSettings
        )
        if kind == "trim" {
            reader.timeRange = CMTimeRange(
                start: startTime,
                duration: CMTime(value: CMTimeValue(clipMs), timescale: 1000)
            )
        }
        if fadeInMs > 0 || fadeOutMs > 0 {
            let mix = AVMutableAudioMix()
            let params = AVMutableAudioMixInputParameters(track: track)
            if fadeInMs > 0 {
                let range = CMTimeRange(
                    start: startTime,
                    duration: CMTime(value: CMTimeValue(fadeInMs), timescale: 1000)
                )
                params.setVolumeRamp(fromStartVolume: 0.0, toEndVolume: 1.0, timeRange: range)
            }
            if fadeOutMs > 0 && clipMs > 0 {
                let fadeStartMs = max(startMs + clipMs - fadeOutMs, startMs)
                let range = CMTimeRange(
                    start: CMTime(value: CMTimeValue(fadeStartMs), timescale: 1000),
                    duration: CMTime(value: CMTimeValue(min(fadeOutMs, clipMs)), timescale: 1000)
                )
                params.setVolumeRamp(fromStartVolume: 1.0, toEndVolume: 0.0, timeRange: range)
            }
            mix.inputParameters = [params]
            readerOutput.audioMix = mix
        }
        guard reader.canAdd(readerOutput) else {
            throw ToolError("unsupported", "无法读取音频轨道")
        }
        reader.add(readerOutput)
        guard reader.startReading() else {
            throw ToolError("corrupt", reader.error?.localizedDescription ?? "无法解析输入文件")
        }

        let progressStart = Double(startMs) / 1000.0
        let progressDuration = max(Double(clipMs) / 1000.0, 0.001)
        var lastProgressAt = Date.distantPast
        var lastProgress = -1.0
        func updateProgress(_ sample: CMSampleBuffer) {
            let pts = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            if !pts.isFinite { return }
            let now = Date()
            if now.timeIntervalSince(lastProgressAt) < 0.2 { return }
            let value = min(max((pts - progressStart) / progressDuration, 0.0), 0.98)
            if value - lastProgress >= 0.01 || value >= 0.98 {
                lastProgress = value
                lastProgressAt = now
                reportProgress(id, value)
            }
        }

        do {
            if format == "wav" {
                try writeWav(
                    id: id,
                    reader: reader,
                    readerOutput: readerOutput,
                    outputURL: outputURL,
                    sampleRate: targetRate,
                    channels: targetChannels,
                    onSample: updateProgress
                )
            } else {
                try writeM4a(
                    id: id,
                    reader: reader,
                    readerOutput: readerOutput,
                    outputURL: outputURL,
                    sampleRate: targetRate,
                    channels: targetChannels,
                    bitrateKbps: bitrate,
                    startTime: startTime,
                    onSample: updateProgress
                )
            }
        } catch {
            reader.cancelReading()
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }
        reportProgress(id, 1.0)
        return ["平台编解码器不写入标题与内嵌封面标签"]
    }

    private func writeWav(
        id: String,
        reader: AVAssetReader,
        readerOutput: AVAssetReaderOutput,
        outputURL: URL,
        sampleRate: Int,
        channels: Int,
        onSample: (CMSampleBuffer) -> Void
    ) throws {
        FileManager.default.createFile(atPath: outputURL.path, contents: nil)
        let handle = try FileHandle(forWritingTo: outputURL)
        defer { try? handle.close() }
        try handle.write(contentsOf: Data(count: 44))
        var dataBytes = 0
        while reader.status == .reading {
            if isCanceled(id) {
                reader.cancelReading()
                throw CanceledError()
            }
            guard let sample = readerOutput.copyNextSampleBuffer() else { break }
            onSample(sample)
            guard let blockBuffer = CMSampleBufferGetDataBuffer(sample) else { continue }
            let length = CMBlockBufferGetDataLength(blockBuffer)
            if length <= 0 { continue }
            var data = Data(count: length)
            data.withUnsafeMutableBytes { raw in
                if let base = raw.baseAddress {
                    _ = CMBlockBufferCopyDataBytes(
                        blockBuffer,
                        atOffset: 0,
                        dataLength: length,
                        destination: base
                    )
                }
            }
            try handle.write(contentsOf: data)
            dataBytes += length
        }
        if isCanceled(id) { throw CanceledError() }
        if reader.status == .failed {
            throw ToolError("corrupt", reader.error?.localizedDescription ?? "输入文件损坏或无法解析")
        }
        let header = wavHeader(dataBytes: dataBytes, sampleRate: sampleRate, channels: channels)
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: header)
    }

    private func wavHeader(dataBytes: Int, sampleRate: Int, channels: Int) -> Data {
        var data = Data()
        func appendAscii(_ text: String) { data.append(text.data(using: .ascii) ?? Data()) }
        func appendUInt32(_ value: Int) {
            var little = UInt32(value).littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        func appendUInt16(_ value: Int) {
            var little = UInt16(value).littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        appendAscii("RIFF")
        appendUInt32(36 + dataBytes)
        appendAscii("WAVE")
        appendAscii("fmt ")
        appendUInt32(16)
        appendUInt16(1)
        appendUInt16(channels)
        appendUInt32(sampleRate)
        appendUInt32(sampleRate * channels * 2)
        appendUInt16(channels * 2)
        appendUInt16(16)
        appendAscii("data")
        appendUInt32(dataBytes)
        return data
    }

    private func writeM4a(
        id: String,
        reader: AVAssetReader,
        readerOutput: AVAssetReaderOutput,
        outputURL: URL,
        sampleRate: Int,
        channels: Int,
        bitrateKbps: Int,
        startTime: CMTime,
        onSample: (CMSampleBuffer) -> Void
    ) throws {
        let writer: AVAssetWriter
        do {
            writer = try AVAssetWriter(outputURL: outputURL, fileType: .m4a)
        } catch {
            throw ToolError("io", error.localizedDescription)
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: bitrateKbps * 1000,
        ]
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        guard writer.canAdd(input) else {
            throw ToolError("unsupported", "无法创建 AAC 编码器")
        }
        writer.add(input)
        guard writer.startWriting() else {
            throw ToolError("io", writer.error?.localizedDescription ?? "无法写入输出文件")
        }
        writer.startSession(atSourceTime: startTime)
        while reader.status == .reading {
            if isCanceled(id) {
                reader.cancelReading()
                writer.cancelWriting()
                throw CanceledError()
            }
            guard let sample = readerOutput.copyNextSampleBuffer() else { break }
            onSample(sample)
            while !input.isReadyForMoreMediaData {
                if isCanceled(id) {
                    reader.cancelReading()
                    writer.cancelWriting()
                    throw CanceledError()
                }
                Thread.sleep(forTimeInterval: 0.005)
            }
            if !input.append(sample) {
                reader.cancelReading()
                writer.cancelWriting()
                throw ToolError("io", writer.error?.localizedDescription ?? "AAC 编码失败")
            }
        }
        if isCanceled(id) {
            writer.cancelWriting()
            throw CanceledError()
        }
        if reader.status == .failed {
            writer.cancelWriting()
            throw ToolError("corrupt", reader.error?.localizedDescription ?? "输入文件损坏或无法解析")
        }
        input.markAsFinished()
        let semaphore = DispatchSemaphore(value: 0)
        writer.finishWriting { semaphore.signal() }
        semaphore.wait()
        if writer.status != .completed {
            throw ToolError("io", writer.error?.localizedDescription ?? "无法写入输出文件")
        }
    }

    private struct ToolError: Error {
        let kind: String
        let message: String

        init(_ kind: String, _ message: String) {
            self.kind = kind
            self.message = message
        }
    }

    private struct CanceledError: Error {}
}
