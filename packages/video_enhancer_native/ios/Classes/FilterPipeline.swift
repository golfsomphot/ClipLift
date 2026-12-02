import CoreImage
import CoreGraphics
import Foundation
import Metal

/// Bounded physical filter parameters (mapped from UI values in Dart:
/// `FilterParams.fromSettings`). Kept UIKit-free so the macOS harness can
/// compile this file.
struct FilterParams: Equatable {
    var sharpen: Double = 0      // 0...1.5
    var denoise: Double = 0      // 0...1
    var clarity: Double = 0      // 0...1
    var contrast: Double = 1     // 0.8...1.2
    var saturation: Double = 1   // 0.7...1.3
    var exposureEv: Double = 0   // -0.5...0.5

    static let identity = FilterParams()

    init() {}

    init(map: [String: Any]?) {
        func d(_ key: String, _ fallback: Double) -> Double {
            (map?[key] as? NSNumber)?.doubleValue ?? fallback
        }
        sharpen = min(max(d("sharpen", 0), 0), 1.5)
        denoise = min(max(d("denoise", 0), 0), 1)
        clarity = min(max(d("clarity", 0), 0), 1)
        contrast = min(max(d("contrast", 1), 0.8), 1.2)
        saturation = min(max(d("saturation", 1), 0.7), 1.3)
        exposureEv = min(max(d("exposureEv", 0), -0.5), 0.5)
    }

    var isIdentity: Bool { self == .identity }
}

enum AspectMode: String {
    case original
    case fit916
    case crop916
}

/// Shared Core Image filter chain used by both preview stills and export so
/// that the two agree (spec §7). Pipeline order:
/// orient → denoise → aspect fit/crop + resize (Lanczos) → sharpen → clarity → colour.
final class FilterPipeline {
    /// Filter radii are defined for a 1080-pixel short edge and scaled with
    /// the output so a 540p preview still looks like the 1080p export.
    static let referenceShortEdge: CGFloat = 1080

    static func makeContext() -> CIContext {
        let options: [CIContextOption: Any] = [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB) as Any,
            .cacheIntermediates: false,
        ]
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device, options: options)
        }
        return CIContext(options: options)
    }

    /// Output colour space for SDR Rec.709 deliverables.
    static let outputColorSpace: CGColorSpace = CGColorSpace(name: CGColorSpace.itur_709) ?? CGColorSpaceCreateDeviceRGB()

    /// Applies orientation, geometry and filters.
    /// - Parameters:
    ///   - image: decoded frame in storage orientation.
    ///   - orientation: display orientation derived from the track transform.
    static func apply(
        to image: CIImage,
        orientation: CGImagePropertyOrientation,
        params: FilterParams,
        outputSize: CGSize,
        aspect: AspectMode
    ) -> CIImage {
        var img = image.oriented(orientation)
        img = img.transformed(by: CGAffineTransform(translationX: -img.extent.origin.x, y: -img.extent.origin.y))
        let srcSize = img.extent.size
        guard srcSize.width > 0, srcSize.height > 0, outputSize.width > 0, outputSize.height > 0 else { return img }

        // 1. Denoise at source resolution.
        if params.denoise > 0.001 {
            img = img.clampedToExtent().applyingFilter("CINoiseReduction", parameters: [
                "inputNoiseLevel": 0.01 + 0.05 * params.denoise,
                "inputSharpness": 0.0,
            ]).cropped(to: CGRect(origin: .zero, size: srcSize))
        }

        // 2. Geometry.
        let scaleFit = min(outputSize.width / srcSize.width, outputSize.height / srcSize.height)
        let scaleFill = max(outputSize.width / srcSize.width, outputSize.height / srcSize.height)
        let scale: CGFloat
        switch aspect {
        case .fit916: scale = scaleFit
        // "original" keeps the aspect ratio; fill only trims even-rounding slivers.
        case .original, .crop916: scale = scaleFill
        }
        img = resize(img, scale: scale)
        let scaled = img.extent.size
        img = img.transformed(by: CGAffineTransform(
            translationX: ((outputSize.width - scaled.width) / 2).rounded(),
            y: ((outputSize.height - scaled.height) / 2).rounded()))
        let outRect = CGRect(origin: .zero, size: outputSize)

        // 3. Detail filters at output resolution with normalized radii.
        let k = max(min(outputSize.width, outputSize.height) / referenceShortEdge, 0.25)
        if params.sharpen > 0.001 {
            img = img.clampedToExtent().applyingFilter("CISharpenLuminance", parameters: [
                kCIInputSharpnessKey: params.sharpen,
                kCIInputRadiusKey: 1.5 * k,
            ]).cropped(to: img.extent)
        }
        if params.clarity > 0.001 {
            img = img.clampedToExtent().applyingFilter("CIUnsharpMask", parameters: [
                kCIInputRadiusKey: 18 * k,
                kCIInputIntensityKey: 0.6 * params.clarity,
            ]).cropped(to: img.extent)
        }

        // 4. Colour.
        if abs(params.exposureEv) > 0.0001 {
            img = img.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: params.exposureEv])
        }
        if abs(params.contrast - 1) > 0.0001 || abs(params.saturation - 1) > 0.0001 {
            img = img.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: params.saturation,
                kCIInputContrastKey: params.contrast,
                kCIInputBrightnessKey: 0.0,
            ])
        }

        // Letterbox / crop to the exact output rectangle.
        let background = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: outRect)
        return img.cropped(to: outRect).composited(over: background)
    }

    private static func resize(_ img: CIImage, scale: CGFloat) -> CIImage {
        if abs(scale - 1) < 0.0001 { return img }
        let target = CGRect(x: 0, y: 0, width: img.extent.width * scale, height: img.extent.height * scale)
        // Lanczos for both directions (anti-aliases on downscale). Clamp first
        // so edges do not fade to transparent/black.
        return img.clampedToExtent().applyingFilter("CILanczosScaleTransform", parameters: [
            kCIInputScaleKey: scale,
            kCIInputAspectRatioKey: 1.0,
        ]).cropped(to: target)
    }

    /// Maps a track's preferredTransform to an EXIF-style orientation.
    static func orientation(for transform: CGAffineTransform) -> CGImagePropertyOrientation {
        let angle = atan2(transform.b, transform.a) * 180 / .pi
        let mirrored = (transform.a * transform.d - transform.b * transform.c) < 0
        switch Int(angle.rounded()) {
        case 90: return mirrored ? .leftMirrored : .right
        case -90, 270: return mirrored ? .rightMirrored : .left
        case 180, -180: return mirrored ? .downMirrored : .down
        default: return mirrored ? .upMirrored : .up
        }
    }

    static func rotationDegrees(for transform: CGAffineTransform) -> Int {
        let angle = Int((atan2(transform.b, transform.a) * 180 / .pi).rounded())
        return ((angle % 360) + 360) % 360
    }
}
