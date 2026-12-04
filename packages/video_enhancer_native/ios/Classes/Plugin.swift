import AVFoundation
import Flutter
import Photos
import PhotosUI
import UIKit
import UniformTypeIdentifiers
import VideoToolbox

/// Flutter glue: MethodChannel for requests, EventChannel for export events.
/// Heavy work runs off the main thread; results are delivered on main.
public class VideoEnhancerNativePlugin: NSObject, FlutterPlugin, FlutterStreamHandler {
    private var eventSink: FlutterEventSink?
    private let preview = PreviewEngine()
    private var picker: VideoPickerCoordinator?
    private var backgroundObserver: NSObjectProtocol?

    public static func register(with registrar: FlutterPluginRegistrar) {
        let instance = VideoEnhancerNativePlugin()
        let methods = FlutterMethodChannel(name: "video_enhancer_native/methods", binaryMessenger: registrar.messenger())
        let events = FlutterEventChannel(name: "video_enhancer_native/events", binaryMessenger: registrar.messenger())
        registrar.addMethodCallDelegate(instance, channel: methods)
        events.setStreamHandler(instance)
        registrar.register(
            NativePlayerViewFactory(messenger: registrar.messenger()), withId: "video_enhancer_native/player")
        instance.observeLifecycle()
        ExportEngine.shared.eventSink = { [weak instance] event in
            DispatchQueue.main.async { instance?.eventSink?(event) }
        }
    }

    private func observeLifecycle() {
        // GPU work is not permitted in the background on iOS; interrupt the
        // job explicitly instead of risking black/corrupt frames (spec §4.5).
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { _ in
            ExportEngine.shared.interruptActive()
        }
    }

    public func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
        eventSink = events
        return nil
    }

    public func onCancel(withArguments arguments: Any?) -> FlutterError? {
        eventSink = nil
        return nil
    }

    private func flutterError(_ error: Error) -> FlutterError {
        if let e = error as? EngineError {
            return FlutterError(code: e.code, message: e.message, details: nil)
        }
        return FlutterError(code: "UNKNOWN", message: "\(error)", details: nil)
    }

    private func runAsync(_ result: @escaping FlutterResult, _ body: @escaping () async throws -> Any?) {
        Task.detached(priority: .userInitiated) {
            do {
                let value = try await body()
                DispatchQueue.main.async { result(value) }
            } catch {
                let err = self.flutterError(error)
                DispatchQueue.main.async { result(err) }
            }
        }
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "pickVideo":
            guard let dir = args["destinationDir"] as? String else {
                return result(FlutterError(code: "INVALID_MEDIA", message: "missing destinationDir", details: nil))
            }
            pickVideo(destinationDir: dir, result: result)
        case "inspect":
            let path = args["path"] as? String ?? ""
            runAsync(result) { try await VideoInspector.inspect(path: path) }
        case "analyze":
            let path = args["path"] as? String ?? ""
            let frames = (args["maxFrames"] as? NSNumber)?.intValue ?? 8
            let edge = (args["maxEdge"] as? NSNumber)?.intValue ?? 360
            runAsync(result) { try await FrameAnalyzer.analyze(path: path, maxFrames: frames, maxEdge: edge) }
        case "renderFrame":
            runAsync(result) { [preview] in try await preview.renderFrame(args) }
        case "capabilities":
            result(capabilities(args))
        case "startExport":
            do {
                let request = try ExportRequest(map: args)
                result(try ExportEngine.shared.start(request))
            } catch {
                result(flutterError(error))
            }
        case "getJobStatus":
            result(ExportEngine.shared.status(args["jobId"] as? String ?? ""))
        case "cancelExport":
            ExportEngine.shared.cancel(args["jobId"] as? String ?? "")
            result(nil)
        case "saveToGallery":
            saveToGallery(path: args["path"] as? String ?? "", result: result)
        case "setKeepScreenOn":
            UIApplication.shared.isIdleTimerDisabled = args["enabled"] as? Bool ?? false
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    // MARK: capabilities

    private func capabilities(_ args: [String: Any]) -> [String: Any] {
        let candidates = args["candidates"] as? [[String: Any]] ?? []
        let source = args["source"] as? [String: Any] ?? [:]
        let hdrType = source["hdrType"] as? String ?? "unknown"
        let canToneMap = ["hlg", "pq", "dolbyVision"].contains(hdrType)
        // H.264 hardware encoders on supported iPhones handle up to 4096 px
        // and 2160p60-equivalent throughput. Heuristic: verify per device in M7.
        let supported: [Bool] = candidates.map { c in
            let w = (c["width"] as? NSNumber)?.intValue ?? 0
            let h = (c["height"] as? NSNumber)?.intValue ?? 0
            let fps = (c["fps"] as? NSNumber)?.intValue ?? 30
            return w > 0 && h > 0 && max(w, h) <= 4096 && w * h * fps <= 3840 * 2160 * 60
        }
        var map: [String: Any] = [
            "supported": supported,
            // AVAssetReader converts recognized HDR transfers to BT.709
            // before delivering BGRA. ExportJob verifies the SDR output.
            "hdrToneMapping": canToneMap,
            // A writer settings probe is not proof that 10-bit frames survive
            // the full pipeline. Keep HDR disabled until that path is built.
            "hdrEncoderCandidate": hdrEncoderCandidate(),
            "hdrPipelineReady": false,
        ]
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
        if let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let free = values.volumeAvailableCapacityForImportantUsage {
            map["freeDiskBytes"] = free
        }
        return map
    }

    private func hdrEncoderCandidate() -> Bool {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("cliplift-hdr-capability-\(UUID().uuidString).mp4")
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return false }
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: 1080,
            AVVideoHeightKey: 1920,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 20_000_000,
                AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel,
            ],
        ]
        return writer.canApply(outputSettings: settings, forMediaType: .video)
    }

    // MARK: picker

    private func pickVideo(destinationDir: String, result: @escaping FlutterResult) {
        guard let root = topViewController() else {
            return result(FlutterError(code: "UNKNOWN", message: "no view controller", details: nil))
        }
        var config = PHPickerConfiguration()
        config.filter = .videos
        config.selectionLimit = 1
        // Keep the original encoding (no automatic transcode to H.264).
        config.preferredAssetRepresentationMode = .current
        let coordinator = VideoPickerCoordinator(destinationDir: destinationDir) { [weak self] value in
            DispatchQueue.main.async {
                result(value)
                self?.picker = nil
            }
        }
        picker = coordinator
        let controller = PHPickerViewController(configuration: config)
        controller.delegate = coordinator
        controller.presentationController?.delegate = coordinator
        root.present(controller, animated: true)
    }

    private func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        var top = scenes.flatMap { $0.windows }.first { $0.isKeyWindow }?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }

    // MARK: save

    private func saveToGallery(path: String, result: @escaping FlutterResult) {
        guard FileManager.default.fileExists(atPath: path) else {
            return result(FlutterError(code: "INVALID_MEDIA", message: "missing file", details: nil))
        }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async {
                    result(FlutterError(code: "PERMISSION_DENIED", message: "photo add access denied", details: nil))
                }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: URL(fileURLWithPath: path))
            }) { success, error in
                DispatchQueue.main.async {
                    if success {
                        result(nil)
                    } else {
                        let ns = error as NSError?
                        let code = ns?.code == PHPhotosError.accessUserDenied.rawValue ? "PERMISSION_DENIED" : "EXPORT_FAILED"
                        result(FlutterError(code: code, message: "save failed", details: nil))
                    }
                }
            }
        }
    }
}

