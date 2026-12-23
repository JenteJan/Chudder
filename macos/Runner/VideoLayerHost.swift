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
/// Opaque black sits under the layer and the whole app, so the desktop never
/// shows through. The window's scale is followed when it changes screens, and
/// extended dynamic range is turned on again from the main thread whenever
/// MoltenVK turns it on, so the screen raises its headroom.
///
/// On by default on Apple silicon. An Intel Mac keeps the texture: the layer
/// was never tried on one. CHUDDER_MAC_VIDEO_LAYER=0 or 1 overrides, for tests;
/// broken hands mpv a layer it cannot draw into, to see the texture take over.
final class VideoLayerHost: NSObject {
  private static let override = ProcessInfo.processInfo.environment["CHUDDER_MAC_VIDEO_LAYER"]

  static let enabled: Bool = {
    switch override {
    case "0": return false
    case "1", "broken": return true
    default:
      #if arch(arm64)
        return MTLCreateSystemDefaultDevice() != nil
      #else
        return false
      #endif
    }
  }()

  /// For tests: read the last frame back (CHUDDER_MAC_VIDEO_LAYER_PROBE=1).
  static let probe = ProcessInfo.processInfo.environment["CHUDDER_MAC_VIDEO_LAYER_PROBE"] == "1"

  private let channel: FlutterMethodChannel

  /// The macOS side of Dart's HDR model (DisplayHdr, `chudder/hdr`): facts
  /// only - whether the window's screen can show extended dynamic range and
  /// its name, and whether the picture in the layer is in it now.
  private let hdrChannel: FlutterMethodChannel

  /// What Dart last heard of the screen and the picture: told only changes.
  private var toldScreen: (hdr: Bool, name: String, headroom: Double)?
  private var toldPicture = false

  private weak var view: NSView?
  private var layer: CAMetalLayer?

  /// Opaque black under the video layer and the whole app: wherever the app
  /// is see-through and the picture does not reach - its letterbox, a hole
  /// the layer has not caught up with - black shows, as it did before the
  /// app was see-through, never the desktop behind the window.
  private var backing: CALayer?

  /// The size mpv draws at, in pixels; zero until Dart has asked for one.
  private var buffer = CGSize.zero

  /// The size mpv is to draw at once the window has stopped changing.
  private var resizing: DispatchWorkItem?

  /// Where Dart last put the picture, in its physical pixels, and the pixel
  /// ratio it measured them at: placed again when the layer's scale changes.
  private var placed: (rect: CGRect, ratio: CGFloat)?

  private var observers: [NSObjectProtocol] = []
  private weak var screen: NSScreen?
  private var report: Timer?

