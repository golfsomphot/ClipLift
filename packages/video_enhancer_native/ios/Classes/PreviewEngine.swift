import AVFoundation
import CoreImage
import Foundation
import ImageIO

/// Renders single preview stills through the same `FilterPipeline` as export
/// (synchronized-still strategy). The original and enhanced stills of one
/// position use the exact same decoded frame time and geometry.
final class PreviewEngine {
    private let context: CIContext

    init(context: CIContext = FilterPipeline.makeContext()) {
        self.context = context
    }

    func renderFrame(_ args: [String: Any]) async throws -> [String: Any] {
        guard let source = args["sourcePath"] as? String,
              let outputPath = args["outputPath"] as? String,
              let width = (args["width"] as? NSNumber)?.intValue,
              let height = (args["height"] as? NSNumber)?.intValue, width > 0, height > 0
        else { throw EngineError.invalidMedia("bad preview request") }
        let positionMs = (args["positionMs"] as? NSNumber)?.intValue ?? 0
        let aspect = AspectMode(rawValue: args["aspectMode"] as? String ?? "original") ?? .original
        let params = FilterParams(map: args["filter"] as? [String: Any])

        let info = try await VideoInspector.load(URL(fileURLWithPath: source))
        let generator = FrameAnalyzer.imageGenerator(for: info.asset, maximumSize: .zero, exact: true)
        let time = CMTime(value: CMTimeValue(positionMs), timescale: 1000)
        let cg: CGImage
        do {
            cg = try await FrameAnalyzer.cgImage(generator, at: time)
        } catch {
            throw EngineError.invalidMedia("frame decode failed")
        }
        // The generator already applied the track transform.
        let output = FilterPipeline.apply(
            to: CIImage(cgImage: cg), orientation: .up, params: params,
            outputSize: CGSize(width: width, height: height), aspect: aspect)
        let url = URL(fileURLWithPath: outputPath)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try context.writeJPEGRepresentation(
                of: output, to: url, colorSpace: FilterPipeline.outputColorSpace,
                options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.92])
        } catch {
            throw EngineError.exportFailed("jpeg write failed")
        }
        return ["path": outputPath, "width": width, "height": height, "positionMs": positionMs]
    }
}
