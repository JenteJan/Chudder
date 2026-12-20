import Cocoa
import FlutterMacOS
import Metal
import QuartzCore

/// A CAMetalLayer under the (see-through) Flutter view for mpv to draw into:
/// the macOS side of VideoSurface (lib/wrappers/players/video_surface.dart),
/// with the same channel contract as Android's VideoSurfaceHost.
///
/// Through media_kit's texture mpv draws into an 8-bit pixel buffer that
/// Flutter samples, so HDR is tone-mapped to SDR. Into this layer mpv
/// (gpu-next, Vulkan through MoltenVK, `gpu-context=moltenvk`, the layer as
/// `wid`) presents by itself, and its swapchain takes the film's colour space:
/// for HDR10, HLG and Dolby Vision the layer becomes ITU-R BT.2100 PQ with
/// extended dynamic range and HDR10 metadata, and the system maps it to the
/// screen's headroom as it is at each moment.
///
/// The layer sits in the Flutter view's own layer, below Flutter's surfaces
/// (zPosition), so it moves with the window, and shows wherever the app
/// clears a hole (VideoHole) in its see-through view. Its bounds stay at the
/// size mpv draws (bounds * contentsScale is the swapchain's size); where the
/// picture is on screen is set with position and transform only, so moving it
/// and shrinking it into the mini player never makes mpv rebuild its
/// swapchain.
///
/// Off unless the app is started with CHUDDER_MAC_VIDEO_LAYER=1.
final class VideoLayerHost: NSObject {
  static let enabled = ProcessInfo.processInfo.environment["CHUDDER_MAC_VIDEO_LAYER"] == "1"

  /// Prototype measurement: read the last frame back (CHUDDER_MAC_VIDEO_LAYER_PROBE=1).
  static let probe = ProcessInfo.processInfo.environment["CHUDDER_MAC_VIDEO_LAYER_PROBE"] == "1"

  private let channel: FlutterMethodChannel
  private weak var view: NSView?
  private var layer: CAMetalLayer?

  /// The size mpv draws at, in pixels; zero until Dart has asked for one.
  private var buffer = CGSize.zero
  private var report: Timer?

  init(controller: FlutterViewController) {
    channel = FlutterMethodChannel(
      name: "uk.jentejan.chudder/video_surface",
      binaryMessenger: controller.engine.binaryMessenger)
    view = controller.view
    super.init()
    if Self.enabled {
      // See-through where the app draws nothing: the layer under it shows.
      controller.backgroundColor = .clear
    }
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      self.handle(call, result)
    }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "active":
      result(Self.enabled)
    case "followsMoves":
      result(true)
    case "attach":
      result(attach())
    case "layout":
      guard let values = call.arguments as? [NSNumber], values.count >= 4 else {
        result(false)
        return
      }
      let v = values.map { CGFloat($0.doubleValue) }
      layout(
        CGRect(x: v[0], y: v[1], width: v[2], height: v[3]),
        buffer: CGSize(width: values.count > 4 ? v[4] : 0, height: values.count > 5 ? v[5] : 0))
      result(true)
    case "hide":
      withoutAnimation { layer?.isHidden = true }
      result(true)
    case "detach":
      detach()
      result(true)
    case "frameRate":
      // The display's own refresh follows presentation on macOS.
      result(true)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Makes the layer, out of sight until placed, and hands it to Dart.
  private func attach() -> Bool {
    guard Self.enabled, let view = view, let host = view.layer else { return false }
    if layer == nil {
      let made = Self.probe ? TappedMetalLayer() : CAMetalLayer()
      let scale = view.window?.backingScaleFactor ?? 2
      made.contentsScale = scale
      made.anchorPoint = .zero
      made.zPosition = -1
      made.isHidden = true
      made.backgroundColor = NSColor.black.cgColor
      if buffer == .zero {
        // The screen's size until Dart asks for the film's (layerBufferSize).
        let screen = (view.window?.screen ?? NSScreen.main)?.frame.size ?? CGSize(width: 1920, height: 1080)
        buffer = CGSize(width: screen.width * scale, height: screen.height * scale)
      }
      made.bounds = CGRect(x: 0, y: 0, width: buffer.width / scale, height: buffer.height / scale)
      host.insertSublayer(made, at: 0)
      layer = made
      NSLog(
        "VideoLayerHost: attached to %@ (%d subviews), host layer geometryFlipped=%d view flipped=%d scale=%.1f buffer=%.0fx%.0f",
        String(describing: type(of: view)), view.subviews.count,
        host.isGeometryFlipped ? 1 : 0, view.isFlipped ? 1 : 0, scale, buffer.width, buffer.height)
      startReport()
    }
    guard let made = layer else { return false }
    let wid = Int64(Int(bitPattern: Unmanaged.passUnretained(made).toOpaque()))
    let size = [wid, Int64(buffer.width), Int64(buffer.height)]
    DispatchQueue.main.async { [weak self] in
      self?.channel.invokeMethod("surfaceCreated", arguments: size)
    }
    return true
  }

