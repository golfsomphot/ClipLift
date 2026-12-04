import AVFoundation
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

struct ExportRequest {
    let jobId: String
    let sourcePath: String
    let partialPath: String
    let finalPath: String
    let width: Int
    let height: Int
    let aspect: AspectMode
    let targetFps: Int?
    let videoBitrate: Int
    let audioBitrate: Int
    let filter: FilterParams
    let sourceIsHdr: Bool
    let hdrIdentity: Bool

    init(map: [String: Any]) throws {
        func s(_ k: String) throws -> String {
            guard let v = map[k] as? String, !v.isEmpty else { throw EngineError.exportFailed("missing \(k)") }
            return v
        }
        func i(_ k: String) -> Int? { (map[k] as? NSNumber)?.intValue }
        jobId = try s("jobId")
        sourcePath = try s("sourcePath")
        partialPath = try s("partialPath")
        finalPath = try s("finalPath")
        guard let w = i("width"), let h = i("height"), w >= 2, h >= 2, w % 2 == 0, h % 2 == 0 else {
            throw EngineError.exportFailed("invalid output size")
        }
        width = w
        height = h
        aspect = AspectMode(rawValue: map["aspectMode"] as? String ?? "original") ?? .original
        targetFps = i("targetFps")
        videoBitrate = max(500_000, i("videoBitrate") ?? 12_000_000)
        audioBitrate = max(64_000, i("audioBitrate") ?? 192_000)
        filter = FilterParams(map: map["filter"] as? [String: Any])
        sourceIsHdr = map["sourceIsHdr"] as? Bool ?? false
        let outputCodec = map["outputCodec"] as? String ?? "h264"
        let colorMode = map["colorMode"] as? String ?? "sdr"
        guard (outputCodec == "h264" && colorMode == "sdr") ||
              (outputCodec == "hevc" && colorMode == "hlg") else {
            throw EngineError("HDR_UNSUPPORTED", "unsupported output profile")
        }
        hdrIdentity = outputCodec == "hevc"
    }
}

/// Single-active-job export coordinator with an atomic lock (spec §6.2).
final class ExportEngine {
    static let shared = ExportEngine()

    /// Delivers event maps; the plugin forwards them to the EventChannel.
    var eventSink: (([String: Any]) -> Void)?

    private let lock = NSLock()
    private var active: ExportJob?
    private var snapshots: [String: [String: Any]] = [:]
    private lazy var context = FilterPipeline.makeContext()

    var activeJobId: String? {
        lock.lock(); defer { lock.unlock() }
        return active?.request.jobId
    }

    @discardableResult
    func start(_ request: ExportRequest) throws -> String {
        lock.lock()
        if active != nil {
            lock.unlock()
            throw EngineError("EXPORT_BUSY", "another export is running")
        }
        let job = ExportJob(request: request, context: context) { [weak self] event in
            self?.record(event)
        }
        active = job
        lock.unlock()
        job.start()
        return request.jobId
    }

    func status(_ jobId: String) -> [String: Any]? {
        lock.lock(); defer { lock.unlock() }
        return snapshots[jobId]
    }

    /// Idempotent.
    func cancel(_ jobId: String) {
        lock.lock()
        let job = active?.request.jobId == jobId ? active : nil
        lock.unlock()
        job?.cancel(code: "CANCELLED")
    }

    /// App moved to background / media services reset (spec §4.5).
    func interruptActive() {
        lock.lock()
        let job = active
        lock.unlock()
        job?.cancel(code: "EXPORT_INTERRUPTED")
    }

    private func record(_ event: [String: Any]) {
        lock.lock()
        if let id = event["jobId"] as? String {
            snapshots[id] = event
            if let stage = event["stage"] as? String, ["completed", "cancelled", "failed"].contains(stage),
               active?.request.jobId == id {
                active = nil
            }
        }
        let sink = eventSink
        lock.unlock()
        sink?(event)
    }
}

