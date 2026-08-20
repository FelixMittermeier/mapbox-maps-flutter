import Flutter
import Foundation
@_spi(Experimental) import MapboxMaps
import UIKit

protocol ReplayStyleMutationSink: AnyObject {
    func styleWillReload()
    func applyStyleMutation(_ mutation: @escaping (MapboxMaps.StyleManager) throws -> Void)
    func addStyleImage(
        _ image: UIImage,
        id: String,
        sdf: Bool,
        stretchX: [MapboxMaps.ImageStretches],
        stretchY: [MapboxMaps.ImageStretches],
        content: MapboxMaps.ImageContent?
    )
    func removeStyleImage(id: String)
}

/// Maintains a low-resolution Mapbox renderer for session-replay capture.
///
/// The live style is cloned once. Subsequent mutations are mirrored by
/// `StyleController`, while camera state is sampled directly for every frame.
/// Rendering and pixel conversion never walk the live UIKit hierarchy.
final class OffscreenMapSnapshotter: ReplayStyleMutationSink {
    private static let locationIndicatorLayerID = "puck"
    private typealias StyleMutation = (MapboxMaps.StyleManager) throws -> Void

    private struct StoredStyleImage {
        let image: UIImage
        let sdf: Bool
        let stretchX: [MapboxMaps.ImageStretches]
        let stretchY: [MapboxMaps.ImageStretches]
        let content: MapboxMaps.ImageContent?
    }

    private enum CaptureError: LocalizedError {
        case busy
        case disposed
        case invalidSize
        case liveStyleNotLoaded
        case liveStyleSettling
        case styleLoadFailed(String)
        case styleChangedDuringInitialization
        case imageConversionFailed

        var errorDescription: String? {
            switch self {
            case .busy: return "An offscreen map capture is already running."
            case .disposed: return "The map snapshotter has been disposed."
            case .invalidSize: return "The requested snapshot size is invalid."
            case .liveStyleNotLoaded:
                return "The live map style is not loaded yet."
            case .liveStyleSettling:
                return "The live map style is still being finalized."
            case .styleLoadFailed(let message):
                return "The offscreen map style failed to load: \(message)"
            case .styleChangedDuringInitialization:
                return "The map style changed while the offscreen renderer was initializing."
            case .imageConversionFailed: return "Could not convert the map snapshot to RGBA pixels."
            }
        }
    }

    private weak var liveMap: MapboxMap?
    private var snapshotter: Snapshotter?
    private var snapshotterGeneration: Int?
    private var styleGeneration = 0
    private var isPreparing = false
    private var isCapturing = false
    private var isDisposed = false
    private var isLiveStyleReady: Bool
    private var pendingResult: FlutterResult?
    private var pendingStyleMutations: [StyleMutation] = []
    private var pendingRemovedStyleImageIDs: Set<String> = []
    private var storedStyleImages: [String: StoredStyleImage] = [:]
    private var dirtyStyleImageIDs: Set<String> = []
    private var synchronizedStyleImageGeneration: Int?
    private var synchronizedRuntimeStyleGeneration: Int?
    private var copiedLocationImageIDs: Set<String> = []
    private var liveStyleLoadedCancelable: AnyCancelable?
    private let conversionQueue = DispatchQueue(
        label: "com.mapbox.maps.flutter.replay-snapshot-conversion",
        qos: .utility
    )

