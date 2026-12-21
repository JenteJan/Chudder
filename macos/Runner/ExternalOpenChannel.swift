import AppKit
import FlutterMacOS
import UniformTypeIdentifiers

/// "uk.jentejan.chudder/external_open": video files opened with Chudder from
/// the Finder (Open With, a double-click where Chudder is the default, a drop
/// on the Dock icon, `open -a`), and Chudder as the default for them.
///
/// The system hands files over in `application(_:open:)`, at launch before
/// Dart runs as well; they wait here until Dart says it listens. Under the
/// sandbox a file handed over this way may be read in this launch; Dart
/// keeps a security-scoped bookmark of it (DirectoryBookmark) so it opens in
/// later ones too.
///
/// Methods (Dart to host):
///   ready               -> [String] the files handed over before; "open" after
///   defaultPlayerStatus -> {isDefault: Bool}
///   makeDefault         -> Bool: Chudder made the app for the video types
/// Host to Dart:
///   open([String])      paths of files handed over.
final class ExternalOpenChannel {
    static let shared = ExternalOpenChannel()

    /// The video types the Local files library lists (local_media_scanner.dart);
    /// each is the type the system gives files with that extension.
    private static let videoExtensions = [
        "mkv", "mp4", "m4v", "avi", "mov", "wmv", "webm", "ts", "m2ts", "mts",
        "mpg", "mpeg", "flv", "ogv", "3gp", "divx",
    ]

    private var channel: FlutterMethodChannel?
    private var ready = false
    private var pending = [String]()

    func attach(messenger: FlutterBinaryMessenger) {
        let channel = FlutterMethodChannel(name: "uk.jentejan.chudder/external_open", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self else { return }
            switch call.method {
            case "ready":
                self.ready = true
                result(self.pending)
                self.pending.removeAll()
            case "defaultPlayerStatus":
                result(["isDefault": Self.isDefault()])
            case "makeDefault":
                Self.makeDefault { ok in result(ok) }
            default:
                result(FlutterMethodNotImplemented)
            }
        }
        self.channel = channel
    }

    /// Files the system handed over: to Dart now if it listens, else later.
    func receive(_ urls: [URL]) {
        let paths = urls.filter(\.isFileURL).map(\.path)
        if paths.isEmpty { return }
        if ready, let channel {
            channel.invokeMethod("open", arguments: paths)
        } else {
            pending.append(contentsOf: paths)
        }
    }

    private static var videoTypes: [UTType] {
        var seen = Set<String>()
        // Video types only: "ts" or "mts" can also name TypeScript, which an
        // editor may declare.
        return videoExtensions.compactMap { UTType(filenameExtension: $0, conformingTo: .audiovisualContent) }.filter {
            !$0.isDynamic && $0.conforms(to: .audiovisualContent) && seen.insert($0.identifier).inserted
        }
    }

    private static func isDefault() -> Bool {
        guard #available(macOS 12.0, *) else { return false }
        let own = Bundle.main.bundleURL.standardizedFileURL
        let types = videoTypes
        return !types.isEmpty && types.allSatisfy {
            NSWorkspace.shared.urlForApplication(toOpen: $0)?.standardizedFileURL == own
        }
    }

    /// Makes this app the one for every video type, as Get Info's Change All
    /// does. True when every type took it.
    private static func makeDefault(_ done: @escaping (Bool) -> Void) {
        guard #available(macOS 12.0, *) else {
            done(false)
            return
        }
        let types = videoTypes
        if types.isEmpty {
            done(false)
            return
        }
        let group = DispatchGroup()
        var failures = [String]()
        let lock = NSLock()
        for type in types {
            group.enter()
            NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type) { error in
                if let error {
                    lock.lock()
                    failures.append("\(type.identifier): \(error.localizedDescription)")
                    lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            if !failures.isEmpty {
                NSLog("Chudder default player: %@", failures.joined(separator: "; "))
            }
            done(failures.isEmpty)
        }
    }
}
