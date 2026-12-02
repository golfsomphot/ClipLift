import AVFoundation
import CoreMedia
import Foundation

/// Typed engine error; `code` matches the Dart `EngineErrorCode.wire` values.
struct EngineError: Error, CustomStringConvertible {
    let code: String
    let message: String

    init(_ code: String, _ message: String = "") {
        self.code = code
        self.message = message
    }

    var description: String { "\(code): \(message)" }

    static func invalidMedia(_ m: String = "") -> EngineError { EngineError("INVALID_MEDIA", m) }
    static func unsupportedCodec(_ m: String = "") -> EngineError { EngineError("UNSUPPORTED_CODEC", m) }
    static func exportFailed(_ m: String = "") -> EngineError { EngineError("EXPORT_FAILED", m) }
}

struct VideoTrackInfo {
    let asset: AVURLAsset
    let videoTrack: AVAssetTrack
    let audioTrack: AVAssetTrack?
    let naturalSize: CGSize
    let transform: CGAffineTransform
    let duration: CMTime
    let nominalFps: Float
    let minFrameDuration: CMTime
    let videoFormat: CMFormatDescription?
    let audioFormat: CMFormatDescription?
    let isDecodable: Bool
    let isHdr: Bool
    let estimatedDataRate: Float

    var orientation: CGImagePropertyOrientation { FilterPipeline.orientation(for: transform) }

    var displaySize: CGSize {
        let r = FilterPipeline.rotationDegrees(for: transform)
        return r % 180 == 0 ? naturalSize : CGSize(width: naturalSize.height, height: naturalSize.width)
    }

    var codecName: String? {
        guard let f = videoFormat else { return nil }
        return VideoInspector.codecName(CMFormatDescriptionGetMediaSubType(f))
    }

    var audioIsAAC: Bool {
        guard let f = audioFormat, let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(f)?.pointee else {
            return false
        }
        return asbd.mFormatID == kAudioFormatMPEG4AAC
    }
}

enum VideoInspector {
    static func load(_ url: URL) async throws -> VideoTrackInfo {
        guard FileManager.default.fileExists(atPath: url.path) else { throw EngineError.invalidMedia("missing file") }
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let isReadable: Bool
        let duration: CMTime
        do {
            (isReadable, duration) = try await asset.load(.isReadable, .duration)
        } catch {
            throw EngineError.invalidMedia("load failed")
        }
        guard isReadable else { throw EngineError.invalidMedia("not readable") }
        let videoTracks = try await asset.loadTracks(withMediaType: .video)
        guard let video = videoTracks.first else { throw EngineError.invalidMedia("no video track") }
        let audio = try await asset.loadTracks(withMediaType: .audio).first

        let (size, transform, fps, minDur, formats, decodable, rate) = try await video.load(
            .naturalSize, .preferredTransform, .nominalFrameRate, .minFrameDuration, .formatDescriptions,
            .isDecodable, .estimatedDataRate)
        let hdr = try await video.load(.mediaCharacteristics).contains(.containsHDRVideo)
        var audioFormat: CMFormatDescription?
        if let audio {
            audioFormat = try await audio.load(.formatDescriptions).first
        }
        let videoFormat = formats.first
        return VideoTrackInfo(
            asset: asset,
            videoTrack: video,
            audioTrack: audio,
            naturalSize: size,
            transform: transform,
            duration: duration,
            nominalFps: fps,
            minFrameDuration: minDur,
            videoFormat: videoFormat,
            audioFormat: audioFormat,
            isDecodable: decodable,
            isHdr: hdr || isHdrTransfer(videoFormat) || hasDolbyVisionConfig(videoFormat),
            estimatedDataRate: rate)
    }

