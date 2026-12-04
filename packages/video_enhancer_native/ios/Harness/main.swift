// macOS verification harness for the UIKit-free iOS engine files.
// Build & run: packages/video_enhancer_native/ios/Harness/run_harness.sh
//
// Generates owned synthetic fixtures, then exercises inspect / analyze /
// renderFrame / export (identity + filtered, rotation, FPS downsample, PCM
// audio re-encode, silent source), cancellation and the single-job lock.

import AVFoundation
import CoreImage
import Foundation

var failures = 0
func check(_ cond: Bool, _ msg: String) {
    print(cond ? "  PASS  \(msg)" : "  FAIL  \(msg)")
    if !cond { failures += 1 }
}

let workDir = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : NSTemporaryDirectory())
    .appendingPathComponent("ve_harness")

// MARK: - Fixture generation

enum AudioKind { case none, aac, pcm }

func makeFixture(name: String, width: Int, height: Int, fps: Int, seconds: Double, rotate90: Bool,
                 audio: AudioKind, dark: Bool = false, fileType: AVFileType = .mp4) async throws -> String {
    let url = workDir.appendingPathComponent(name)
    let writer = try AVAssetWriter(outputURL: url, fileType: fileType)
    let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000],
    ])
    if rotate90 { vIn.transform = CGAffineTransform(rotationAngle: .pi / 2) }
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
    ])
    writer.add(vIn)
    var aIn: AVAssetWriterInput?
    let sampleRate = 48_000.0
    if audio != .none {
        let settings: [String: Any] = audio == .aac
            ? [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000]
            : [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 2,
               AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
               AVLinearPCMIsNonInterleaved: false]
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        writer.add(input)
        aIn = input
    }
    writer.startWriting()
    writer.startSession(atSourceTime: .zero)

    let frames = Int(Double(fps) * seconds)
    // Video and audio must be fed concurrently or the writer's interleaving
    // stalls one input forever.
    async let videoDone: Void = {
    var rng = SystemRandomNumberGenerator()
    for i in 0..<frames {
        while !vIn.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
        CVPixelBufferLockBaseAddress(pb!, [])
        let base = CVPixelBufferGetBaseAddress(pb!)!.assumingMemoryBound(to: UInt8.self)
        let bpr = CVPixelBufferGetBytesPerRow(pb!)
        let shift = i * 4
        for y in 0..<height {
            for x in 0..<width {
                let o = y * bpr + x * 4
                // Soft (slightly blurred-looking) gradient + coarse checker + noise.
                let checker = (((x + shift) / 40) + (y / 40)) % 2 == 0 ? 40 : 0
                let noise = Int(UInt8.random(in: 0...24, using: &rng)) - 12
                let scale = dark ? 0.25 : 1.0
                let r = Int(Double(60 + (x * 120) / width + checker) * scale) + noise
                let g = Int(Double(80 + (y * 100) / height + checker) * scale) + noise
                let b = Int(Double(120 + checker) * scale) + noise
                base[o] = UInt8(clamping: b); base[o + 1] = UInt8(clamping: g); base[o + 2] = UInt8(clamping: r); base[o + 3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(pb!, [])
        adaptor.append(pb!, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps)))
    }
    vIn.markAsFinished()
    }()

    async let audioDone: Void = {
    if let aIn {
        // 1 kHz sine, 1024-frame buffers.
        let total = Int(sampleRate * seconds)
        var written = 0
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kLinearPCMFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16,
            mReserved: 0)
        var fmt: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                       magicCookie: nil, extensions: nil, formatDescriptionOut: &fmt)
        while written < total {
            while !aIn.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
            let n = min(1024, total - written)
            var data = [Int16](repeating: 0, count: n * 2)
            for k in 0..<n {
                let v = Int16(sin(2 * .pi * 1000 * Double(written + k) / sampleRate) * 8000)
                data[2 * k] = v; data[2 * k + 1] = v
            }
            var block: CMBlockBuffer?
            CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: n * 4, blockAllocator: nil,
                                               customBlockSource: nil, offsetToData: 0, dataLength: n * 4, flags: 0,
                                               blockBufferOut: &block)
            data.withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: n * 4) }
            var sample: CMSampleBuffer?
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(
                allocator: nil, dataBuffer: block!, formatDescription: fmt!, sampleCount: n,
                presentationTimeStamp: CMTime(value: CMTimeValue(written), timescale: CMTimeScale(sampleRate)),
                packetDescriptions: nil, sampleBufferOut: &sample)
            aIn.append(sample!)
            written += n
        }
        aIn.markAsFinished()
    }
    }()
    _ = try await (videoDone, audioDone)
    await writer.finishWriting()
    precondition(writer.status == .completed, "fixture write failed: \(String(describing: writer.error))")
    return url.path
}

