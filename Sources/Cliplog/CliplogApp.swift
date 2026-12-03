import AppKit
import Carbon.HIToolbox
import ServiceManagement
import UniformTypeIdentifiers

@main
struct CliplogApp {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = CliplogAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class CliplogAppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let workspace = NSWorkspace.shared
    private let defaults = UserDefaults.standard
    private let loginService = SMAppService.mainApp
    private let monitor = ClipboardMonitor()
    private lazy var store = HistoryStore(
        file: URL.applicationSupportDirectory
            .appending(path: "local.clipboardhistory.mac")
            .appending(path: "History.plist")
    )
    private lazy var shortcut = GlobalShortcut { [weak self] in self?.toggleHistory() }
    private var statusItem: NSStatusItem?
    private var timer: Timer?
    private var panel: HistoryPanel?
    private var isHistoryOpen = false
    private var pasteTarget: NSRunningApplication?
    private var lastExternalApp: NSRunningApplication?
    private var shortcutAvailable = false
    private var storageError: Error?
    private var loginError: Error?
    private var isShowingDialog = false
    private var excludedApps: [String: String] = [:]
    private var capturePaused = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        excludedApps = defaults.dictionary(forKey: "ExcludedApps") as? [String: String] ?? [:]
        capturePaused = defaults.bool(forKey: "CapturePaused")
        lastExternalApp = workspace.frontmostApplication
        storageError = store.loadError

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "clipboard", accessibilityDescription: "cliplog")
        item.button?.image?.isTemplate = true
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item

        shortcutAvailable = shortcut.register()
        workspace.notificationCenter.addObserver(
            self, selector: #selector(applicationActivated(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil
        )
        let timer = Timer(timeInterval: 0.35, target: self, selector: #selector(pollClipboard), userInfo: nil, repeats: true)
        timer.tolerance = 0.08
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        configureLoginOnFirstLaunch()
    }

    func applicationWillTerminate(_ notification: Notification) {
        timer?.invalidate()
        shortcut.unregister()
        workspace.notificationCenter.removeObserver(self)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let historyItem = menuItem("Show History", action: #selector(showHistory))
        if shortcutAvailable {
            historyItem.keyEquivalent = "v"
            historyItem.keyEquivalentModifierMask = [.option, .shift]
        }
        menu.addItem(historyItem)
        if !shortcutAvailable {
            let unavailable = NSMenuItem(title: "⌥⇧V is unavailable", action: nil, keyEquivalent: "")
            menu.addItem(unavailable)
        }
        menu.addItem(menuItem("Clear History…", action: #selector(clearHistory)))
        menu.addItem(menuItem(capturePaused ? "Resume Capture" : "Pause Capture", action: #selector(toggleCapture)))

        let privacy = NSMenuItem(title: "Excluded Apps", action: nil, keyEquivalent: "")
        let privacyMenu = NSMenu()
        privacyMenu.addItem(menuItem("Exclude an App…", action: #selector(chooseExcludedApp)))
        if !excludedApps.isEmpty { privacyMenu.addItem(.separator()) }
        for (id, name) in excludedApps.sorted(by: { $0.value.localizedStandardCompare($1.value) == .orderedAscending }) {
            let remove = menuItem("Remove \(name)", action: #selector(removeExcludedApp(_:)))
            remove.representedObject = id
            privacyMenu.addItem(remove)
        }
        privacy.submenu = privacyMenu
        menu.addItem(privacy)

        menu.addItem(.separator())
        let login = loginService.status == .requiresApproval
            ? menuItem("Allow Open at Login…", action: #selector(toggleLogin))
            : menuItem("Open at Login", action: #selector(toggleLogin))
        login.state = loginService.status == .enabled ? .on : .off
        login.toolTip = loginError?.localizedDescription
        menu.addItem(login)
        if !CGPreflightPostEventAccess() {
            menu.addItem(menuItem("Allow Paste…", action: #selector(requestPastePermission)))
        }
        menu.addItem(menuItem("Quit cliplog", action: #selector(quit)))
    }

    private func menuItem(_ title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func applicationActivated(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        if let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            lastExternalApp = app
        }
        captureClipboard(appID: app?.bundleIdentifier ?? workspace.frontmostApplication?.bundleIdentifier)
    }

    @objc private func pollClipboard() {
        captureClipboard(appID: workspace.frontmostApplication?.bundleIdentifier)
    }

    private func captureClipboard(appID: String?) {
        if capturePaused {
            monitor.discardChanges(appID: appID)
            return
        }
        let parts = monitor.readChanges(
            appID: appID, excludedApps: excludedApps, secureInput: IsSecureEventInputEnabled()
        )
        if !parts.isEmpty {
            do {
                try store.record(parts)
                storageError = nil
            } catch {
                storageError = error
            }
        }
        if isHistoryOpen { refreshPanel() }
    }

    private func toggleHistory() {
        if isHistoryOpen {
            dismissHistory()
        } else {
            showHistory()
        }
    }

    @objc private func showHistory() {
        guard !isHistoryOpen, !isShowingDialog else { return }
        if store.loadError != nil {
            store.retryLoad()
            storageError = store.loadError
        }
        pollClipboard()
        pasteTarget = previousApplication()
        if panel == nil {
            let panel = HistoryPanel()
            panel.onPaste = { [weak self] in self?.paste($0) }
            panel.onDelete = { [weak self] in self?.delete($0) }
            panel.onClear = { [weak self] in self?.clearHistory() }
            panel.onDismiss = { [weak self] in self?.dismissHistory() }
            self.panel = panel
        }
        isHistoryOpen = true
        panel?.present(entries: store.entries, emptyMessage: emptyMessage)
        refreshPanel()
    }

    private var emptyMessage: String {
        if store.loadError != nil {
            return "Clipboard history couldn’t be unlocked. Check Keychain access and reopen history."
        }
        if capturePaused {
            return "Capture is paused. Resume it from the menu bar."
        }
        if NSPasteboard.general.accessBehavior == .alwaysDeny {
            return "Allow clipboard access for cliplog in Privacy & Security."
        }
        return "Copy text to start your history."
    }

    private func refreshPanel() {
        panel?.setEntries(store.entries, emptyMessage: emptyMessage)
        if storageError != nil {
            panel?.setHint("Clipboard history couldn’t be saved.")
        }
    }

    private func dismissHistory() {
        guard isHistoryOpen else { return }
        isHistoryOpen = false
        pasteTarget = nil
        panel?.orderOut(nil)
    }

    private func previousApplication() -> NSRunningApplication? {
        guard let current = workspace.frontmostApplication else { return nil }
        return current.processIdentifier == ProcessInfo.processInfo.processIdentifier ? lastExternalApp : current
    }

    private func paste(_ entry: ClipboardEntry) {
        guard CGPreflightPostEventAccess() else {
            panel?.setHint("Allow Accessibility access to paste from history.")
            requestPastePermission()
            return
        }
        guard let target = pasteTarget,
              !target.isTerminated,
              workspace.frontmostApplication?.processIdentifier == target.processIdentifier else {
            panel?.setHint("Return to the app where you want to paste and reopen history.")
            return
        }
        guard let keyDown = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false),
              monitor.putOnPasteboard(entry) else {
            panel?.setHint("The clipboard item couldn’t be pasted.")
            return
        }

        dismissHistory()
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.postToPid(target.processIdentifier)
        keyUp.postToPid(target.processIdentifier)

        do {
            try store.promote(entry)
            storageError = nil
        } catch {
            storageError = error
        }
    }

    private func delete(_ entry: ClipboardEntry) {
        do {
            try store.remove(entry)
            storageError = nil
            panel?.setHint("")
        } catch {
            storageError = error
        }
        refreshPanel()
    }

    @objc private func clearHistory() {
        guard !isShowingDialog else { return }
        let previous = previousApplication()
        dismissHistory()
        isShowingDialog = true
        defer {
            isShowingDialog = false
            previous?.activate()
        }

        let alert = NSAlert()
        alert.messageText = "Clear clipboard history?"
        alert.informativeText = "This deletes all saved clipboard items."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Clear History").hasDestructiveAction = true
        NSApp.activate()
        guard alert.runModal() == .alertSecondButtonReturn else { return }

        do {
            try store.clear()
            storageError = nil
        } catch {
            storageError = error
            NSAlert(error: error).runModal()
        }
    }

    @objc private func toggleCapture() {
        monitor.discardChanges(appID: workspace.frontmostApplication?.bundleIdentifier)
        capturePaused.toggle()
        defaults.set(capturePaused, forKey: "CapturePaused")
    }

    @objc private func chooseExcludedApp() {
        guard !isShowingDialog else { return }
        let previous = previousApplication()
        dismissHistory()
        isShowingDialog = true
        defer {
            isShowingDialog = false
            previous?.activate()
        }
        let chooser = NSOpenPanel()
        chooser.title = "Exclude an App"
        chooser.message = "Copied text from this app will be skipped."
        chooser.prompt = "Exclude App"
        chooser.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        chooser.allowedContentTypes = [.applicationBundle]
        NSApp.activate()
        guard chooser.runModal() == .OK, let url = chooser.url,
              let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return }
        let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? url.deletingPathExtension().lastPathComponent
        excludedApps[id] = name
        defaults.set(excludedApps, forKey: "ExcludedApps")
    }

    @objc private func removeExcludedApp(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        excludedApps.removeValue(forKey: id)
        defaults.set(excludedApps, forKey: "ExcludedApps")
    }

    private func configureLoginOnFirstLaunch() {
        guard !defaults.bool(forKey: "ConfiguredOpenAtLogin") else { return }
        do {
            if loginService.status != .enabled && loginService.status != .requiresApproval {
                try loginService.register()
            }
            defaults.set(true, forKey: "ConfiguredOpenAtLogin")
        } catch {
            loginError = error
        }
    }

    @objc private func toggleLogin() {
        do {
            switch loginService.status {
            case .enabled:
                try loginService.unregister()
            case .requiresApproval:
                SMAppService.openSystemSettingsLoginItems()
                return
            default:
                try loginService.register()
            }
            loginError = nil
            defaults.set(true, forKey: "ConfiguredOpenAtLogin")
        } catch {
            loginError = error
            NSApp.activate()
            NSAlert(error: error).runModal()
        }
    }

    @objc private func requestPastePermission() {
        _ = CGRequestPostEventAccess()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
