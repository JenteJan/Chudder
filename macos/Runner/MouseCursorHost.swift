import Cocoa
import FlutterMacOS

/// Flutter's mouse cursors on macOS, with what the engine leaves out.
///
/// The engine's cursor plugin knows no diagonal resize cursor: a corner's
/// `resizeUpLeftDownRight` and friends fell back to the arrow, so the floating
/// player's corners looked like nothing could be grabbed there. Its edges
/// are the divider cursors, not the frame's.
///
/// So once Dart is running it asks for this host to answer Flutter's cursor
/// channel (`install`; the engine registers its own handler only when it
/// starts, after the window is made). The answer is the engine's own cursor
/// for every kind it knows - asked from its plugin, so the mapping stays the
/// engine's - and the system's frame-resize cursors (macOS 15 and later) for
/// the resize kinds, as the window's own edges and corners show them. The
/// engine is told of every cursor, as its plugin tells it, so it restores the
/// right one when the pointer comes back over the view.
final class MouseCursorHost: NSObject {
  private let channel: FlutterMethodChannel
  private var systemChannel: FlutterMethodChannel?
  private weak var engine: FlutterEngine?

  private static var key = 0

  /// A host for [controller]'s engine, kept as long as the controller is.
  static func attach(to controller: FlutterViewController) {
    let host = MouseCursorHost(controller: controller)
    objc_setAssociatedObject(controller, &key, host, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
  }

  private init(controller: FlutterViewController) {
    channel = FlutterMethodChannel(
      name: "uk.jentejan.chudder/mouse_cursor",
      binaryMessenger: controller.engine.binaryMessenger)
    engine = controller.engine
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self, call.method == "install" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(self.install())
    }
  }

  private func install() -> Bool {
    guard systemChannel == nil else { return true }
    // Both are the engine's own, not its public API: should a later engine
    // lose either, its handler stays, diagonals and all, rather than every
    // cursor turning into the arrow.
    guard let engine = engine, engine.responds(to: Self.record),
      let plugin = Self.enginePlugin, plugin.responds(to: Self.fromKind)
    else { return false }
    let system = FlutterMethodChannel(
      name: "flutter/mousecursor",
      binaryMessenger: engine.binaryMessenger,
      codec: FlutterStandardMethodCodec.sharedInstance())
    system.setMethodCallHandler { [weak self] call, result in
      guard call.method == "activateSystemCursor",
        let kind = (call.arguments as? [String: Any])?["kind"] as? String
      else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.activate(kind)
      result(nil)
    }
    systemChannel = system
    return true
  }

  private func activate(_ kind: String) {
    let cursor = Self.cursor(for: kind)
    // The engine's own record, which it sets again when the pointer comes
    // back over the view (FlutterView cursorUpdate:).
    engine?.perform(Self.record, with: cursor)
    cursor.set()
  }

  private static let record = NSSelectorFromString("didUpdateMouseCursor:")
  private static let fromKind = NSSelectorFromString("cursorFromKind:")
  private static var enginePlugin: AnyObject? { NSClassFromString("FlutterMouseCursorPlugin") }

  private static var cache: [String: NSCursor] = [:]

  static func cursor(for kind: String) -> NSCursor {
    if let cached = cache[kind] { return cached }
    let made = extraCursor(for: kind) ?? engineCursor(for: kind) ?? NSCursor.arrow
    cache[kind] = made
    return made
  }

  /// The engine's cursor for [kind], from its own plugin: the arrow for a
  /// kind it does not know.
  private static func engineCursor(for kind: String) -> NSCursor? {
    guard let plugin = enginePlugin, plugin.responds(to: fromKind) else { return nil }
    return plugin.perform(fromKind, with: kind)?.takeUnretainedValue() as? NSCursor
  }

  /// Where on a frame each resize kind grabs, and before macOS 15 AppKit's
  /// own window-corner cursor for a diagonal (nil: the engine's cursor).
  private static let frameKinds: [String: (position: String, legacy: String?)] = [
    "resizeLeftRight": ("left", nil), "resizeLeft": ("left", nil), "resizeRight": ("right", nil),
    "resizeUpDown": ("top", nil), "resizeUp": ("top", nil), "resizeDown": ("bottom", nil),
    "resizeUpLeftDownRight": ("topLeft", "_windowResizeNorthWestSouthEastCursor"),
    "resizeUpLeft": ("topLeft", "_windowResizeNorthWestSouthEastCursor"),
    "resizeDownRight": ("bottomRight", "_windowResizeNorthWestSouthEastCursor"),
    "resizeUpRightDownLeft": ("topRight", "_windowResizeNorthEastSouthWestCursor"),
    "resizeUpRight": ("topRight", "_windowResizeNorthEastSouthWestCursor"),
    "resizeDownLeft": ("bottomLeft", "_windowResizeNorthEastSouthWestCursor"),
  ]

  private static let twoWay: Set = ["resizeLeftRight", "resizeUpDown", "resizeUpLeftDownRight", "resizeUpRightDownLeft"]

  /// The system's frame-resize cursors for Flutter's resize kinds, as the
  /// window's own edges and corners show them. The engine has the diagonals
  /// as the arrow, and the edges as the divider cursors (resizeColumn and
  /// resizeRow, which stay the engine's).
  private static func extraCursor(for kind: String) -> NSCursor? {
    guard let frame = frameKinds[kind] else { return nil }
    if #available(macOS 15.0, *) {
      let positions: [String: NSCursor.FrameResizePosition] = [
        "left": .left, "right": .right, "top": .top, "bottom": .bottom,
        "topLeft": .topLeft, "topRight": .topRight, "bottomLeft": .bottomLeft, "bottomRight": .bottomRight,
      ]
      guard let position = positions[frame.position] else { return nil }
      // A one-way kind is an edge at its limit: it can only grow.
      return NSCursor.frameResize(position: position, directions: twoWay.contains(kind) ? .all : .outward)
    }
    guard let legacyName = frame.legacy else { return nil }
    let legacy = NSSelectorFromString(legacyName)
    guard NSCursor.responds(to: legacy) else { return nil }
    return NSCursor.perform(legacy)?.takeUnretainedValue() as? NSCursor
  }
}