    static func isHdrTransfer(_ format: CMFormatDescription?) -> Bool {
        guard let format,
              let t = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
        else { return false }
        return t == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String)
            || t == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String)
    }

    static func codecName(_ subtype: FourCharCode) -> String {
        switch subtype {
        case kCMVideoCodecType_H264: return "h264"
        case kCMVideoCodecType_HEVC, kCMVideoCodecType_HEVCWithAlpha: return "hevc"
        case kCMVideoCodecType_AppleProRes422, kCMVideoCodecType_AppleProRes4444, kCMVideoCodecType_AppleProRes422HQ,
             kCMVideoCodecType_AppleProRes422LT, kCMVideoCodecType_AppleProRes422Proxy:
            return "prores"
        case kCMVideoCodecType_MPEG4Video: return "mpeg4"
        default:
            let chars = [24, 16, 8, 0].map { Character(UnicodeScalar(UInt8((subtype >> $0) & 0xFF))) }
            return String(chars).trimmingCharacters(in: .whitespaces)
        }
    }

    static func ext(_ format: CMFormatDescription?, _ key: CFString) -> String? {
        guard let format else { return nil }
        return CMFormatDescriptionGetExtension(format, extensionKey: key) as? String
    }

    static func hdrType(_ format: CMFormatDescription?, isHdr: Bool) -> String {
        if hasDolbyVisionConfig(format) { return "dolbyVision" }
        let transfer = ext(format, kCMFormatDescriptionExtension_TransferFunction)
        if transfer == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String) { return "hlg" }
        if transfer == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String) { return "pq" }
        return isHdr ? "unknown" : "sdr"
    }

    static func hasDolbyVisionConfig(_ format: CMFormatDescription?) -> Bool {
        guard let format else { return false }
        if CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_DolbyVisionHEVC { return true }
        guard let atoms = CMFormatDescriptionGetExtension(format,
            extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any] else {
            return false
        }
        return atoms["dvcC"] != nil || atoms["dvvC"] != nil
    }

    /// HEVC configuration record, when the container exposes its hvcC atom.
    static func hevcProfileAndDepth(_ format: CMFormatDescription?) -> (profile: Int, bitDepth: Int)? {
        guard let format,
              CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_HEVC,
              let atoms = CMFormatDescriptionGetExtension(format,
                  extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any],
              let data = atoms["hvcC"] as? Data, data.count >= 19 else { return nil }
        let profile = Int(data[1] & 0x1F)
        let luma = 8 + Int(data[17] & 0x07)
        let chroma = 8 + Int(data[18] & 0x07)
        guard luma == chroma else { return nil }
        return (profile, luma)
    }

    static func bitDepth(_ format: CMFormatDescription?) -> Int? {
        if let depth = hevcProfileAndDepth(format)?.bitDepth { return depth }
        if let format, let depth = CMFormatDescriptionGetExtension(format,
            extensionKey: kCMFormatDescriptionExtension_BitsPerComponent) as? NSNumber {
            return depth.intValue
        }
        return nil
    }

    /// Metadata map consumed by Dart `VideoMetadata.fromMap`.
    static func inspect(path: String) async throws -> [String: Any] {
        let url = URL(fileURLWithPath: path)
        let info = try await load(url)
        guard info.isDecodable else { throw EngineError.unsupportedCodec(info.codecName ?? "unknown") }
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        let durationMs = info.duration.isNumeric ? Int((info.duration.seconds * 1000).rounded()) : 0
        let vfr: Bool? = {
            guard info.nominalFps > 0, info.minFrameDuration.isNumeric, info.minFrameDuration.seconds > 0 else { return nil }
            let maxFps = 1 / info.minFrameDuration.seconds
            return abs(maxFps - Double(info.nominalFps)) / Double(info.nominalFps) > 0.1
        }()
        var map: [String: Any] = [
            "localPath": path,
            "width": Int(info.naturalSize.width.rounded()),
            "height": Int(info.naturalSize.height.rounded()),
            "displayRotation": FilterPipeline.rotationDegrees(for: info.transform),
            "durationMs": durationMs,
            "nominalFps": Double(info.nominalFps),
            "audioPresent": info.audioTrack != nil,
            "isHdr": info.isHdr,
            "hdrType": hdrType(info.videoFormat, isHdr: info.isHdr),
        ]
        if let vfr { map["variableFrameRate"] = vfr }
        if let c = info.codecName { map["codec"] = c }
        if let f = info.audioFormat {
            map["audioCodec"] = codecName(CMFormatDescriptionGetMediaSubType(f))
        }
        if let v = ext(info.videoFormat, kCMFormatDescriptionExtension_ColorPrimaries) { map["colorPrimaries"] = v }
        if let v = ext(info.videoFormat, kCMFormatDescriptionExtension_TransferFunction) { map["transfer"] = v }
        if let v = ext(info.videoFormat, kCMFormatDescriptionExtension_YCbCrMatrix) { map["matrix"] = v }
        if let format = info.videoFormat {
            if let depth = bitDepth(format) { map["bitDepth"] = depth }
            if let profile = hevcProfileAndDepth(format)?.profile {
                map["codecProfile"] = profile == 2 ? "main10" : profile == 1 ? "main" : "unknown"
            }
            if let fullRange = CMFormatDescriptionGetExtension(format,
                extensionKey: kCMFormatDescriptionExtension_FullRangeVideo) as? Bool {
                map["colorRange"] = fullRange ? "full" : "limited"
            }
        }
        if let size = attrs?[.size] as? NSNumber { map["byteSize"] = size.intValue }
        if info.estimatedDataRate > 0 { map["videoBitrate"] = Int(info.estimatedDataRate) }
        return map
    }
}