// MARK: - Export helper

final class EventCollector {
    var events: [[String: Any]] = []
    let lock = NSLock()
    func add(_ e: [String: Any]) { lock.lock(); events.append(e); lock.unlock() }
    func terminal(for job: String) -> [String: Any]? {
        lock.lock(); defer { lock.unlock() }
        return events.last { ($0["jobId"] as? String) == job && ["completed", "cancelled", "failed"].contains($0["stage"] as? String ?? "") }
    }
    func all(for job: String) -> [[String: Any]] {
        lock.lock(); defer { lock.unlock() }
        return events.filter { ($0["jobId"] as? String) == job }
    }
}

let collector = EventCollector()

func waitTerminal(_ job: String, timeout: Double = 120) async -> [String: Any]? {
    let start = Date()
    while Date().timeIntervalSince(start) < timeout {
        if let t = collector.terminal(for: job) { return t }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
    return nil
}

var jobCounter = 0
func exportRequest(_ src: String, w: Int, h: Int, aspect: String = "original", fps: Int? = nil,
                   filter: [String: Any] = [:]) -> [String: Any] {
    jobCounter += 1
    let id = "job\(jobCounter)"
    var m: [String: Any] = [
        "jobId": id, "sourcePath": src,
        "partialPath": workDir.appendingPathComponent("\(id).partial.mp4").path,
        "finalPath": workDir.appendingPathComponent("\(id).mp4").path,
        "width": w, "height": h, "aspectMode": aspect, "videoBitrate": 8_000_000, "audioBitrate": 192_000,
        "filter": filter, "sourceIsHdr": false,
    ]
    if let fps { m["targetFps"] = fps }
    return m
}

func runExport(_ req: [String: Any], label: String) async -> [String: Any]? {
    let started = Date()
    do {
        try ExportEngine.shared.start(ExportRequest(map: req))
    } catch {
        check(false, "\(label): start threw \(error)")
        return nil
    }
    let job = req["jobId"] as! String
    guard let t = await waitTerminal(job) else { check(false, "\(label): timed out"); return nil }
    let evs = collector.all(for: job)
    let seqs = evs.compactMap { $0["sequence"] as? Int }
    check(seqs == seqs.sorted() && Set(seqs).count == seqs.count, "\(label): sequences strictly increasing")
    let progress = evs.filter { ($0["stage"] as? String) == "encoding" }.compactMap { $0["progress"] as? Double }
    check(progress == progress.sorted(), "\(label): encoding progress monotonic (\(progress.count) events)")
    check((t["stage"] as? String) == "completed", "\(label): completed (\(t["stage"] ?? "?") \(t["errorCode"] ?? "") \(t["errorMessage"] ?? ""))")
    check(!FileManager.default.fileExists(atPath: req["partialPath"] as! String), "\(label): partial removed")
    print(String(format: "        elapsed %.2fs", Date().timeIntervalSince(started)))
    return t["output"] as? [String: Any]
}

func lapVariance(ofJpeg path: String) -> Double {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil),
          let s = FrameAnalyzer.stats(for: img) else { return -1 }
    return s["laplacianVariance"] as? Double ?? -1
}

// MARK: - Tests

