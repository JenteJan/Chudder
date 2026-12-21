import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
    var appMenuApi: ApplicationMenu?
    var airPlayController: AirPlayController?

    override func applicationDidFinishLaunching(_ notification: Notification) {
        let controller = mainFlutterWindow?.contentViewController as! FlutterViewController

        DirectoryBookmarkSetup.setUp(
            binaryMessenger: controller.engine.binaryMessenger,
            api: DirectoryBookmarkImplementation()
        )

        self.appMenuApi = ApplicationMenu(binaryMessenger: controller.engine.binaryMessenger)

        // Video files opened with Chudder: those of this launch wait for Dart.
        ExternalOpenChannel.shared.attach(messenger: controller.engine.binaryMessenger)

        // System AirPlay picker (AppKit) — mirrors iOS: Flutter shows a single
        // AirPlay row and calls `present` to open the system device sheet.
        self.airPlayController = AirPlayController(
            messenger: controller.engine.binaryMessenger,
            hostView: controller.view
        )

        super.applicationDidFinishLaunching(notification)
    }
    
    /// Files opened with Chudder from the Finder or `open`, at launch too.
    /// Any other address goes on to the plugins, as it did.
    override func application(_ application: NSApplication, open urls: [URL]) {
        ExternalOpenChannel.shared.receive(urls.filter(\.isFileURL))
        let others = urls.filter { !$0.isFileURL }
        if !others.isEmpty {
            super.application(application, open: others)
        }
    }

    override func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let dockMenu = NSMenu(title: "App Menu")

        let newWindowItem = NSMenuItem(
            title: "New Window",
            action: #selector(handleNewWindowAction(_:)),
            keyEquivalent: "n"
        )
        dockMenu.addItem(newWindowItem)

        let newInstanceItem = NSMenuItem(
            title: "New Instance",
            action: #selector(handleNewInstanceAction(_:)),
            keyEquivalent: "n"
        )
        dockMenu.addItem(newInstanceItem)
        
        return dockMenu
    }
    
    // 4. Implement the action function
    @objc func handleNewWindowAction(_ sender: NSMenuItem) {
        self.appMenuApi?.openNewWindow(completion: {_ in print("New window opened")})
    }

    @objc func handleNewInstanceAction(_ sender: NSMenuItem) {
        self.appMenuApi?.newInstance(completion: {_ in print("New instance opened")})
    }
    
    override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }
    
    override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        return true
    }
}
