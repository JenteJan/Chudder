import AVKit
import Network

#if os(iOS)
  import Flutter
  import UIKit
  typealias AirPlayHostView = UIView
#else
  import Cocoa
  import FlutterMacOS
  typealias AirPlayHostView = NSView
#endif

/// The `AVPlayer` of an AirPlay session, and the system picker that sends it to
/// a television. One file for iOS and macOS, so that what plays on the one
/// plays on the other; only the picker, and how a chosen television shows,
/// differ.
///
/// - macOS has no app-wide audio session: a picker only moves the picture of
///   the player it is bound to (`AVRoutePickerView.player`). Unbound it moves
///   the sound of the Mac and nothing else.
/// - On iOS the picker moves the audio session of the whole app, and the
///   player follows it.
///
/// The Dart half is `NativeAirPlayOutput`; what to do with a chosen or lost
/// television is decided there.
final class AirPlayController: NSObject, AVRoutePickerViewDelegate {
  private let channel: FlutterMethodChannel
  /// One for each session: given another player, a picker goes on choosing for
  /// the first, and the television never reaches the new one.
  private var routePicker: AVRoutePickerView?
  private weak var hostView: AirPlayHostView?

  private var player: AVPlayer?
  private var playerObservers: [NSKeyValueObservation] = []
  private var itemObservers: [NSKeyValueObservation] = []
  private var timeObserver: Any?
  private var endObservers: [NSObjectProtocol] = []
  /// What a television said of a film it gave up on. The item itself stays as
  /// it was then, ready to play.
  private var failure: String?
  private var speed: Float = 1
  private var completed = false
  /// Counts the loads: what an older one was waiting for no longer matters.
  private var loads = 0
  /// Where to start once the item can be played; nil when it is there.
  private var pendingStart: CMTime?

  #if os(iOS)
    private var routeObserver: NSObjectProtocol?
    /// The AirPlay device the sound went to when the session began, if any.
    private var firstRoute: String?
    /// The player has said that a television has the picture. From then on it
    /// is taken at its word, also when it says that it is gone.
    private var playerTells = false
    /// Another AirPlay device was chosen, and the player says nothing.
    private var routeTells = false
    private var played = false
    /// Not shown. Without a layer iOS may take a film for sound alone.
    private var layer: AVPlayerLayer?
    /// How long the player gets to say itself that a television has it.
    private static let routeGrace = 3.0
  #endif

