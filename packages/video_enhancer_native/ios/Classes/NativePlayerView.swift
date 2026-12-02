import AVFoundation
import CoreImage
import Flutter
import UIKit

/// Platform view factory for `video_enhancer_native/player`.
final class NativePlayerViewFactory: NSObject, FlutterPlatformViewFactory {
    private let messenger: FlutterBinaryMessenger

    init(messenger: FlutterBinaryMessenger) {
        self.messenger = messenger
    }

    func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
        NativePlayerView(viewId: viewId, args: args as? [String: Any] ?? [:], messenger: messenger)
    }

    func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
        FlutterStandardMessageCodec.sharedInstance()
    }
}

/// UIView whose backing layer is an AVPlayerLayer: the system composites the
/// video directly (correct colour / HDR handling, no texture copies).
final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

/// Live preview player. Frames go through the same `FilterPipeline` as export
/// via an AVVideoComposition, so what plays is what gets exported.
///
/// Channel `video_enhancer_native/player_<id>`:
/// - Dart → native: `play`, `pause`, `seekTo {positionMs}`, `setFilter {filter}`, `dispose`
/// - native → Dart: `state {positionMs, durationMs, playing, ready, width, height}`
final class NativePlayerView: NSObject, FlutterPlatformView {
    private let container = PlayerLayerView()
    private let channel: FlutterMethodChannel
    private let player = AVPlayer()
    private var item: AVPlayerItem?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?
    private var rateObservation: NSKeyValueObservation?
    private var orientation: CGImagePropertyOrientation = .up
    private var naturalDisplaySize: CGSize = .zero

    private let paramsLock = NSLock()
    private var params = FilterParams.identity
    private static let context = FilterPipeline.makeContext()

    init(viewId: Int64, args: [String: Any], messenger: FlutterBinaryMessenger) {
        channel = FlutterMethodChannel(name: "video_enhancer_native/player_\(viewId)", binaryMessenger: messenger)
        super.init()
        container.backgroundColor = .black
        container.playerLayer.videoGravity = .resizeAspect
        container.playerLayer.player = player
        player.actionAtItemEnd = .pause
        params = FilterParams(map: args["filter"] as? [String: Any])
        channel.setMethodCallHandler { [weak self] call, result in
            self?.handle(call, result: result)
        }
        if let path = args["path"] as? String {
            let start = (args["positionMs"] as? NSNumber)?.intValue ?? 0
            load(path: path, startMs: start)
        }
    }

    func view() -> UIView { container }

    deinit {
        teardown()
    }

    private func teardown() {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        statusObservation = nil
        rateObservation = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        channel.setMethodCallHandler(nil)
    }

    // MARK: loading

    private func load(path: String, startMs: Int) {
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let tracks = try await asset.loadTracks(withMediaType: .video)
                if let track = tracks.first {
                    let (size, transform) = try await track.load(.naturalSize, .preferredTransform)
                    self.orientation = FilterPipeline.orientation(for: transform)
                    let r = FilterPipeline.rotationDegrees(for: transform)
                    self.naturalDisplaySize = r % 180 == 0 ? size : CGSize(width: size.height, height: size.width)
                }
                let composition = try await self.makeComposition(asset: asset)
                let item = AVPlayerItem(asset: asset)
                item.videoComposition = composition
                self.attach(item: item, startMs: startMs)
            } catch {
                // Fall back to plain playback (no live filter) rather than nothing.
                self.attach(item: AVPlayerItem(asset: asset), startMs: startMs)
            }
        }
    }

    private func makeComposition(asset: AVAsset) async throws -> AVVideoComposition {
        let handler: (AVAsynchronousCIImageFilteringRequest) -> Void = { [weak self] request in
            guard let self else { return request.finish(with: request.sourceImage, context: nil) }
            self.paramsLock.lock()
            let p = self.params
            self.paramsLock.unlock()
            let source = request.sourceImage
            let renderSize = request.renderSize
            if p.isIdentity {
                return request.finish(with: source, context: nil)
            }
            // The composition normally delivers frames already in display
            // orientation; only re-orient if the extent is still the storage size.
            let ext = source.extent.size
            let needsOrient = self.orientation != .up
                && abs(ext.width - renderSize.width) > 1 && abs(ext.width - renderSize.height) <= 1
            let out = FilterPipeline.apply(
                to: source, orientation: needsOrient ? self.orientation : .up, params: p,
                outputSize: renderSize, aspect: .original)
            request.finish(with: out, context: NativePlayerView.context)
        }
        let composition: AVMutableVideoComposition
        if #available(iOS 16.0, *) {
            composition = try await AVMutableVideoComposition.videoComposition(
                with: asset, applyingCIFiltersWithHandler: handler)
        } else {
            composition = AVMutableVideoComposition(asset: asset, applyingCIFiltersWithHandler: handler)
        }
        // Preview in SDR Rec.709, the same colour space the export produces.
        composition.colorPrimaries = AVVideoColorPrimaries_ITU_R_709_2
        composition.colorTransferFunction = AVVideoTransferFunction_ITU_R_709_2
        composition.colorYCbCrMatrix = AVVideoYCbCrMatrix_ITU_R_709_2
        return composition
    }

    private func attach(item: AVPlayerItem, startMs: Int) {
        self.item = item
        player.replaceCurrentItem(with: item)
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if item.status == .readyToPlay {
                    self.seek(ms: startMs)
                }
                self.sendState()
            }
        }
        rateObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.sendState() }
        }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 30), queue: .main
        ) { [weak self] _ in
            self?.sendState()
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            self?.player.pause()
            self?.sendState()
        }
    }

    // MARK: control

    private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        let args = call.arguments as? [String: Any] ?? [:]
        switch call.method {
        case "play":
            if let item, item.currentTime() >= item.duration - CMTime(value: 1, timescale: 20) {
                player.seek(to: .zero)
            }
            player.play()
            result(nil)
        case "pause":
            player.pause()
            result(nil)
        case "seekTo":
            seek(ms: (args["positionMs"] as? NSNumber)?.intValue ?? 0)
            result(nil)
        case "setFilter":
            let p = FilterParams(map: args["filter"] as? [String: Any])
            paramsLock.lock()
            let changed = p != params
            params = p
            paramsLock.unlock()
            // Re-render the paused frame with the new parameters.
            if changed && player.timeControlStatus != .playing { refreshFrame() }
            result(nil)
        case "dispose":
            teardown()
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func seek(ms: Int) {
        player.seek(
            to: CMTime(value: CMTimeValue(max(0, ms)), timescale: 1000),
            toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func refreshFrame() {
        guard let item else { return }
        // Re-assigning the composition invalidates cached frames.
        if let c = item.videoComposition?.mutableCopy() as? AVMutableVideoComposition {
            item.videoComposition = c
        }
        player.seek(to: item.currentTime(), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func sendState() {
        guard let item else { return }
        let duration = item.duration.isNumeric ? Int(item.duration.seconds * 1000) : 0
        let position = item.currentTime().isNumeric ? Int(item.currentTime().seconds * 1000) : 0
        channel.invokeMethod("state", arguments: [
            "positionMs": max(0, position),
            "durationMs": max(0, duration),
            "playing": player.timeControlStatus == .playing || player.rate > 0,
            "ready": item.status == .readyToPlay,
            "width": Int(naturalDisplaySize.width),
            "height": Int(naturalDisplaySize.height),
        ])
    }
}
