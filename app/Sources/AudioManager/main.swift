import AppKit
import UniformTypeIdentifiers
import WebKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, WKUIDelegate {
    var window: NSWindow?
    var webView: WKWebView?
    var api: API!
    var server: Server!
    var activity: NSObjectProtocol?
    let headless = CommandLine.arguments.contains("--headless")

    func applicationDidFinishLaunching(_ note: Notification) {
        buildMenu()
        let library = Library()
        api = API(library: library, player: Player(library: library), webDir: webDir)
        api.chooseFolder = {
            let p = NSOpenPanel()
            p.canChooseDirectories = true; p.canChooseFiles = false
            p.message = "Choose a folder with audio files"; p.prompt = "Add"
            return p.runModal() == .OK ? p.url?.path : nil
        }
        api.chooseRecordings = {
            let p = NSOpenPanel()
            p.canChooseDirectories = true; p.allowsMultipleSelection = true
            p.allowedContentTypes = Library.extensions.compactMap { UTType(filenameExtension: $0) }
            p.message = "Choose recordings to split, or a folder with them"; p.prompt = "Add"
            return p.runModal() == .OK ? p.urls.map(\.path) : []
        }
        api.choosePicture = {
            let p = NSOpenPanel()
            p.allowedContentTypes = [.jpeg, .png]; p.message = "Choose a cover (JPEG or PNG)"; p.prompt = "Choose"
            return p.runModal() == .OK ? p.url?.path : nil
        }
        api.setUpData = { [weak self] in self?.chooseDataFolder() }
        api.installUpdate = { [weak self] in self?.install($0) }
        if !Settings.shared.testing {
            if AutoSync.mode == .off, !AutoSync.trial { DispatchQueue.global(qos: .utility).async { [api] in _ = api!.splitter.store.status(fetch: true) } }
            DispatchQueue.global(qos: .utility).async { [api] in
                let u = Update.check()
                NSLog("Update check: %@", u.error ?? "latest \(u.latest ?? "?"), this is \(u.current)")
                DispatchQueue.main.async { api!.update = u }
            }
        }
        // With the window closed the app still has to answer the phone promptly (no App Nap).
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Phone remote")
        if let f = Settings.shared.arg("--folder") { library.add(f) } else { library.rescan() }
        // A drive with songs that comes or goes changes the library.
        for n in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: n, object: nil, queue: .main) { note in
                guard let at = (note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL)?.path else { return }
                if library.folders.contains(where: { $0 == at || $0.hasPrefix(at + "/") }) { library.rescan() }
            }
        }
        server = Server { [api] in api!.handle($0) }
        // A fixed port keeps the phone's saved page working; any free one if it is taken.
        let wanted = Settings.shared.arg("--port").flatMap(UInt16.init) ?? 8737
        server.start(port: wanted) { port in
            if let port { DispatchQueue.main.async { self.ready(port) } }
            else { self.server.start(port: 0) { p in DispatchQueue.main.async { self.ready(p) } } }
        }
    }

    func ready(_ port: UInt16?) {
        guard let port else {
            let a = NSAlert(); a.messageText = "AudioManager could not start"
            a.informativeText = "Its local web server could not open a network port."
            a.runModal(); return NSApp.terminate(nil)
        }
        api.port = port
        print("ready \(port)"); fflush(stdout)
        api.autoSync.opened()
        if !headless { showWindow() }
    }

    func showWindow() {
        if window == nil {
            let web = WKWebView(frame: .zero)
            web.uiDelegate = self
            web.setValue(false, forKey: "drawsBackground")
            if #available(macOS 13.3, *) { web.isInspectable = true }
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 740),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "AudioManager"; w.contentView = web; w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 720, height: 460)
            w.setFrameAutosaveName("Main")
            if !w.setFrameUsingName("Main") { w.center() }
            window = w; webView = web
            // AM_SNAPSHOT=<file.png>: save a picture of the page after 3 seconds and quit, for checking layouts.
            if let shot = ProcessInfo.processInfo.environment["AM_SNAPSHOT"] {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    web.takeSnapshot(with: nil) { img, _ in
                        if let t = img?.tiffRepresentation, let png = NSBitmapImageRep(data: t)?.representation(using: .png, properties: [:]) {
                            try? png.write(to: URL(fileURLWithPath: shot))
                        }
                        NSApp.terminate(nil)
                    }
                }
            }
            web.load(URLRequest(url: URL(string: "http://127.0.0.1:\(api.port)/#\(api.windowKey)")!))
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationDidBecomeActive(_ note: Notification) { if api != nil, api.port != 0 { api.autoSync.cameBack() } }
    func applicationDidResignActive(_ note: Notification) { if api != nil, api.port != 0 { api.autoSync.left() } }

    /// Sends what is left to send, for 5 seconds at most.
    private var synced = false
    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        guard let api, api.splitter.store.attached else { return .terminateNow }
        api.player.pause(); window?.orderOut(nil)
        api.autoSync.quit { self.synced = true; app.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    // The speech engine aborts if the process winds down normally while it is listening.
    func applicationWillTerminate(_ note: Notification) {
        if !synced { api?.splitter.store.commit("Update AudioManager data") }
        if api?.splitter.listening == true { UserDefaults.standard.synchronize(); _exit(0) }
    }

    // Music and the phone remote go on with the window closed; Quit ends them.
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows, api.port != 0 { showWindow() }
        return true
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = NSAlert(); a.messageText = message
        a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        completionHandler(a.runModal() == .alertFirstButtonReturn)
    }

    var webDir: URL {
        if let r = Bundle.main.resourceURL?.appendingPathComponent("web"),
           FileManager.default.fileExists(atPath: r.appendingPathComponent("index.html").path) { return r }
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../web").standardizedFileURL
    }

    /// Downloads the release, replaces the app in /Applications and restarts it.
    func install(_ u: UpdateInfo) {
        DispatchQueue.global(qos: .userInitiated).async {
            do { Update.relaunch(try Update.install(u)) }
            catch {
                DispatchQueue.main.async {
                    let a = NSAlert(); a.messageText = "Could not install AudioManager \(u.latest ?? "")"
                    a.informativeText = error.localizedDescription; a.runModal()
                }
            }
        }
    }

    @objc func checkForUpdates(_ sender: Any?) {
        DispatchQueue.global(qos: .userInitiated).async {
            let u = Update.check()
            DispatchQueue.main.async {
                self.api.update = u
                let a = NSAlert()
                if u.newer, let latest = u.latest {
                    a.messageText = "AudioManager \(latest) is available"
                    a.informativeText = "You have \(u.current).\n\n\(u.notes ?? "")"
                    a.addButton(withTitle: "Download & Install"); a.addButton(withTitle: "Later")
                    if a.runModal() == .alertFirstButtonReturn { self.install(u) }
                } else {
                    a.messageText = u.error != nil ? "Could not check for updates" : "AudioManager is up to date"
                    a.informativeText = u.error ?? "Version \(u.current)."
                    a.runModal()
                }
            }
        }
    }

    func chooseDataFolder() {
        let a = NSAlert()
        a.messageText = "Where is your AudioManager data?"
        a.informativeText = "Your cuts and song titles can be kept in a branch of your own private repository on GitHub. "
            + "Recordings are never copied there. Clone it from GitHub, or choose a folder where it is already checked out."
        a.addButton(withTitle: "Clone from GitHub…")
        a.addButton(withTitle: "Choose Folder…")
        a.addButton(withTitle: "Cancel")
        switch a.runModal() {
        case .alertFirstButtonReturn: cloneDataRepo()
        case .alertSecondButtonReturn:
            let p = NSOpenPanel()
            p.canChooseDirectories = true; p.canChooseFiles = false
            p.message = "Choose your AudioManagerData folder"
            if p.runModal() == .OK, let url = p.url {
                open(dataRoot: url)
            }
        default: break
        }
    }

    func cloneDataRepo() {
        let a = NSAlert()
        a.messageText = "Clone AudioManager data"
        a.informativeText = "Your private data repository and the branch for AudioManager."
        let (box, field, branchField) = repoFields(url: DataRepo.url, branch: DataRepo.branch)
        a.accessoryView = box
        a.addButton(withTitle: "Next…")
        a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.message = "Choose where to put the AudioManagerData folder (not Desktop or Documents if they are in iCloud)"
        p.prompt = "Clone Here"
        p.directoryURL = FileManager.default.homeDirectoryForCurrentUser
        guard p.runModal() == .OK, let parent = p.url else { return }
        let dest = parent.appendingPathComponent("AudioManagerData")
        DataRepo.url = field.stringValue.trimmingCharacters(in: .whitespaces)
        DataRepo.branch = branchField.stringValue.trimmingCharacters(in: .whitespaces)
        do {
            try Git.clone(DataRepo.url, into: dest)
            open(dataRoot: dest)
        } catch {
            alert("Clone failed", error.localizedDescription
                  + "\n\nFor a private repository, sign in to GitHub first (for example with `gh auth login` in Terminal).")
        }
    }

    /// URL and branch fields for the data repository.
    func repoFields(url: String, branch: String) -> (NSView, NSTextField, NSTextField) {
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 56))
        let field = NSTextField(frame: NSRect(x: 0, y: 30, width: 420, height: 24))
        field.placeholderString = "https://github.com/you/your-data-repo.git"
        field.stringValue = url
        let branchField = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        branchField.placeholderString = "branch"
        branchField.stringValue = branch
        box.addSubview(field); box.addSubview(branchField)
        return (box, field, branchField)
    }

    /// Shows the data folder's repository and branch; changes the repository URL (e.g. after renaming it).
    @objc func editDataRepo(_ sender: Any?) {
        guard let store = api?.splitter.store, store.attached else { return chooseDataFolder() }
        let root = store.root
        let git = Git(root: root)
        let current = (try? git.run("remote", "get-url", "origin"))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? DataRepo.url
        let branch = (try? git.run("rev-parse", "--abbrev-ref", "HEAD"))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? DataRepo.branch
        let a = NSAlert()
        a.messageText = "Data repository"
        a.informativeText = "Where Sync pushes and pulls this data folder (\(root.path)). The branch is fixed for an existing folder."
        let (box, field, branchField) = repoFields(url: current, branch: branch)
        branchField.isEditable = false
        a.accessoryView = box
        a.addButton(withTitle: "Save"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let url = field.stringValue.trimmingCharacters(in: .whitespaces)
        guard !url.isEmpty else { return }
        do {
            if url != current { _ = try git.run("remote", "set-url", "origin", url) }
            DataRepo.url = url; DataRepo.branch = branch
        } catch { alert("Could not change the repository", error.localizedDescription) }
    }

    func alert(_ title: String, _ text: String) {
        let a = NSAlert(); a.messageText = title; a.informativeText = text; a.runModal()
    }

    @objc func revealDataFolder(_ sender: Any?) {
        if let root = api?.splitter.store.root { NSWorkspace.shared.activateFileViewerSelecting([root]) }
    }

    func open(dataRoot: URL) {
        guard Git(root: dataRoot).isRepo else { return alert("This is not a data folder", "Choose the folder that was cloned from your data repository, or clone it.") }
        do { try api.splitter.store.attach(dataRoot) } catch { alert("Could not use this folder", error.localizedDescription) }
    }
    @objc func chooseDataFolderMenu(_ sender: Any?) { chooseDataFolder() }
    @objc func toggleAssistant(_ sender: Any?) { showWindow(); webView?.evaluateJavaScript("window.chat && window.chat.toggle(); 1") }
    @objc func syncData(_ sender: Any?) { showWindow(); webView?.evaluateJavaScript("$('sync').click()") }

    @objc func setAutoSync(_ sender: NSMenuItem) { if let m = sender.representedObject as? String, let mode = AutoSync.Mode(rawValue: m) { api.autoSync.changed(mode) } }
    func validateMenuItem(_ i: NSMenuItem) -> Bool {
        if i.action == #selector(setAutoSync(_:)) { i.state = i.representedObject as? String == AutoSync.mode.rawValue ? .on : .off }
        return true
    }

    @objc func openMain(_ s: Any?) { if api.port != 0 { showWindow() } }
    @objc func togglePlay(_ s: Any?) { api.player.toggle() }
    @objc func nextTrack(_ s: Any?) { api.player.next() }
    @objc func previousTrack(_ s: Any?) { api.player.previous() }

    func buildMenu() {
        let main = NSMenu()
        func sub(_ title: String, _ items: [NSMenuItem]) {
            let m = NSMenu(title: title); items.forEach(m.addItem)
            let host = NSMenuItem(title: title, action: nil, keyEquivalent: ""); host.submenu = m; main.addItem(host)
        }
        func item(_ t: String, _ a: Selector, _ k: String = "") -> NSMenuItem { NSMenuItem(title: t, action: a, keyEquivalent: k) }
        let auto = NSMenuItem(title: "Automatic Sync", action: nil, keyEquivalent: ""); auto.submenu = NSMenu(title: auto.title)
        for m in AutoSync.Mode.allCases {
            let i = item(m.title, #selector(setAutoSync(_:))); i.representedObject = m.rawValue; auto.submenu!.addItem(i)
        }
        sub("AudioManager", [
            item("About AudioManager", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            item("Check for Updates…", #selector(checkForUpdates(_:))), .separator(),
            item("Sync", #selector(syncData(_:)), "s"), auto,
            item("Change Data Folder…", #selector(chooseDataFolderMenu(_:))),
            item("Data Repository…", #selector(editDataRepo(_:))),
            item("Show Data Folder in Finder", #selector(revealDataFolder(_:))), .separator(),
            item("Hide AudioManager", #selector(NSApplication.hide(_:)), "h"),
            item("Quit AudioManager", #selector(NSApplication.terminate(_:)), "q")])
        sub("Edit", [item("Cut", #selector(NSText.cut(_:)), "x"), item("Copy", #selector(NSText.copy(_:)), "c"),
                     item("Paste", #selector(NSText.paste(_:)), "v"), item("Select All", #selector(NSText.selectAll(_:)), "a")])
        sub("Playback", [item("Play / Pause", #selector(togglePlay(_:)), "p"),
                         item("Next", #selector(nextTrack(_:)), String(UnicodeScalar(NSRightArrowFunctionKey)!)),
                         item("Previous", #selector(previousTrack(_:)), String(UnicodeScalar(NSLeftArrowFunctionKey)!))])
        let ask = item("Show or Hide the Assistant", #selector(toggleAssistant(_:)), "a"); ask.keyEquivalentModifierMask = [.command, .shift]
        sub("View", [ask])
        sub("Window", [item("Main Window", #selector(openMain(_:)), "0"),
                       item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
                       item("Close", #selector(NSWindow.performClose(_:)), "w")])
        NSApp.mainMenu = main
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(delegate.headless ? .prohibited : .regular)
app.run()