/// PHPicker delegate that copies the picked movie into the session workspace.
final class VideoPickerCoordinator: NSObject, PHPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
    private let destinationDir: String
    private let completion: (Any?) -> Void
    private var finished = false
    private var selectionInProgress = false

    init(destinationDir: String, completion: @escaping (Any?) -> Void) {
        self.destinationDir = destinationDir
        self.completion = completion
    }

    private func finish(_ value: Any?) {
        DispatchQueue.main.async {
            guard !self.finished else { return }
            self.finished = true
            self.completion(value)
        }
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        guard !selectionInProgress else { return }
        finish(nil) // swipe-to-dismiss = PICK_CANCELLED
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        selectionInProgress = !results.isEmpty
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider else { return finish(nil) }
        let type = provider.registeredTypeIdentifiers.first {
            UTType($0)?.conforms(to: .movie) ?? false
        } ?? UTType.movie.identifier
        provider.loadFileRepresentation(forTypeIdentifier: type) { [self] url, error in
            guard let url else {
                return finish(FlutterError(code: "INVALID_MEDIA", message: "load failed", details: nil))
            }
            // The provided file is deleted when this handler returns: copy now.
            let ext = url.pathExtension.isEmpty ? "mov" : url.pathExtension.lowercased()
            let dir = URL(fileURLWithPath: destinationDir)
            let dest = dir.appendingPathComponent("source.\(ext)")
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.copyItem(at: url, to: dest)
                finish(dest.path)
            } catch {
                let ns = error as NSError
                let code = ns.code == NSFileWriteOutOfSpaceError ? "STORAGE_FULL" : "INVALID_MEDIA"
                finish(FlutterError(code: code, message: "copy failed", details: nil))
            }
        }
    }
}
