import AVFoundation
import CoreGraphics
import CoreImage
import Foundation

/// Samples up to N evenly spaced frames at ≤ maxEdge and computes luma
/// statistics (spec §5). Decisions are made in Dart (`PresetAnalyzer`).
enum FrameAnalyzer {
    static func imageGenerator(for asset: AVAsset, maximumSize: CGSize, exact: Bool) -> AVAssetImageGenerator {
        let g = AVAssetImageGenerator(asset: asset)
        g.appliesPreferredTrackTransform = true
        g.maximumSize = maximumSize
        if exact {
            g.requestedTimeToleranceBefore = .zero
            g.requestedTimeToleranceAfter = .zero
        } else {
            g.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 2)
            g.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 2)
        }
        return g
    }

    static func cgImage(_ generator: AVAssetImageGenerator, at time: CMTime) async throws -> CGImage {
        if #available(iOS 16.0, macOS 13.0, *) {
            return try await generator.image(at: time).image
        } else {
            return try generator.copyCGImage(at: time, actualTime: nil)
        }
    }

    static func analyze(path: String, maxFrames: Int, maxEdge: Int) async throws -> [String: Any] {
        let info = try await VideoInspector.load(URL(fileURLWithPath: path))
        let generator = imageGenerator(
            for: info.asset, maximumSize: CGSize(width: maxEdge, height: maxEdge), exact: false)
        let seconds = max(info.duration.seconds, 0)
        let count = max(1, min(maxFrames, 8))
        var frames: [[String: Any]] = []
        for i in 0..<count {
            // Evenly spaced, avoiding the very first/last frame.
            let t = seconds * (Double(i) + 0.5) / Double(count)
            guard let image = try? await cgImage(generator, at: CMTime(seconds: t, preferredTimescale: 600)),
                  let stats = stats(for: image)
            else { continue }
            frames.append(stats)
        }
        let display = info.displaySize
        return [
            "frames": frames,
            "sourceShortEdge": Int(min(display.width, display.height)),
        ]
    }

    /// Luma statistics of an image converted to 8-bit grey.
    static func stats(for image: CGImage) -> [String: Any]? {
        let w = image.width
        let h = image.height
        guard w >= 3, h >= 3 else { return nil }
        var pixels = [UInt8](repeating: 0, count: w * h)
        let ok: Bool = pixels.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(
                data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        return stats(gray: pixels, width: w, height: h)
    }

    static func stats(gray p: [UInt8], width w: Int, height h: Int) -> [String: Any] {
        var hist = [Int](repeating: 0, count: 256)
        var sum = 0
        for v in p {
            hist[Int(v)] += 1
            sum += Int(v)
        }
        let n = Double(p.count)
        func percentile(_ q: Double) -> Double {
            let target = Int(q * n)
            var acc = 0
            for i in 0..<256 {
                acc += hist[i]
                if acc > target { return Double(i) / 255 }
            }
            return 1
        }
        let clippedHigh = Double(hist[250...].reduce(0, +)) / n
        let clippedLow = Double(hist[0...5].reduce(0, +)) / n

        // Laplacian variance and Immerkær noise estimate over the interior.
        var lapSum = 0.0
        var lapSq = 0.0
        var noiseAbs = 0.0
        for y in 1..<(h - 1) {
            let r0 = (y - 1) * w, r1 = y * w, r2 = (y + 1) * w
            for x in 1..<(w - 1) {
                let c = Int(p[r1 + x])
                let up = Int(p[r0 + x]), dn = Int(p[r2 + x]), lf = Int(p[r1 + x - 1]), rt = Int(p[r1 + x + 1])
                let lap = Double(up + dn + lf + rt - 4 * c)
                lapSum += lap
                lapSq += lap * lap
                let corners = Int(p[r0 + x - 1]) + Int(p[r0 + x + 1]) + Int(p[r2 + x - 1]) + Int(p[r2 + x + 1])
                let m = corners - 2 * (up + dn + lf + rt) + 4 * c
                noiseAbs += Double(abs(m))
            }
        }
        let interior = Double((w - 2) * (h - 2))
        let lapMean = lapSum / interior
        let lapVar = max(0, lapSq / interior - lapMean * lapMean)
        let sigma = (Double.pi / 2).squareRoot() * noiseAbs / (6 * interior)
        return [
            "lumaMean": Double(sum) / n / 255,
            "lumaP5": percentile(0.05),
            "lumaP95": percentile(0.95),
            "clippedHighlights": clippedHigh,
            "clippedShadows": clippedLow,
            "laplacianVariance": lapVar,
            "noiseSigma": sigma,
        ]
    }
}