    init(liveMap: MapboxMap) {
        self.liveMap = liveMap
        // A newly constructed MapboxMap can still report its provisional
        // style as loaded. Wait for this map's first style-loaded event so the
        // one-time runtime-content reconciliation cannot run too early.
        isLiveStyleReady = false
        liveStyleLoadedCancelable = AnyCancelable(
            liveMap.onStyleLoaded.observe { [weak self] _ in
                let invalidate = {
                    guard let self, !self.isDisposed else { return }
                    // Snapshotter style loads can surface through the shared
                    // style event stream. Explicit live reloads already call
                    // `styleWillReload`; do not mistake our own in-flight load
                    // for a change to the live map.
                    guard !self.isCapturing else { return }
                    self.isLiveStyleReady = true
                    // This also covers the MapView's initial style load, which
                    // does not pass through StyleController.
                    self.storedStyleImages.removeAll()
                    self.dirtyStyleImageIDs.removeAll()
                    self.invalidateSnapshotter()
                }
                if Thread.isMainThread {
                    invalidate()
                } else {
                    DispatchQueue.main.async(execute: invalidate)
                }
            }
        )
    }

    func dispose() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !isDisposed else { return }
        isDisposed = true
        styleGeneration &+= 1
        snapshotter?.cancel()
        snapshotter = nil
        snapshotterGeneration = nil
        storedStyleImages.removeAll()
        dirtyStyleImageIDs.removeAll()
        pendingStyleMutations.removeAll()
        pendingRemovedStyleImageIDs.removeAll()
        copiedLocationImageIDs.removeAll()
        liveStyleLoadedCancelable?.cancel()
        liveStyleLoadedCancelable = nil
        finishCapture(with: flutterError(.disposed))
    }

    func styleWillReload() {
        dispatchPrecondition(condition: .onQueue(.main))
        isLiveStyleReady = false
        storedStyleImages.removeAll()
        dirtyStyleImageIDs.removeAll()
        pendingStyleMutations.removeAll()
        pendingRemovedStyleImageIDs.removeAll()
        invalidateSnapshotter()
    }

    func applyStyleMutation(_ mutation: @escaping (MapboxMaps.StyleManager) throws -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !isDisposed else { return }
        guard !isPreparing, !isCapturing,
              let snapshotter,
              snapshotterGeneration == styleGeneration else {
            pendingStyleMutations.append(mutation)
            return
        }
        do {
            try mutation(snapshotter)
        } catch {
            invalidateSnapshotter()
        }
    }

    func addStyleImage(
        _ image: UIImage,
        id: String,
        sdf: Bool,
        stretchX: [MapboxMaps.ImageStretches],
        stretchY: [MapboxMaps.ImageStretches],
        content: MapboxMaps.ImageContent?
    ) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !isDisposed else { return }
        storedStyleImages[id] = StoredStyleImage(
            image: image,
            sdf: sdf,
            stretchX: stretchX,
            stretchY: stretchY,
            content: content
        )
        pendingRemovedStyleImageIDs.remove(id)
        guard !isPreparing, !isCapturing,
              let snapshotter,
              snapshotterGeneration == styleGeneration else {
            dirtyStyleImageIDs.insert(id)
            return
        }
        do {
            try snapshotter.addImage(
                image,
                id: id,
                sdf: sdf,
                stretchX: stretchX,
                stretchY: stretchY,
                content: content
            )
            dirtyStyleImageIDs.remove(id)
        } catch {
            dirtyStyleImageIDs.insert(id)
            invalidateSnapshotter()
        }
    }

    func removeStyleImage(id: String) {
        dispatchPrecondition(condition: .onQueue(.main))
        storedStyleImages.removeValue(forKey: id)
        dirtyStyleImageIDs.remove(id)
        pendingRemovedStyleImageIDs.insert(id)
        guard !isPreparing, !isCapturing,
              let snapshotter,
              snapshotterGeneration == styleGeneration else {
            return
        }
        do {
            if snapshotter.imageExists(withId: id) {
                try snapshotter.removeImage(withId: id)
            }
            pendingRemovedStyleImageIDs.remove(id)
        } catch {
            invalidateSnapshotter()
        }
    }

    func capture(
        width: Int,
        height: Int,
        result: @escaping FlutterResult
    ) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !isDisposed else {
            result(flutterError(.disposed))
            return
        }
        guard isLiveStyleReady else {
            result(flutterError(.liveStyleNotLoaded))
            return
        }
        guard width > 0, height > 0, width <= 8192, height <= 8192 else {
            result(flutterError(.invalidSize))
            return
        }
        guard !isCapturing else {
            result(flutterError(.busy))
            return
        }

        isCapturing = true
        pendingResult = result
        prepareSnapshotter(
            size: CGSize(width: width, height: height),
            remainingAttempts: 2
        ) { [weak self] prepared in
            guard let self else { return }
            switch prepared {
            case .failure(let error):
                self.finishCapture(with: self.flutterError(error))
            case .success(let snapshotter):
                guard let liveMap = self.liveMap else {
                    self.finishCapture(with: self.flutterError(.disposed))
                    return
                }
                let captureStyleGeneration = self.styleGeneration
                snapshotter.snapshotSize = CGSize(width: width, height: height)
                snapshotter.setCamera(
                    to: liveMap.cameraState.replayCameraOptions
                )
                do {
                    try self.synchronizeStoredStyleImages(to: snapshotter)
                    try self.applyPendingStyleMutations(to: snapshotter)
                    try self.synchronizeRuntimeStyleContent(
                        from: liveMap,
                        to: snapshotter
                    )
                    try self.synchronizeLocationIndicator(
                        from: liveMap,
                        to: snapshotter
                    )
                } catch {
                    self.invalidateSnapshotter()
                    self.finishCapture(with: FlutterError(
                        code: "OFFSCREEN_SNAPSHOT_FAILED",
                        message: error.localizedDescription,
                        details: nil
                    ))
                    return
                }
                snapshotter.start(overlayHandler: nil) { [weak self] snapshotResult in
                    guard let self else { return }
                    switch snapshotResult {
                    case .failure(let error):
                        self.finishCapture(with: FlutterError(
                            code: "OFFSCREEN_SNAPSHOT_FAILED",
                            message: String(describing: error),
                            details: nil
                        ))
                    case .success(let image):
                        self.convertToRawRgba(
                            image,
                            styleGeneration: captureStyleGeneration
                        )
                    }
                }
            }
        }
    }

    private func prepareSnapshotter(
        size: CGSize,
        remainingAttempts: Int,
        completion: @escaping (Result<Snapshotter, CaptureError>) -> Void
    ) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !isDisposed, let liveMap else {
            completion(.failure(.disposed))
            return
        }
        if let snapshotter,
           snapshotterGeneration == styleGeneration,
           !isPreparing {
            completion(.success(snapshotter))
            return
        }

        let generation = styleGeneration
        let styleJSON = replayStyleJSON(from: liveMap)
        let candidate = Snapshotter(
            options: MapboxMaps.MapSnapshotOptions(
                size: size,
                pixelRatio: 1,
                showsLogo: true,
                showsAttribution: true
            )
        )
        isPreparing = true
        candidate.load(mapStyle: MapStyle(json: styleJSON)) { [weak self] error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isPreparing = false
                guard !self.isDisposed else {
                    completion(.failure(.disposed))
                    return
                }
                guard error == nil else {
                    if remainingAttempts > 1 {
                        self.prepareSnapshotter(
                            size: size,
                            remainingAttempts: remainingAttempts - 1,
                            completion: completion
                        )
                    } else {
                        completion(.failure(.styleLoadFailed(
                            error?.localizedDescription ?? "Unknown error"
                        )))
                    }
                    return
                }
                guard generation == self.styleGeneration else {
                    if remainingAttempts > 1 {
                        self.prepareSnapshotter(
                            size: size,
                            remainingAttempts: remainingAttempts - 1,
                            completion: completion
                        )
                    } else {
                        completion(.failure(.styleChangedDuringInitialization))
                    }
                    return
                }

                self.snapshotter = candidate
                self.snapshotterGeneration = generation
                completion(.success(candidate))
            }
        }
    }

    /// The live style can serialize the SDK-managed location layer without
    /// its generated images. Clone the base style without that incomplete
    /// layer; `synchronizeLocationIndicator` restores it with its images just
    /// before rendering.
    private func replayStyleJSON(from liveMap: MapboxMap) -> String {
        let styleJSON = liveMap.styleJSON
        guard let data = styleJSON.data(using: .utf8),
              var style = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let layers = style["layers"] as? [[String: Any]] else {
            return styleJSON
        }
        style["layers"] = layers.filter {
            ($0["id"] as? String) != Self.locationIndicatorLayerID
        }
        guard let sanitized = try? JSONSerialization.data(withJSONObject: style),
              let result = String(data: sanitized, encoding: .utf8) else {
            return styleJSON
        }
        return result
    }

    private func convertToRawRgba(
        _ image: UIImage,
        styleGeneration captureStyleGeneration: Int
    ) {
        conversionQueue.async { [weak self] in
            guard let self else { return }
            guard let cgImage = image.cgImage else {
                DispatchQueue.main.async {
                    self.finishCapture(
                        with: self.flutterError(.imageConversionFailed)
                    )
                }
                return
            }
            let width = Int(image.size.width.rounded())
            let height = Int(image.size.height.rounded())
            let bytesPerRow = width * 4
            var buffer = [UInt8](repeating: 0, count: height * bytesPerRow)
            let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue |
                CGImageAlphaInfo.premultipliedLast.rawValue
            let converted = buffer.withUnsafeMutableBytes { bytes -> Bool in
                guard let context = CGContext(
                    data: bytes.baseAddress,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: bytesPerRow,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: bitmapInfo
                ) else { return false }
                context.draw(
                    cgImage,
                    in: CGRect(x: 0, y: 0, width: width, height: height)
                )
                return true
            }
            let visuallyBlank = converted && self.isVisuallyBlank(buffer)
            DispatchQueue.main.async {
                guard converted else {
                    self.finishCapture(
                        with: self.flutterError(.imageConversionFailed)
                    )
                    return
                }
                if visuallyBlank {
                    self.synchronizedRuntimeStyleGeneration = nil
                    self.finishCapture(with: self.flutterError(.liveStyleSettling))
                    return
                }
                if captureStyleGeneration == self.styleGeneration {
                    self.synchronizedRuntimeStyleGeneration = captureStyleGeneration
                }
                self.finishCapture(with: [
                    "bytes": FlutterStandardTypedData(bytes: Data(buffer)),
                    "width": width,
                    "height": height,
                ])
            }
        }
    }

    private func isVisuallyBlank(_ rgba: [UInt8]) -> Bool {
        let pixelCount = rgba.count / 4
        guard pixelCount > 0 else { return true }
        let step = max(1, pixelCount / 4096)
        var sampledPixels = 0
        var nonDarkPixels = 0
        var pixel = 0
        while pixel < pixelCount {
            let offset = pixel * 4
            sampledPixels += 1
            if max(rgba[offset], max(rgba[offset + 1], rgba[offset + 2])) > 8 {
                nonDarkPixels += 1
            }
            pixel += step
        }
        return nonDarkPixels * 100 < sampledPixels
    }

    private func finishCapture(with value: Any?) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard let result = pendingResult else { return }
        pendingResult = nil
        isCapturing = false
        result(value)
    }

    private func invalidateSnapshotter() {
        styleGeneration &+= 1
        snapshotter?.cancel()
        snapshotter = nil
        snapshotterGeneration = nil
        synchronizedStyleImageGeneration = nil
        synchronizedRuntimeStyleGeneration = nil
        copiedLocationImageIDs.removeAll()
    }

    private func applyPendingStyleMutations(
        to snapshotter: Snapshotter
    ) throws {
        let mutations = pendingStyleMutations
        pendingStyleMutations.removeAll()
        for mutation in mutations {
            try mutation(snapshotter)
        }
    }

    private func synchronizeStoredStyleImages(
        to snapshotter: Snapshotter
    ) throws {
        for id in pendingRemovedStyleImageIDs
        where snapshotter.imageExists(withId: id) {
            try snapshotter.removeImage(withId: id)
        }
        pendingRemovedStyleImageIDs.removeAll()

        let imageIDs = synchronizedStyleImageGeneration == styleGeneration
            ? dirtyStyleImageIDs
            : Set(storedStyleImages.keys)
        for id in imageIDs {
            guard let stored = storedStyleImages[id] else { continue }
            try snapshotter.addImage(
                stored.image,
                id: id,
                sdf: stored.sdf,
                stretchX: stored.stretchX,
                stretchY: stored.stretchY,
                content: stored.content
            )
        }
        dirtyStyleImageIDs.subtract(imageIDs)
        synchronizedStyleImageGeneration = styleGeneration
    }

    /// `styleJSON` contains the loaded base style but not sources and layers
    /// added at runtime. Copy missing live content while a renderer warms up.
    /// Once it produces a nonblank image, later app mutations are mirrored by
    /// `StyleController` without rescanning the full style.
    private func synchronizeRuntimeStyleContent(
        from liveMap: MapboxMap,
        to snapshotter: Snapshotter
    ) throws {
        guard synchronizedRuntimeStyleGeneration != styleGeneration else {
            return
        }
        let sources = liveMap.allSourceIdentifiers
        let layers = liveMap.allLayerIdentifiers.filter {
            $0.id != Self.locationIndicatorLayerID
        }
        for source in sources
        where !snapshotter.sourceExists(withId: source.id) {
            try snapshotter.addSource(
                withId: source.id,
                properties: liveMap.sourceProperties(for: source.id)
            )
        }

        for layer in layers
        where !snapshotter.layerExists(withId: layer.id) {
            try snapshotter.addLayer(
                with: liveMap.layerProperties(for: layer.id),
                layerPosition: .default
            )
        }
    }

    /// LocationComponent mutates its special style layer directly, bypassing
    /// StyleController. Refresh its changing position/bearing/accuracy and
    /// copy its runtime images immediately before each snapshot.
    private func synchronizeLocationIndicator(
        from liveMap: MapboxMap,
        to snapshotter: Snapshotter
    ) throws {
        let layerID = Self.locationIndicatorLayerID
        guard liveMap.layerExists(withId: layerID) else {
            if snapshotter.layerExists(withId: layerID) {
                try snapshotter.removeLayer(withId: layerID)
            }
            copiedLocationImageIDs.removeAll()
            return
        }

        let properties = try liveMap.layerProperties(for: layerID)
        let paint = properties["paint"] as? [String: Any] ?? properties
        for property in ["top-image", "bearing-image", "shadow-image"] {
            guard let imageID = paint[property] as? String,
                  !copiedLocationImageIDs.contains(imageID),
                  let image = liveMap.image(withId: imageID) else {
                continue
            }
            try snapshotter.addImage(image, id: imageID)
            copiedLocationImageIDs.insert(imageID)
        }

        if snapshotter.layerExists(withId: layerID) {
            try snapshotter.setLayerProperties(
                for: layerID,
                properties: properties
            )
        } else {
            try snapshotter.addLayer(
                with: properties,
                layerPosition: .default
            )
        }
    }

    private func flutterError(_ error: CaptureError) -> FlutterError {
        FlutterError(
            code: "OFFSCREEN_SNAPSHOT_FAILED",
            message: error.localizedDescription,
            details: nil
        )
    }
}

private extension MapboxMaps.CameraState {
    var replayCameraOptions: MapboxMaps.CameraOptions {
        MapboxMaps.CameraOptions(
            center: center,
            padding: padding,
            zoom: zoom,
            bearing: bearing,
            pitch: pitch
        )
    }
}