  init(messenger: FlutterBinaryMessenger, hostView: AirPlayHostView? = nil) {
    channel = FlutterMethodChannel(name: "uk.jentejan.chudder/airplay", binaryMessenger: messenger)
    self.hostView = hostView
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result)
    }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let arguments = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "load":
      guard let text = arguments["url"] as? String, let url = URL(string: text) else {
        result(FlutterError(code: "url", message: "Not an address to play", details: nil))
        return
      }
      load(
        url, startMs: arguments["position"] as? Int ?? 0,
        subtitle: arguments["subtitle"] as? Int
      ) { result($0) }
    case "receivers":
      receivers(seconds: 1) { result($0) }
    case "present":
      result(present())
    case "play":
      #if os(iOS)
        played = true
        // A phone call takes the session away, and does not give it back.
        openAudio()
      #endif
      player?.rate = speed
      result(nil)
    case "pause":
      player?.pause()
      result(nil)
    case "seek":
      seek(toMs: arguments["position"] as? Int ?? 0)
      result(nil)
    case "volume":
      player?.volume = Float(arguments["volume"] as? Double ?? 1)
      result(nil)
    case "speed":
      speed = Float(arguments["speed"] as? Double ?? 1)
      if let player = player, player.timeControlStatus != .paused { player.rate = speed }
      result(nil)
    case "stop":
      release()
      result(true)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// Plays [url] in the session's player, which stays the same one from item to
  /// item: the television is chosen for the player, not for what it plays.
  ///
  /// [subtitle] counts from 0 in the playlist's; without it none is shown.
  /// Left to itself the player goes by the languages of the Mac, and so does
  /// what it calls the default.
  ///
  /// [done] once the player has it: until then it still speaks of the last.
  /// It is told how many subtitles the playlist has.
  private func load(_ url: URL, startMs: Int, subtitle: Int?, _ done: @escaping (Int) -> Void) {
    #if os(iOS)
      openAudio()
    #endif
    let player = self.player ?? makePlayer()
    dropItem()
    completed = false
    failure = nil
    pendingStart = startMs > 0 ? CMTime(value: CMTimeValue(startMs), timescale: 1000) : nil
    player.pause()
    let item = AVPlayerItem(url: url)
    itemObservers = [
      item.observe(\.status) { [weak self] item, _ in
        DispatchQueue.main.async { self?.statusChanged(item) }
      }
    ]
    let center = NotificationCenter.default
    endObservers = [
      center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) {
        [weak self] _ in
        self?.completed = true
        self?.report()
      },
      center.addObserver(
        forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main
      ) { [weak self] note in
        let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
        self?.failure = error?.localizedDescription ?? "unknown"
        self?.report()
      },
    ]
    loads += 1
    let load = loads
    let asset = item.asset
    // Chosen before the television gets the film, or it starts without.
    asset.loadValuesAsynchronously(forKeys: ["availableMediaCharacteristicsWithMediaSelectionOptions"]) {
      [weak self] in
      DispatchQueue.main.async {
        var subtitles = 0
        defer { done(subtitles) }
        guard let self = self, self.loads == load, self.player === player else { return }
        if let group = asset.mediaSelectionGroup(forMediaCharacteristic: .legible) {
          // As the playlist has them: closed captions inside the picture are
          // offered beside them.
          let options = group.options.filter { $0.mediaType == .subtitle }
          subtitles = options.count
          item.select(
            subtitle.flatMap { options.indices.contains($0) ? options[$0] : nil }, in: group)
        }
        player.replaceCurrentItem(with: item)
      }
    }
  }

  private func makePlayer() -> AVPlayer {
    let player = AVPlayer()
    player.allowsExternalPlayback = true
    player.appliesMediaSelectionCriteriaAutomatically = false
    let changed: () -> Void = { [weak self] in
      DispatchQueue.main.async { self?.report() }
    }
    playerObservers = [
      player.observe(\.timeControlStatus) { _, _ in changed() },
      player.observe(\.isExternalPlaybackActive) { _, _ in changed() },
    ]
    timeObserver = player.addPeriodicTimeObserver(
      forInterval: CMTime(value: 1, timescale: 2), queue: .main
    ) { [weak self] _ in self?.report() }
    let picker = AVRoutePickerView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
    #if os(iOS)
      // A phone whose screen is mirrored already: the film itself goes there,
      // not the page of this app that stands in for it.
      player.usesExternalPlaybackWhileExternalScreenIsActive = true
      player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
      picker.prioritizesVideoDevices = true
      picker.alpha = 0.02
      let layer = AVPlayerLayer(player: player)
      layer.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
      layer.opacity = 0.02
      host()?.layer.addSublayer(layer)
      self.layer = layer
      watchRoute()
    #else
      picker.isRoutePickerButtonBordered = false
      picker.alphaValue = 0.0
      picker.player = player
    #endif
    picker.delegate = self
    routePicker = picker
    self.player = player
    return player
  }

  private func statusChanged(_ item: AVPlayerItem) {
    guard item === player?.currentItem else { return }
    if item.status == .readyToPlay, let start = pendingStart {
      player?.seek(to: start, toleranceBefore: .zero, toleranceAfter: .positiveInfinity) {
        [weak self] _ in
        DispatchQueue.main.async {
          self?.pendingStart = nil
          self?.report()
        }
      }
    }
    report()
  }

  private func seek(toMs: Int) {
    completed = false
    let time = CMTime(value: CMTimeValue(toMs), timescale: 1000)
    if pendingStart != nil, player?.currentItem?.status != .readyToPlay {
      pendingStart = time
      return
    }
    player?.seek(to: time) { [weak self] _ in
      DispatchQueue.main.async { self?.report() }
    }
  }

  private func report() {
    guard let player = player, let item = player.currentItem else { return }
    var state: [String: Any] = [
      "ready": item.status == .readyToPlay && pendingStart == nil,
      "playing": player.timeControlStatus != .paused,
      "waiting": player.timeControlStatus == .waitingToPlayAtSpecifiedRate,
      "external": onTelevision(player),
      "completed": completed,
    ]
    let position = pendingStart ?? player.currentTime()
    if position.isNumeric { state["position"] = Int(position.seconds * 1000) }
    if item.duration.isNumeric { state["duration"] = Int(item.duration.seconds * 1000) }
    if item.status == .failed {
      state["error"] = item.error?.localizedDescription ?? "unknown"
    } else if let failure = failure {
      state["error"] = failure
    }
    channel.invokeMethod("state", arguments: state)
  }

  private func dropItem() {
    itemObservers.forEach { $0.invalidate() }
    itemObservers = []
    endObservers.forEach { NotificationCenter.default.removeObserver($0) }
    endObservers = []
  }

  #if os(iOS)
    private func onTelevision(_ player: AVPlayer) -> Bool {
      if player.isExternalPlaybackActive { playerTells = true }
      return playerTells ? player.isExternalPlaybackActive : routeTells
    }

    /// The film can only follow the route of a session that is active and there
    /// to play. Asked again for every film: the player of this app for films on
    /// the phone has its own wishes.
    private func openAudio() {
      let session = AVAudioSession.sharedInstance()
      do {
        try session.setCategory(.playback, mode: .moviePlayback, options: [])
        try session.setActive(true)
      } catch {
        NSLog("AirPlay: no audio session: \(error.localizedDescription)")
      }
    }

    private func airPlayRoute() -> String? {
      AVAudioSession.sharedInstance().currentRoute.outputs.first { $0.portType == .airPlay }?.uid
    }

    /// Follows what is chosen in the picker, or in Control Center. The player
    /// says itself when a television has the picture; where it does not, while
    /// paused or for a speaker, another AirPlay device than at first will do.
    private func watchRoute() {
      firstRoute = airPlayRoute()
      playerTells = false
      routeTells = false
      played = false
      routeObserver = NotificationCenter.default.addObserver(
        forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
      ) { [weak self] _ in self?.routeChanged() }
    }

    private func routeChanged() {
      let route = airPlayRoute()
      if route == nil {
        firstRoute = nil
        routeTells = false
      } else if route != firstRoute, !playerTells {
        let player = self.player
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.routeGrace) { [weak self] in
          guard let self = self, self.player === player, self.airPlayRoute() == route else { return }
          self.routeTells = true
          self.report()
        }
      }
      report()
    }

    /// Lets the television go: without this the sound of what plays next on
    /// the phone would still come from it.
    private func leaveRoute() {
      if let routeObserver = routeObserver { NotificationCenter.default.removeObserver(routeObserver) }
      routeObserver = nil
      layer?.removeFromSuperlayer()
      layer = nil
      guard playerTells || routeTells else { return }
      let session = AVAudioSession.sharedInstance()
      do {
        try session.setActive(false, options: .notifyOthersOnDeactivation)
        // Called off before it began: the film waits on the phone, with the
        // sound it had opened before.
        if !played { try session.setActive(true) }
      } catch {
        NSLog("AirPlay: the audio session stays: \(error.localizedDescription)")
      }
    }

    private func host() -> UIView? {
      if let hostView = hostView, hostView.window != nil { return hostView }
      return UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .flatMap { $0.windows }
        .first { $0.isKeyWindow }
    }
  #else
    private func onTelevision(_ player: AVPlayer) -> Bool { player.isExternalPlaybackActive }
  #endif

  /// Ends the session, and lets the television go. On macOS the route belongs
  /// to the player, and the sound of the Mac stays where it was.
  private func release() {
    loads += 1
    dropItem()
    playerObservers.forEach { $0.invalidate() }
    playerObservers = []
    if let timeObserver = timeObserver { player?.removeTimeObserver(timeObserver) }
    timeObserver = nil
    player?.pause()
    player?.replaceCurrentItem(with: nil)
    routePicker?.delegate = nil
    #if os(iOS)
      if player != nil { leaveRoute() }
    #else
      routePicker?.player = nil
    #endif
    routePicker?.removeFromSuperview()
    routePicker = nil
    player = nil
    speed = 1
  }

  /// What announces itself for AirPlay within [seconds], as the fields of its
  /// Bonjour record, or why nothing could be asked.
  private func receivers(seconds: Double, _ done: @escaping (Any) -> Void) {
    let browser = NWBrowser(
      for: .bonjourWithTXTRecord(type: "_airplay._tcp", domain: nil), using: NWParameters())
    var refusal: NWError?
    browser.stateUpdateHandler = { state in
      switch state {
      case .waiting(let error), .failed(let error): refusal = error
      default: break
      }
    }
    browser.start(queue: .main)
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
      let found = browser.browseResults.compactMap { result -> [String: String]? in
        guard case .bonjour(let record) = result.metadata else { return nil }
        return record.dictionary
      }
      browser.cancel()
      if found.isEmpty, let refusal = refusal {
        done(FlutterError(code: "browse", message: "\(refusal)", details: nil))
      } else {
        done(found)
      }
    }
  }

  /// Opens the system AirPlay picker. `AVRoutePickerView` has no public call for
  /// it, so its button is pressed for the user. On a Mac at the pointer: that
  /// is where the AirPlay row was just clicked, and where the list then opens.
  private func present() -> Bool {
    if player == nil { _ = makePlayer() }
    guard let routePicker = routePicker else { return false }
    #if os(iOS)
      guard let host = host() else { return false }
      if routePicker.superview !== host { host.addSubview(routePicker) }
      // The list of an iPad points at the button.
      routePicker.center = CGPoint(x: host.bounds.midX, y: host.bounds.midY)
      guard let button = Self.button(in: routePicker) else { return false }
      button.sendActions(for: .touchUpInside)
      return true
    #else
      guard let host = hostView ?? NSApp.keyWindow?.contentView, let window = host.window else {
        return false
      }
      if routePicker.superview == nil { host.addSubview(routePicker) }
      let pointer = host.convert(window.mouseLocationOutsideOfEventStream, from: nil)
      let room = host.bounds.insetBy(dx: 160, dy: 120)
      routePicker.setFrameOrigin(
        room.contains(pointer) ? pointer : NSPoint(x: host.bounds.midX, y: host.bounds.midY))
      for subview in routePicker.subviews {
        if let button = subview as? NSButton {
          button.performClick(nil)
          return true
        }
      }
      return false
    #endif
  }

  #if os(iOS)
    private static func button(in view: UIView) -> UIButton? {
      if let button = view as? UIButton { return button }
      for subview in view.subviews {
        if let button = button(in: subview) { return button }
      }
      return nil
    }
  #endif

  func routePickerViewDidEndPresentingRoutes(_ routePickerView: AVRoutePickerView) {
    channel.invokeMethod("pickerClosed", arguments: nil)
  }
}