/// One export: reader → Core Image filter chain → writer, audio in parallel.
final class ExportJob {
    let request: ExportRequest
    private let context: CIContext
    private let emitRaw: ([String: Any]) -> Void
    private let stateQueue = DispatchQueue(label: "video_enhancer.export.state")
    private let videoQueue = DispatchQueue(label: "video_enhancer.export.video", qos: .userInitiated)
    private let audioQueue = DispatchQueue(label: "video_enhancer.export.audio", qos: .userInitiated)

    private var sequence = 0
    private var terminal = false
    private var cancelCode: String?
    private var reader: AVAssetReader?
    private var writer: AVAssetWriter?
    private var lastProgressEmit = Date.distantPast
    private var renderError: String?

    init(request: ExportRequest, context: CIContext, emit: @escaping ([String: Any]) -> Void) {
        self.request = request
        self.context = context
        self.emitRaw = emit
    }

    // MARK: events

    private func emit(_ stage: String, progress: Double? = nil, processedMs: Int = 0, extra: [String: Any] = [:]) {
        stateQueue.sync {
            if terminal { return }
            if ["completed", "cancelled", "failed"].contains(stage) { terminal = true }
            sequence += 1
            var e: [String: Any] = ["jobId": request.jobId, "sequence": sequence, "stage": stage, "processedMs": processedMs]
            if let progress { e["progress"] = min(max(progress, 0), 1) }
            extra.forEach { e[$0.key] = $0.value }
            emitRaw(e)
        }
    }

    private var isCancelled: Bool { stateQueue.sync { cancelCode != nil } }

    func cancel(code: String) {
        let first: Bool = stateQueue.sync {
            if terminal || cancelCode != nil { return false }
            cancelCode = code
            return true
        }
        guard first else { return }
        reader?.cancelReading()
    }

    func start() {
        emit("preparing")
        Task.detached(priority: .userInitiated) { [self] in
            do {
                try await run()
            } catch let e as EngineError {
                fail(e.code, e.message)
            } catch {
                fail("EXPORT_FAILED", "\(error)")
            }
        }
    }

    private func fail(_ code: String, _ message: String) {
        if let writer, writer.status == .writing { writer.cancelWriting() }
        removePartial()
        if let c = stateQueue.sync(execute: { cancelCode }) {
            if c == "CANCELLED" {
                emit("cancelled")
            } else {
                emit("failed", extra: ["errorCode": c])
            }
            return
        }
        NSLog("[VideoEnhancer] export failed: %@", code)
        emit("failed", extra: ["errorCode": code, "errorMessage": message])
    }

    private func removePartial() {
        try? FileManager.default.removeItem(atPath: request.partialPath)
    }

    // MARK: pipeline