  /// The picture at [rect] in physical pixels of the view (top left origin),
  /// drawn at [buffer] pixels.
  private func layout(_ rect: CGRect, buffer wanted: CGSize) {
    guard let layer = layer, let view = view else { return }
    let scale = layer.contentsScale
    withoutAnimation {
      if wanted.width >= 2, wanted.height >= 2, wanted != buffer {
        // A film of another shape: mpv picks the new size up on its next frame.
        buffer = wanted
        layer.bounds = CGRect(x: 0, y: 0, width: wanted.width / scale, height: wanted.height / scale)
      }
      let size = layer.bounds.size
      guard size.width > 0, size.height > 0, rect.width > 0, rect.height > 0 else {
        layer.isHidden = true
        return
      }
      let points = CGRect(
        x: rect.minX / scale, y: rect.minY / scale,
        width: rect.width / scale, height: rect.height / scale)
      let flipped = view.layer?.isGeometryFlipped ?? true
      // In an unflipped host layer the origin is the bottom left.
      let y = flipped ? points.minY : view.bounds.height - points.maxY
      layer.position = CGPoint(x: points.minX, y: y)
      layer.transform = CATransform3DMakeScale(points.width / size.width, points.height / size.height, 1)
      layer.isHidden = false
    }
  }

  private func detach() {
    report?.invalidate()
    report = nil
    withoutAnimation { layer?.removeFromSuperlayer() }
    layer = nil
  }

  private func withoutAnimation(_ change: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    change()
    CATransaction.commit()
  }

  /// Prototype measurement: the layer's EDR state and the screen's headroom,
  /// every five seconds while the layer is shown.
  private func startReport() {
    report?.invalidate()
    report = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
      guard let self = self, let layer = self.layer, !layer.isHidden else { return }
      let screen = self.view?.window?.screen ?? NSScreen.main
      let space = layer.colorspace.flatMap { $0.name as String? } ?? "nil"
      NSLog(
        "VideoLayerHost: layer pixelFormat=%lu colorspace=%@ wantsEDR=%d EDRMetadata=%@ drawable=%.0fx%.0f frame=%@ | screen maxEDR=%.3f potential=%.3f reference=%.3f",
        layer.pixelFormat.rawValue, space, layer.wantsExtendedDynamicRangeContent ? 1 : 0,
        layer.edrMetadata == nil ? "nil" : "set", layer.drawableSize.width, layer.drawableSize.height,
        NSStringFromRect(layer.frame),
        screen?.maximumExtendedDynamicRangeColorComponentValue ?? 0,
        screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 0,
        screen?.maximumReferenceExtendedDynamicRangeColorComponentValue ?? 0)
      if let tapped = layer as? TappedMetalLayer, let line = tapped.readBack() {
        NSLog("VideoLayerHost: %@", line)
      }
    }
  }
}

/// A CAMetalLayer that keeps the texture of the last drawable taken from it,
/// for reading the picture back (prototype measurement only).
final class TappedMetalLayer: CAMetalLayer {
  private let lock = NSLock()
  private var last: MTLTexture?

  override init() { super.init() }
  override init(layer: Any) { super.init(layer: layer) }
  required init?(coder: NSCoder) { super.init(coder: coder) }

  override func nextDrawable() -> CAMetalDrawable? {
    let drawable = super.nextDrawable()
    lock.lock()
    last = drawable?.texture
    lock.unlock()
    return drawable
  }

  /// The last frame's brightest 10-bit code and how much of it is above SDR
  /// reference white (203 nits, EDR 1.0), for a PQ layer.
  func readBack() -> String? {
    lock.lock()
    let texture = last
    lock.unlock()
    guard let texture = texture, texture.pixelFormat == .bgr10a2Unorm || texture.pixelFormat == .rgb10a2Unorm,
      let queue = texture.device.makeCommandQueue()
    else { return nil }
    let width = texture.width, height = texture.height, row = width * 4
    guard let buffer = texture.device.makeBuffer(length: row * height, options: .storageModeShared),
      let commands = queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder()
    else { return nil }
    blit.copy(
      from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
      sourceSize: MTLSize(width: width, height: height, depth: 1), to: buffer, destinationOffset: 0,
      destinationBytesPerRow: row, destinationBytesPerImage: row * height)
    blit.endEncoding()
    commands.commit()
    commands.waitUntilCompleted()
    let pixels = buffer.contents().bindMemory(to: UInt32.self, capacity: width * height)
    var maxCode: UInt32 = 0
    var above = 0, count = 0
    // The last PQ code at or below 203 nits.
    let reference: UInt32 = 594
    var i = 0
    while i < width * height {
      let v = pixels[i]
      let m = max(v & 1023, (v >> 10) & 1023, (v >> 20) & 1023)
      maxCode = max(maxCode, m)
      if m > reference { above += 1 }
      count += 1
      i += 7
    }
    let nits = pqNits(Double(maxCode) / 1023)
    return String(
      format: "readback %dx%d max-code=%u (%.0f nits = EDR %.2f) above-203-nits=%.2f%%",
      width, height, maxCode, nits, nits / 203, 100 * Double(above) / Double(max(count, 1)))
  }

  private func pqNits(_ e: Double) -> Double {
    let m1 = 0.1593017578125, m2 = 78.84375, c1 = 0.8359375, c2 = 18.8515625, c3 = 18.6875
    let p = pow(e, 1 / m2)
    return 10000 * pow(max(p - c1, 0) / (c2 - c3 * p), 1 / m1)
  }
}