  init(controller: FlutterViewController) {
    channel = FlutterMethodChannel(
      name: "uk.jentejan.chudder/video_surface",
      binaryMessenger: controller.engine.binaryMessenger)
    hdrChannel = FlutterMethodChannel(
      name: "chudder/hdr",
      binaryMessenger: controller.engine.binaryMessenger)
    view = controller.view
    super.init()
    hdrChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      self.handleHdr(call, result)
    }
    if Self.enabled {
      // See-through where the app draws nothing: the layer under it shows.
      controller.backgroundColor = .clear
      installBacking()
      observeScreen()
    }
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      self.handle(call, result)
    }
  }

  deinit {
    for observer in observers {
      NotificationCenter.default.removeObserver(observer)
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
        buffer: CGSize(width: values.count > 4 ? v[4] : 0, height: values.count > 5 ? v[5] : 0),
        ratio: values.count > 6 ? v[6] : 0)
      result(true)
    case "hide":
      hiddenByDart = true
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

  /// `chudder/hdr`, as Windows' runner answers it (hdr_channel.cpp). HDR
  /// video needs the layer: through the texture it is SDR.
  private func handleHdr(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "supported":
      result(Self.enabled)
    case "displayHdr":
      let screen = screenState
      toldScreen = screen
      result(["hdr": screen.hdr, "name": screen.name, "headroom": screen.headroom])
    case "reportsPicture":
      result(Self.enabled)
    case "setHdr":
      // Nothing to switch on the window: the layer's swapchain takes the
      // film's colour space, and mpv sets it (target-colorspace-hint).
      result(true)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// The window's screen: whether it can show extended dynamic range at
  /// all (its potential headroom; the headroom it has now moves with the
  /// brightness and the room, and is 1 until something asks for EDR), its
  /// name, and that potential headroom. Not the headroom of the moment: on a
  /// MacBook Pro's screen it was still told as 1.2 while a film showed
  /// highlights at six times white.
  private var screenState: (hdr: Bool, name: String, headroom: Double) {
    let screen = view?.window?.screen ?? NSScreen.main
    let potential = Double(screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1)
    return (potential > 1, screen?.localizedName ?? "", max(1, potential))
  }

  /// Tells Dart of a change of screen, or of what the screen can show.
  private func tellScreen() {
    guard Self.enabled else { return }
    let screen = screenState
    if let told = toldScreen, told == screen { return }
    toldScreen = screen
    if Self.probe {
      NSLog("VideoLayerHost: HDR screen %@ edr=%d headroom=%.2f", screen.name, screen.hdr ? 1 : 0, screen.headroom)
    }
    hdrChannel.invokeMethod(
      "displayHdrChanged", arguments: ["hdr": screen.hdr, "name": screen.name, "headroom": screen.headroom])
  }

  /// Tells Dart whether the picture in the layer is in extended dynamic
  /// range now.
  private func tellPicture(_ hdr: Bool) {
    if hdr == toldPicture { return }
    toldPicture = hdr
    hdrChannel.invokeMethod("pictureHdrChanged", arguments: hdr)
  }

  /// Makes the layer, out of sight until placed, and hands it to Dart.
  private func attach() -> Bool {
    guard Self.enabled, let view = view, let host = view.layer else { return false }
    installBacking()
    if layer == nil {
      let made = Self.probe ? TappedMetalLayer() : CAMetalLayer()
      let scale = windowScale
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
      if let backing = backing {
        host.insertSublayer(made, above: backing)
      } else {
        host.insertSublayer(made, at: 0)
      }
      layer = made
      screen = view.window?.screen
      NSLog(
        "VideoLayerHost: attached to %@ (%d subviews), host layer geometryFlipped=%d view flipped=%d scale=%.1f buffer=%.0fx%.0f",
        String(describing: type(of: view)), view.subviews.count,
        host.isGeometryFlipped ? 1 : 0, view.isFlipped ? 1 : 0, scale, buffer.width, buffer.height)
      if Self.probe { startReport() }
      watchEdr(made)
    }
    guard let made = layer else { return false }
    let target: CALayer = Self.override == "broken" ? backing ?? made : made
    let wid = Int64(Int(bitPattern: Unmanaged.passUnretained(target).toOpaque()))
    let size = [wid, Int64(buffer.width), Int64(buffer.height)]
    DispatchQueue.main.async { [weak self] in
      self?.channel.invokeMethod("surfaceCreated", arguments: size)
    }
    return true
  }

  /// The window's scale now: points to pixels on the screen it is on.
  private var windowScale: CGFloat {
    view?.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
  }

  /// The picture at [rect] in physical pixels of the view (top left origin),
  /// measured by Dart at the pixel ratio [ratio], drawn at [buffer] pixels.
  ///
  /// [rect] goes back to points with Dart's own ratio, not the window's
  /// scale: after a move to a screen of another scale Flutter keeps its old
  /// ratio until the window is next resized, and the two differ until then.
  /// Dividing by the other one put the picture at half or double its size.
  private func layout(_ rect: CGRect, buffer wanted: CGSize, ratio: CGFloat) {
    guard let layer = layer, let view = view else { return }
    let ratio = ratio > 0 ? ratio : windowScale
    placed = (rect, ratio)
    withoutAnimation {
      updateBacking()
      let scale = windowScale
      var resized = false
      if wanted.width >= 2, wanted.height >= 2, wanted != buffer {
        if layer.isHidden || abs(wanted.width / wanted.height - buffer.width / max(buffer.height, 1)) > 0.01 {
          // A film of another shape: mpv picks the new size up on its next frame.
          resizing?.cancel()
          resizing = nil
          buffer = wanted
          resized = true
        } else {
          // The window's size changed: the picture is scaled until it has
          // stopped, rather than a new swapchain for every step of a drag.
          resizeOnceStill(to: wanted)
        }
      } else if wanted == buffer {
        resizing?.cancel()
        resizing = nil
      }
      if resized || scale != layer.contentsScale {
        resize(layer, scale: scale)
      }
      let size = layer.bounds.size
      guard size.width > 0, size.height > 0, rect.width > 0, rect.height > 0 else {
        hiddenByDart = true
        layer.isHidden = true
        return
      }
      let points = CGRect(
        x: rect.minX / ratio, y: rect.minY / ratio,
        width: rect.width / ratio, height: rect.height / ratio)
      let flipped = view.layer?.isGeometryFlipped ?? true
      // In an unflipped host layer the origin is the bottom left.
      let y = flipped ? points.minY : view.bounds.height - points.maxY
      layer.position = CGPoint(x: points.minX, y: y)
      layer.transform = CATransform3DMakeScale(points.width / size.width, points.height / size.height, 1)
      hiddenByDart = false
      layer.isHidden = false
    }
  }

  private func resizeOnceStill(to wanted: CGSize) {
    resizing?.cancel()
    let work = DispatchWorkItem { [weak self] in
      guard let self = self, self.layer != nil, let placed = self.placed else { return }
      self.resizing = nil
      self.withoutAnimation {
        self.buffer = wanted
        if let layer = self.layer { self.resize(layer, scale: self.windowScale) }
        if !self.hiddenByDart { self.layout(placed.rect, buffer: wanted, ratio: placed.ratio) }
      }
    }
    resizing = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
  }

  /// The layer at [scale] (the window's), its bounds kept at [buffer] pixels:
  /// bounds * contentsScale is the size mpv's swapchain follows, so a change
  /// of scale alone leaves the swapchain as it is, and a new buffer is a
  /// resize mpv picks up on its next frame (while paused the system scales
  /// the last frame to the new bounds until then).
  private func resize(_ layer: CAMetalLayer, scale: CGFloat) {
    guard buffer.width > 0, buffer.height > 0, scale > 0 else { return }
    layer.contentsScale = scale
    layer.bounds = CGRect(x: 0, y: 0, width: buffer.width / scale, height: buffer.height / scale)
  }

  /// Whether the layer asked for extended dynamic range when last looked at.
  private var edrOn = false
  private var edrWatch: Timer?
  private var edrObservation: NSKeyValueObservation?

  /// Whether Dart has the layer out of sight (hidden, or placed nowhere).
  private var hiddenByDart = true

  /// MoltenVK turns extended dynamic range on from mpv's thread when it
  /// makes an HDR swapchain, and the screen never hears of it: on the
  /// built-in XDR the headroom stayed at 1.2 and PQ was tone-mapped to SDR
  /// until the window happened to change screens. A change the main thread
  /// commits is heard: the headroom rises at once (16 on the XDR).
  ///
  /// Heard as MoltenVK sets it (key-value observing, on mpv's thread, handed
  /// to the main thread): the first HDR picture is shown again as HDR at
  /// once. Looked at only four times a second, it came up to 250 ms late,
  /// the film's first moments tone-mapped to SDR. The timer stays as a
  /// fallback for a change made without the setter.
  private func watchEdr(_ layer: CAMetalLayer) {
    edrWatch?.invalidate()
    edrWatch = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
      self?.followEdr()
    }
    edrObservation = layer.observe(\.wantsExtendedDynamicRangeContent) { [weak self] _, _ in
      DispatchQueue.main.async { self?.followEdr() }
    }
  }

  private func followEdr() {
    guard let layer = layer else { return }
    let on = layer.wantsExtendedDynamicRangeContent
    if on == edrOn { return }
    edrOn = on
    NSLog("VideoLayerHost: EDR %@", on ? "on" : "off")
    tellPicture(on)
    if on { showAgain("EDR on") }
  }

  /// The layer out of sight and back in two commits, as a move to another
  /// screen does, so the screen hears it wants extended dynamic range.
  /// Turning wantsExtendedDynamicRangeContent off and on instead raised the
  /// headroom too, but the system then ignored the HDR10 metadata: no tone
  /// mapping, PQ clipped at white on an SDR screen. Out of sight now, it is
  /// heard when it is shown again.
  private func showAgain(_ reason: String) {
    guard let layer = layer, edrOn, !layer.isHidden else { return }
    let window = view?.window
    NSLog(
      "VideoLayerHost: shown again (%@), window visible=%d onScreen=%d screen=%@", reason,
      window?.isVisible ?? false ? 1 : 0, window?.occlusionState.contains(.visible) ?? false ? 1 : 0,
      window?.screen?.localizedName ?? "nil")
    withoutAnimation { layer.isHidden = true }
    CATransaction.flush()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self, weak layer] in
      // Unless Dart has hidden it meanwhile, or placed it (shown) already.
      guard let self = self, let layer = layer, layer === self.layer, !self.hiddenByDart else { return }
      self.withoutAnimation { layer.isHidden = false }
    }
  }

  private func detach() {
    edrWatch?.invalidate()
    edrWatch = nil
    edrObservation?.invalidate()
    edrObservation = nil
    edrOn = false
    tellPicture(false)
    hiddenByDart = true
    report?.invalidate()
    report = nil
    resizing?.cancel()
    resizing = nil
    withoutAnimation { layer?.removeFromSuperlayer() }
    layer = nil
    placed = nil
  }

  /// Black under everything, the size of the view, once the app is see-through.
  private func installBacking() {
    guard Self.enabled, backing == nil, let host = view?.layer else { return }
    let black = CALayer()
    black.backgroundColor = NSColor.black.cgColor
    black.isOpaque = true
    black.zPosition = -2
    black.anchorPoint = .zero
    black.frame = host.bounds
    black.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
    // No implicit animation: it has to be where the window is at once.
    black.actions = ["bounds": NSNull(), "position": NSNull(), "frame": NSNull(), "hidden": NSNull()]
    host.insertSublayer(black, at: 0)
    backing = black
  }

  private func updateBacking() {
    guard let backing = backing, let host = view?.layer, backing.frame != host.bounds else { return }
    backing.frame = host.bounds
  }

  /// The window's screen, its scale and the screens themselves, followed:
  /// moving to another screen, a screen's scale or arrangement changing.
  private func observeScreen() {
    let center = NotificationCenter.default
    let names: [Notification.Name] = [
      NSWindow.didChangeBackingPropertiesNotification,
      NSWindow.didChangeScreenNotification,
      NSWindow.didResizeNotification,
      NSWindow.didChangeOcclusionStateNotification,
      NSApplication.didChangeScreenParametersNotification,
    ]
    for name in names {
      observers.append(
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
          guard let self = self else { return }
          // Window notifications for other windows (desktop_multi_window) are not ours.
          if let window = note.object as? NSWindow, window !== self.view?.window { return }
          self.screenChanged(note.name)
        })
    }
  }

  /// The layer's scale back in step with the window, and the picture placed
  /// again where Dart last put it (the bounds behind its transform changed).
  private func screenChanged(_ name: Notification.Name) {
    if name == NSWindow.didChangeOcclusionStateNotification {
      // On screen again (or for the first time): heard there too.
      if view?.window?.occlusionState.contains(.visible) ?? false { showAgain("window visible") }
      return
    }
    withoutAnimation { updateBacking() }
    // Another screen, or this one changed (an external display's HDR
    // switched in System Settings): Dart's HDR model hears it, layer or not.
    if name == NSWindow.didChangeScreenNotification || name == NSApplication.didChangeScreenParametersNotification {
      tellScreen()
    }
    guard let layer = layer else { return }
    let scale = windowScale
    let now = view?.window?.screen
    let moved = now !== screen
    screen = now
    if scale != layer.contentsScale {
      withoutAnimation { resize(layer, scale: scale) }
    }
    if let placed = placed, !hiddenByDart {
      layout(placed.rect, buffer: .zero, ratio: placed.ratio)
    }
    if Self.probe, moved || name == NSWindow.didChangeBackingPropertiesNotification {
      NSLog(
        "VideoLayerHost: screen %@ scale=%.1f maxEDR=%.3f potential=%.3f, layer contentsScale=%.1f bounds=%@ drawable=%.0fx%.0f",
        now?.localizedName ?? "nil", scale,
        now?.maximumExtendedDynamicRangeColorComponentValue ?? 0,
        now?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 0,
        layer.contentsScale, NSStringFromRect(layer.bounds),
        layer.drawableSize.width, layer.drawableSize.height)
    }
  }

  private func withoutAnimation(_ change: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    change()
    CATransaction.commit()
  }

  /// For tests: the layer's EDR state and the screen's headroom,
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