    private func run() async throws {
        let info = try await VideoInspector.load(URL(fileURLWithPath: request.sourcePath))
        guard info.isDecodable else { throw EngineError.unsupportedCodec() }
        let durationSec = max(info.duration.seconds, 0.001)
        let outputSize = CGSize(width: request.width, height: request.height)
        if request.hdrIdentity {
            let profile = VideoInspector.hevcProfileAndDepth(info.videoFormat)
            let primaries = VideoInspector.ext(info.videoFormat, kCMFormatDescriptionExtension_ColorPrimaries)
            let matrix = VideoInspector.ext(info.videoFormat, kCMFormatDescriptionExtension_YCbCrMatrix)
            let sourceFullRange = info.videoFormat.flatMap {
                CMFormatDescriptionGetExtension($0,
                    extensionKey: kCMFormatDescriptionExtension_FullRangeVideo) as? Bool
            }
            guard VideoInspector.hdrType(info.videoFormat, isHdr: info.isHdr) == "hlg",
                  profile?.profile == 2, profile?.bitDepth == 10,
                  primaries == (kCMFormatDescriptionColorPrimaries_ITU_R_2020 as String),
                  matrix == (kCMFormatDescriptionYCbCrMatrix_ITU_R_2020 as String),
                  sourceFullRange != true,
                  request.filter.isIdentity, request.aspect == .original, request.targetFps == nil,
                  FilterPipeline.rotationDegrees(for: info.transform) == 0,
                  Int(info.naturalSize.width) == request.width,
                  Int(info.naturalSize.height) == request.height else {
                throw EngineError("HDR_UNSUPPORTED", "HDR identity requires upright 10-bit HLG HEVC at source size")
            }
        }

        // Output must not overwrite the source.
        guard request.partialPath != request.sourcePath, request.finalPath != request.sourcePath else {
            throw EngineError.exportFailed("output equals source")
        }
        let partialURL = URL(fileURLWithPath: request.partialPath)
        try? FileManager.default.createDirectory(at: partialURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        removePartial()

        let reader: AVAssetReader
        let writer: AVAssetWriter
        do {
            reader = try AVAssetReader(asset: info.asset)
            writer = try AVAssetWriter(outputURL: partialURL, fileType: .mp4)
        } catch {
            throw EngineError.exportFailed("reader/writer init")
        }
        self.reader = reader
        self.writer = writer
        writer.shouldOptimizeForNetworkUse = true // fast-start moov

        // SDR reads BGRA. HDR identity reads 10-bit video-range YCbCr without
        // a color conversion or an 8-bit intermediate.
        let rec709: [String: Any] = [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
        ]
        var videoReaderSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: request.hdrIdentity
                ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ]
        if !request.hdrIdentity && (request.sourceIsHdr || info.isHdr) {
            videoReaderSettings[AVVideoColorPropertiesKey] = rec709
        }
        let videoOut = AVAssetReaderTrackOutput(track: info.videoTrack, outputSettings: videoReaderSettings)
        videoOut.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOut) else { throw EngineError.unsupportedCodec("video output") }
        reader.add(videoOut)