@main
struct Harness {
    static func main() async {
        try? FileManager.default.removeItem(at: workDir)
        try! FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        ExportEngine.shared.eventSink = { collector.add($0) }
        do {
            print("== Fixtures")
            let landscape = try await makeFixture(name: "land_720p30_aac.mp4", width: 1280, height: 720, fps: 30, seconds: 3, rotate90: false, audio: .aac)
            let portrait = try await makeFixture(name: "port_rot90_60fps_aac.mp4", width: 1280, height: 720, fps: 60, seconds: 2, rotate90: true, audio: .aac)
            let pcm = try await makeFixture(name: "pcm_audio.mov", width: 640, height: 360, fps: 30, seconds: 2, rotate90: false, audio: .pcm, fileType: .mov)
            let silent = try await makeFixture(name: "silent_dark.mp4", width: 640, height: 360, fps: 24, seconds: 2, rotate90: false, audio: .none, dark: true)
            let long = try await makeFixture(name: "long_cancel.mp4", width: 1920, height: 1080, fps: 30, seconds: 8, rotate90: false, audio: .aac)
            let corrupt = workDir.appendingPathComponent("corrupt.mp4").path
            FileManager.default.createFile(atPath: corrupt, contents: Data(repeating: 0x42, count: 4096))

            print("== Inspect")
            let m1 = try await VideoInspector.inspect(path: landscape)
            check(m1["width"] as? Int == 1280 && m1["height"] as? Int == 720, "landscape size \(m1["width"]!)x\(m1["height"]!)")
            check(m1["codec"] as? String == "h264", "codec h264")
            check(m1["audioPresent"] as? Bool == true, "audio present")
            check(abs((m1["durationMs"] as? Int ?? 0) - 3000) <= 50, "duration ~3000 (\(m1["durationMs"]!))")
            let m2 = try await VideoInspector.inspect(path: portrait)
            check(m2["displayRotation"] as? Int == 90, "rotation 90 (\(m2["displayRotation"]!))")
            check(abs((m2["nominalFps"] as? Double ?? 0) - 60) < 1, "nominal fps 60 (\(m2["nominalFps"]!))")
            let m4 = try await VideoInspector.inspect(path: silent)
            check(m4["audioPresent"] as? Bool == false, "silent has no audio")
            do {
                _ = try await VideoInspector.inspect(path: corrupt)
                check(false, "corrupt file rejected")
            } catch let e as EngineError {
                check(e.code == "INVALID_MEDIA", "corrupt file → \(e.code)")
            }

            print("== Analyze")
            let a1 = try await FrameAnalyzer.analyze(path: landscape, maxFrames: 8, maxEdge: 360)
            let f1 = a1["frames"] as? [[String: Any]] ?? []
            check(f1.count == 8, "8 frames sampled (\(f1.count))")
            let aDark = try await FrameAnalyzer.analyze(path: silent, maxFrames: 8, maxEdge: 360)
            let meanBright = f1.compactMap { $0["lumaMean"] as? Double }.reduce(0, +) / Double(max(f1.count, 1))
            let fd = aDark["frames"] as? [[String: Any]] ?? []
            let meanDark = fd.compactMap { $0["lumaMean"] as? Double }.reduce(0, +) / Double(max(fd.count, 1))
            check(meanDark < 0.28 && meanBright > meanDark, String(format: "dark clip luma %.3f < bright %.3f", meanDark, meanBright))
            print("        sample frame stats: \(f1.first ?? [:])")

            print("== Preview stills")
            let preview = PreviewEngine()
            let enhancedFilter: [String: Any] = ["sharpen": 0.6, "denoise": 0.2, "clarity": 0.5, "contrast": 1.05, "saturation": 1.03, "exposureEv": 0]
            let orig = try await preview.renderFrame(["sourcePath": landscape, "positionMs": 1000, "width": 1920, "height": 1080,
                                                      "aspectMode": "original", "filter": [:], "outputPath": workDir.appendingPathComponent("p_orig.jpg").path])
            let enh = try await preview.renderFrame(["sourcePath": landscape, "positionMs": 1000, "width": 1920, "height": 1080,
                                                     "aspectMode": "original", "filter": enhancedFilter, "outputPath": workDir.appendingPathComponent("p_enh.jpg").path])
            check(FileManager.default.fileExists(atPath: orig["path"] as! String), "original still written")
            let lo = lapVariance(ofJpeg: orig["path"] as! String), le = lapVariance(ofJpeg: enh["path"] as! String)
            check(le > lo, String(format: "enhanced still has more detail energy (lap var %.1f → %.1f)", lo, le))
            let pr = try await preview.renderFrame(["sourcePath": portrait, "positionMs": 500, "width": 540, "height": 960,
                                                    "aspectMode": "original", "filter": [:], "outputPath": workDir.appendingPathComponent("p_port.jpg").path])
            if let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: pr["path"] as! String) as CFURL, nil),
               let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
                check(img.width == 540 && img.height == 960, "portrait still oriented \(img.width)x\(img.height)")
            }

            print("== Export: landscape 720p → 1080p, filters on")
            if let out = await runExport(exportRequest(landscape, w: 1920, h: 1080, filter: enhancedFilter), label: "1080p") {
                check(out["width"] as? Int == 1920 && out["height"] as? Int == 1080, "output 1920x1080")
                check(out["codec"] as? String == "h264", "output h264")
                check(out["audioPresent"] as? Bool == true, "audio preserved")
                if let outputPath = out["localPath"] as? String {
                    let outputInfo = try await VideoInspector.load(URL(fileURLWithPath: outputPath))
                    let audioRange = try await outputInfo.audioTrack?.load(.timeRange)
                    check(abs((audioRange?.duration.seconds ?? 0) - 3) <= 0.25,
                          "audio duration within 250ms")
                }
                check(abs((out["durationMs"] as? Int ?? 0) - 3000) <= 100, "duration within 100ms (\(out["durationMs"]!))")
                check((out["byteSize"] as? Int ?? 0) > 0, "byteSize \(out["byteSize"] ?? 0)")
            }
            let srcAttrs = try FileManager.default.attributesOfItem(atPath: landscape)
            check((srcAttrs[.size] as? Int ?? 0) > 0, "source still present/unmodified")

            print("== Export: portrait rotated 60fps → 1080x1920 @30fps, identity")
            if let out = await runExport(exportRequest(portrait, w: 1080, h: 1920, fps: 30), label: "portrait30") {
                check(out["width"] as? Int == 1080 && out["height"] as? Int == 1920 && out["displayRotation"] as? Int == 0,
                      "rotation baked into pixels (\(out["width"]!)x\(out["height"]!) r\(out["displayRotation"]!))")
                check(abs((out["nominalFps"] as? Double ?? 0) - 30) < 1.5, "downsampled to ~30fps (\(out["nominalFps"]!))")
                check(abs((out["durationMs"] as? Int ?? 0) - 2000) <= 100, "duration preserved (\(out["durationMs"]!))")
            }

            print("== Export: 9:16 fit and crop from landscape")
            _ = await runExport(exportRequest(landscape, w: 720, h: 1280, aspect: "fit916"), label: "fit916")
            _ = await runExport(exportRequest(landscape, w: 720, h: 1280, aspect: "crop916"), label: "crop916")

            print("== Export: PCM audio re-encoded to AAC")
            if let out = await runExport(exportRequest(pcm, w: 1280, h: 720), label: "pcm") {
                check(out["audioPresent"] as? Bool == true, "audio present after re-encode (\(out["audioCodec"] ?? "-"))")
            }

            print("== Export: silent source stays silent")
            if let out = await runExport(exportRequest(silent, w: 1280, h: 720, filter: ["denoise": 0.35, "exposureEv": 0.04]), label: "silent") {
                check(out["audioPresent"] as? Bool == false, "no audio track added")
            }

            print("== Lock + cancellation")
            let longReq = exportRequest(long, w: 1920, h: 1080, filter: enhancedFilter)
            try ExportEngine.shared.start(ExportRequest(map: longReq))
            do {
                try ExportEngine.shared.start(ExportRequest(map: exportRequest(landscape, w: 1280, h: 720)))
                check(false, "second job rejected")
            } catch let e as EngineError {
                check(e.code == "EXPORT_BUSY", "second job → EXPORT_BUSY")
            }
            let longId = longReq["jobId"] as! String
            while !collector.all(for: longId).contains(where: { ($0["progress"] as? Double ?? 0) > 0.05 }) {
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            ExportEngine.shared.cancel(longId)
            ExportEngine.shared.cancel(longId) // idempotent
            let t = await waitTerminal(longId)
            check((t?["stage"] as? String) == "cancelled", "cancel → cancelled (\(t?["stage"] ?? "nil"))")
            check(collector.all(for: longId).filter { ["completed", "cancelled", "failed"].contains($0["stage"] as? String ?? "") }.count == 1,
                  "exactly one terminal event")
            check(!FileManager.default.fileExists(atPath: longReq["partialPath"] as! String), "partial cleaned after cancel")
            check(!FileManager.default.fileExists(atPath: longReq["finalPath"] as! String), "no final after cancel")
            check(ExportEngine.shared.status(longId)?["stage"] as? String == "cancelled", "status snapshot = cancelled")
            check(ExportEngine.shared.activeJobId == nil, "lock released")
        } catch {
            check(false, "unexpected error \(error)")
        }
        print(failures == 0 ? "\nALL HARNESS CHECKS PASSED" : "\n\(failures) HARNESS CHECK(S) FAILED")
        print("artifacts: \(workDir.path)")
        exit(failures == 0 ? 0 : 1)
    }
}