        let srcFps = Double(info.nominalFps > 0 ? info.nominalFps : 30)
        let outFps = request.targetFps.map { min(Double($0), srcFps) } ?? srcFps
        let hlg: [String: Any] = [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
        ]
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: request.hdrIdentity ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: request.width,
            AVVideoHeightKey: request.height,
            AVVideoColorPropertiesKey: request.hdrIdentity ? hlg : rec709,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: request.videoBitrate,
                AVVideoProfileLevelKey: request.hdrIdentity
                    ? kVTProfileLevel_HEVC_Main10_AutoLevel : AVVideoProfileLevelH264HighAutoLevel,
                AVVideoExpectedSourceFrameRateKey: Int(outFps.rounded()),
                AVVideoMaxKeyFrameIntervalKey: max(1, Int((outFps * 2).rounded())),
                AVVideoAllowFrameReorderingKey: true,
            ] as [String: Any],
        ]
        guard writer.canApply(outputSettings: videoSettings, forMediaType: .video) else {
            throw EngineError("ENCODER_UNAVAILABLE", "settings rejected")
        }
        let videoIn = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoIn.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoIn, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: request.hdrIdentity
                ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: request.width,
            kCVPixelBufferHeightKey as String: request.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ])
        guard writer.canAdd(videoIn) else { throw EngineError("ENCODER_UNAVAILABLE", "video input") }
        writer.add(videoIn)

        // Audio: pass AAC through untouched; otherwise decode and encode AAC-LC.
        var audioOut: AVAssetReaderTrackOutput?
        var audioIn: AVAssetWriterInput?
        if let track = info.audioTrack {
            if info.audioIsAAC, let hint = info.audioFormat {
                let out = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
                let input = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: hint)
                if reader.canAdd(out), writer.canAdd(input) {
                    audioOut = out
                    audioIn = input
                }
            }
            if audioOut == nil {
                let asbd = info.audioFormat.flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee }
                let channels = min(max(Int(asbd?.mChannelsPerFrame ?? 2), 1), 2)
                let srcRate = asbd?.mSampleRate ?? 48_000
                let rate: Double = (srcRate == 44_100 || srcRate == 48_000) ? srcRate : 48_000
                let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVSampleRateKey: rate,
                    AVNumberOfChannelsKey: channels,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false,
                ])
                let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: rate,
                    AVNumberOfChannelsKey: channels,
                    AVEncoderBitRateKey: channels == 1 ? min(request.audioBitrate, 128_000) : request.audioBitrate,
                ])
                guard reader.canAdd(out), writer.canAdd(input) else { throw EngineError.unsupportedCodec("audio") }
                audioOut = out
                audioIn = input
            }
            audioOut?.alwaysCopiesSampleData = false
            if let audioOut, let audioIn {
                reader.add(audioOut)
                audioIn.expectsMediaDataInRealTime = false
                writer.add(audioIn)
            }
        }

        if isCancelled { throw EngineError(stateQueue.sync { cancelCode } ?? "CANCELLED") }
        guard reader.startReading() else { throw mapError(reader.error, fallback: "INVALID_MEDIA") }
        guard writer.startWriting() else { throw mapError(writer.error, fallback: "EXPORT_FAILED") }
        writer.startSession(atSourceTime: .zero)
        emit("encoding", progress: 0)

        let orientation = info.orientation
        let params = request.filter
        let aspect = request.aspect
        let frameInterval = request.targetFps != nil && outFps < srcFps - 0.5 ? 1.0 / outFps : nil
        let colorSpace = FilterPipeline.outputColorSpace

        let group = DispatchGroup()
        group.enter()
        var nextKeep: Double? = nil
        var finishedVideo = false
        videoIn.requestMediaDataWhenReady(on: videoQueue) { [self] in
            while videoIn.isReadyForMoreMediaData && !finishedVideo {
                if isCancelled {
                    finishedVideo = true
                    videoIn.markAsFinished()
                    group.leave()
                    return
                }
                guard let sample = videoOut.copyNextSampleBuffer() else {
                    finishedVideo = true
                    videoIn.markAsFinished()
                    group.leave()
                    return
                }
                let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                guard let src = CMSampleBufferGetImageBuffer(sample), pts.isNumeric else { continue }
                if request.hdrIdentity && CVPixelBufferGetPixelFormatType(src) != kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange {
                    stateQueue.sync { if renderError == nil { renderError = "HDR decoder did not deliver 10-bit buffers" } }
                    reader.cancelReading()
                    finishedVideo = true
                    videoIn.markAsFinished()
                    group.leave()
                    return
                }
                let t = pts.seconds

                // FPS downsample by timestamp (no frame duplication).
                if let interval = frameInterval {
                    if let k = nextKeep, t + interval * 0.25 < k { continue }
                    var k = (nextKeep ?? t) + interval
                    while k <= t { k += interval }
                    nextKeep = k
                }

                let ok: Bool = autoreleasepool {
                    if request.hdrIdentity {
                        // Reader buffers are not allocated by the writer's
                        // pool, so carry explicit YCbCr color attachments.
                        CVBufferSetAttachment(src, kCVImageBufferColorPrimariesKey,
                            kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
                        CVBufferSetAttachment(src, kCVImageBufferTransferFunctionKey,
                            kCVImageBufferTransferFunction_ITU_R_2100_HLG, .shouldPropagate)
                        CVBufferSetAttachment(src, kCVImageBufferYCbCrMatrixKey,
                            kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
                        return adaptor.append(src, withPresentationTime: pts)
                    }
                    let image = FilterPipeline.apply(
                        to: CIImage(cvPixelBuffer: src), orientation: orientation, params: params,
                        outputSize: outputSize, aspect: aspect)
                    guard let pool = adaptor.pixelBufferPool else { return false }
                    var dst: CVPixelBuffer?
                    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &dst)
                    guard let dst else { return false }
                    CVBufferSetAttachment(dst, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
                    CVBufferSetAttachment(dst, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
                    CVBufferSetAttachment(dst, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
                    let destination = CIRenderDestination(pixelBuffer: dst)
                    destination.colorSpace = colorSpace
                    do {
                        let task = try context.startTask(toRender: image, to: destination)
                        _ = try task.waitUntilCompleted()
                    } catch {
                        return false
                    }
                    return adaptor.append(dst, withPresentationTime: pts)
                }
                if !ok {
                    stateQueue.sync { if renderError == nil { renderError = "render/append failed" } }
                    reader.cancelReading()
                    finishedVideo = true
                    videoIn.markAsFinished()
                    group.leave()
                    return
                }
                maybeEmitProgress(t / durationSec, processedMs: Int(t * 1000))
            }
        }

        if let audioOut, let audioIn {
            group.enter()
            var finishedAudio = false
            audioIn.requestMediaDataWhenReady(on: audioQueue) { [self] in
                while audioIn.isReadyForMoreMediaData && !finishedAudio {
                    if isCancelled {
                        finishedAudio = true
                        audioIn.markAsFinished()
                        group.leave()
                        return
                    }
                    guard let sample = audioOut.copyNextSampleBuffer() else {
                        finishedAudio = true
                        audioIn.markAsFinished()
                        group.leave()
                        return
                    }
                    if !audioIn.append(sample) {
                        stateQueue.sync { if renderError == nil { renderError = "audio append failed" } }
                        reader.cancelReading()
                        finishedAudio = true
                        audioIn.markAsFinished()
                        group.leave()
                        return
                    }
                }
            }
        }

        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            group.notify(queue: stateQueue) { c.resume() }
        }

        if let code = stateQueue.sync(execute: { cancelCode }) {
            throw EngineError(code)
        }
        if let r = stateQueue.sync(execute: { renderError }) {
            throw mapError(writer.error, fallback: "EXPORT_FAILED", message: r)
        }
        if reader.status == .failed { throw mapError(reader.error, fallback: "EXPORT_FAILED") }
        if writer.status == .failed { throw mapError(writer.error, fallback: "EXPORT_FAILED") }

        emit("finalizing", progress: nil, processedMs: Int(durationSec * 1000))
        await writer.finishWriting()
        guard writer.status == .completed else { throw mapError(writer.error, fallback: "EXPORT_FAILED") }

        emit("verifying", processedMs: Int(durationSec * 1000))
        let sourceAudioRange = try await info.audioTrack?.load(.timeRange)
        let output = try await verify(expectedDuration: durationSec, sourceFps: outFps,
                                      sourceWasHdr: info.isHdr, sourceAudioRange: sourceAudioRange)

        // Atomic commit: partial → final.
        let finalURL = URL(fileURLWithPath: request.finalPath)
        try? FileManager.default.removeItem(at: finalURL)
        do {
            try FileManager.default.moveItem(at: partialURL, to: finalURL)
        } catch {
            throw EngineError.exportFailed("commit failed")
        }
        var outMap = output
        outMap["localPath"] = request.finalPath
        emit("completed", progress: 1, processedMs: Int(durationSec * 1000),
             extra: ["outputPath": request.finalPath, "output": outMap])
    }

    private func verify(expectedDuration: Double, sourceFps: Double,
                        sourceWasHdr: Bool, sourceAudioRange: CMTimeRange?) async throws -> [String: Any] {
        let meta: [String: Any]
        do {
            meta = try await VideoInspector.inspect(path: request.partialPath)
        } catch {
            throw EngineError.exportFailed("output unreadable")
        }
        let w = meta["width"] as? Int ?? 0
        let h = meta["height"] as? Int ?? 0
        let rotation = meta["displayRotation"] as? Int ?? 0
        guard w == request.width, h == request.height, rotation == 0 else {
            throw EngineError.exportFailed("unexpected output geometry \(w)x\(h) r\(rotation)")
        }
        let durMs = Double(meta["durationMs"] as? Int ?? 0)
        let tolerance = max(100, 1000 / max(sourceFps, 1)) + 50
        guard abs(durMs - expectedDuration * 1000) <= tolerance else {
            throw EngineError.exportFailed("duration mismatch \(Int(durMs)) vs \(Int(expectedDuration * 1000))")
        }
        guard (meta["audioPresent"] as? Bool ?? false) == (sourceAudioRange != nil) else {
            throw EngineError.exportFailed("output audio track mismatch")
        }
        if let sourceAudioRange {
            let outputInfo = try await VideoInspector.load(URL(fileURLWithPath: request.partialPath))
            guard let outputAudioTrack = outputInfo.audioTrack else {
                throw EngineError.exportFailed("output audio track missing")
            }
            let outputAudioRange = try await outputAudioTrack.load(.timeRange)
            let sourceAudioDuration = sourceAudioRange.duration.seconds
            let outputAudioDuration = outputAudioRange.duration.seconds
            guard sourceAudioDuration.isFinite, outputAudioDuration.isFinite,
                  sourceAudioDuration > 0, outputAudioDuration > 0,
                  abs(outputAudioDuration - sourceAudioDuration) <= 0.25 else {
                throw EngineError.exportFailed("output audio duration mismatch")
            }
        }
        if request.hdrIdentity {
            guard meta["codec"] as? String == "hevc",
                  meta["codecProfile"] as? String == "main10",
                  meta["bitDepth"] as? Int == 10,
                  meta["hdrType"] as? String == "hlg",
                  meta["colorPrimaries"] as? String == (kCMFormatDescriptionColorPrimaries_ITU_R_2020 as String),
                  meta["matrix"] as? String == (kCMFormatDescriptionYCbCrMatrix_ITU_R_2020 as String),
                  meta["colorRange"] as? String == "limited" else {
                throw EngineError("HDR_EXPORT_VALIDATION_FAILED", "output is not verified Main 10 HLG")
            }
        } else if sourceWasHdr || request.sourceIsHdr {
            guard meta["codec"] as? String == "h264",
                  meta["isHdr"] as? Bool == false,
                  meta["hdrType"] as? String == "sdr",
                  meta["colorPrimaries"] as? String == (kCMFormatDescriptionColorPrimaries_ITU_R_709_2 as String),
                  meta["transfer"] as? String == (kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String),
                  meta["matrix"] as? String == (kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2 as String),
                  (meta["bitDepth"] as? Int).map({ $0 <= 8 }) ?? true else {
                throw EngineError("HDR_EXPORT_VALIDATION_FAILED", "HDR source did not produce verified SDR output")
            }
        }
        return meta
    }

    private func maybeEmitProgress(_ progress: Double, processedMs: Int) {
        let now = Date()
        let should: Bool = stateQueue.sync {
            if now.timeIntervalSince(lastProgressEmit) < 0.1 { return false }
            lastProgressEmit = now
            return true
        }
        if should { emit("encoding", progress: progress, processedMs: processedMs) }
    }

    private func mapError(_ error: Error?, fallback: String, message: String? = nil) -> EngineError {
        guard let ns = error as NSError? else { return EngineError(fallback, message ?? "") }
        // -11818 sessionWasInterrupted, -11819 mediaServicesWereReset,
        // -11847 operationInterrupted (iOS-only symbols; matched numerically).
        if ns.domain == AVFoundationErrorDomain && [-11818, -11819, -11847].contains(ns.code) {
            return EngineError("EXPORT_INTERRUPTED", ns.localizedDescription)
        }
        if ns.domain == AVFoundationErrorDomain, let code = AVError.Code(rawValue: ns.code) {
            switch code {
            case .diskFull, .outOfMemory: return EngineError("STORAGE_FULL", ns.localizedDescription)
            case .encoderNotFound, .encoderTemporarilyUnavailable:
                return EngineError("ENCODER_UNAVAILABLE", ns.localizedDescription)
            case .decoderNotFound, .decoderTemporarilyUnavailable, .fileFormatNotRecognized, .undecodableMediaData:
                return EngineError("UNSUPPORTED_CODEC", ns.localizedDescription)
            default: break
            }
        }
        if ns.domain == NSCocoaErrorDomain && ns.code == NSFileWriteOutOfSpaceError {
            return EngineError("STORAGE_FULL", ns.localizedDescription)
        }
        return EngineError(fallback, message ?? "\(ns.domain) \(ns.code)")
    }
}
