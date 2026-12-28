import AppKit
import ServiceManagement
import UserNotifications

enum Status {
    case noDisplays, unidentified, unsaved, correct, different
    case unreadable(String)

    var text: String {
        switch self {
        case .noDisplays: return "No displays found"
        case .unidentified: return "Can't read every monitor's serial"
        case .unsaved: return "No arrangement saved for these displays"
        case .correct: return "Arrangement is correct"
        case .different: return "Differs from saved arrangement"
        case .unreadable(let reason): return "Can't read saved arrangements: \(reason)"
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate,
    UNUserNotificationCenterDelegate
{
    private let store = LayoutStore()
    private let names = MonitorNames()
    private var statusItem: NSStatusItem!
    private var pendingRestores: [DispatchWorkItem] = []
    private var lastEvent: String?

    private var autoRestore: Bool {
        get { UserDefaults.standard.bool(forKey: "autoRestore") }
        set { UserDefaults.standard.set(newValue, forKey: "autoRestore") }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: ["autoRestore": true])

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(
            systemSymbolName: "display.2", accessibilityDescription: "Monitor Keeper")
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem.menu = menu
        updateIcon()

        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: .alert) { _, error in
            if let error { NSLog("MonitorKeeper: %@", error.localizedDescription) }
        }

        // Only react to displays coming and going, so manual rearranging still works.
        CGDisplayRegisterReconfigurationCallback({ _, flags, context in
            let relevant: CGDisplayChangeSummaryFlags = [
                .addFlag, .removeFlag, .enabledFlag, .disabledFlag,
            ]
            guard let context, !flags.isDisjoint(with: relevant) else { return }
            let app = Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { app.scheduleRestore() }
        }, Unmanaged.passUnretained(self).toOpaque())

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.scheduleRestore() }

        scheduleRestore()
    }

    // MARK: Restoring

    /// Displays arrive one at a time, so wait for them to settle, then re-check.
    private func scheduleRestore() {
        cancelPendingRestores()
        guard autoRestore else { return }
        pendingRestores = [2.0, 7.0].map { delay in
            let item = DispatchWorkItem { [weak self] in self?.restoreAutomatically() }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
            return item
        }
    }

    private func cancelPendingRestores() {
        pendingRestores.forEach { $0.cancel() }
        pendingRestores = []
    }

    private func restoreAutomatically() {
        do {
            guard let layout = try restore() else { return }
            record("Restored")
            notify("Monitor arrangement restored", names.summary(of: layout))
        } catch {
            record("Restore failed")
            notify("Couldn't restore monitor arrangement", error.localizedDescription)
            NSLog("MonitorKeeper: %@", error.localizedDescription)
        }
    }

    /// Returns the restored arrangement, or nil if nothing needed moving.
    private func restore() throws -> Layout? {
        let displays = Display.active()
        guard let current = LayoutStore.currentLayout(displays),
              let saved = try store.saved(for: current),
              saved != current
        else { return nil }
        try Display.move(displays.compactMap { display in
            display.serial.flatMap { saved[$0] }.map { (display.id, $0) }
        })
        return saved
    }

    private func status(_ displays: [Display]) -> Status {
        if displays.isEmpty { return .noDisplays }
        guard let current = LayoutStore.currentLayout(displays) else { return .unidentified }
        do {
            guard let saved = try store.saved(for: current) else { return .unsaved }
            return saved == current ? .correct : .different
        } catch {
            return .unreadable(error.localizedDescription)
        }
    }

    private func record(_ event: String) {
        let time = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .short)
        lastEvent = "\(event) at \(time)"
    }

    // MARK: Notifications

    private func notify(_ title: String, _ body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        // A fixed identifier replaces the previous notification instead of piling up.
        let request = UNNotificationRequest(identifier: "restore", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error { NSLog("MonitorKeeper: %@", error.localizedDescription) }
        }
    }

    /// Without this, macOS hides our notifications while one of our dialogs is open.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list])
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        let displays = Display.active()
        let status = status(displays)
        var canSave = false, canRestore = false
        switch status {
        case .unsaved, .correct: canSave = true
        case .different: canSave = true; canRestore = true
        case .noDisplays, .unidentified, .unreadable: break
        }

        menu.removeAllItems()
        addLabel(status.text, to: menu)
        if let lastEvent { addLabel(lastEvent, to: menu) }
        menu.addItem(.separator())

        let renameMenu = NSMenu()
        renameMenu.autoenablesItems = false
        for (index, display) in displays.enumerated() {
            let title = names.title(for: display.serial, at: index, of: displays.count)
            addLabel(title + (display.isMain ? " (main)" : ""), to: menu)
            add("\(title)…", #selector(renameMonitor), to: renameMenu, enabled: display.serial != nil)
                .representedObject = display.serial
        }
        let rename = NSMenuItem(title: "Rename Monitor", action: nil, keyEquivalent: "")
        rename.submenu = renameMenu
        rename.isEnabled = displays.contains { $0.serial != nil }
        menu.addItem(rename)
        menu.addItem(.separator())

        add("Save Current Arrangement", #selector(saveArrangement), to: menu, enabled: canSave)
        add("Restore Now", #selector(restoreNow), to: menu, enabled: canRestore)
        add("Swap Left and Right", #selector(swapDisplays), to: menu, enabled: canSwap(displays))
        menu.addItem(.separator())

        add("Restore Automatically", #selector(toggleAutoRestore), to: menu)
            .state = autoRestore ? .on : .off
        let login = add("Launch at Login", #selector(toggleLogin), to: menu)
        switch SMAppService.mainApp.status {
        case .enabled: login.state = .on
        case .requiresApproval: login.state = .mixed
        default: login.state = .off
        }
        menu.addItem(.separator())

        let quit = add("Quit Monitor Keeper", #selector(NSApplication.terminate(_:)), to: menu)
        quit.target = NSApp
        quit.keyEquivalent = "q"
    }

    private func addLabel(_ title: String, to menu: NSMenu) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }

    @discardableResult
    private func add(
        _ title: String, _ action: Selector, to menu: NSMenu, enabled: Bool = true
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.isEnabled = enabled
        menu.addItem(item)
        return item
    }

    private func updateIcon() {
        statusItem.button?.appearsDisabled = !autoRestore
    }

    // MARK: Actions

    /// Exchanging origins only makes sense for two displays of the same size.
    private func canSwap(_ displays: [Display]) -> Bool {
        displays.count == 2 && displays[0].bounds.size == displays[1].bounds.size
    }

    @objc private func saveArrangement() {
        cancelPendingRestores()
        reportingErrors {
            guard let layout = LayoutStore.currentLayout(Display.active()) else {
                throw AppError("Couldn't read a unique serial for every monitor.")
            }
            try store.save(layout)
            record("Saved")
        }
    }

    @objc private func restoreNow() {
        cancelPendingRestores()
        reportingErrors { if try restore() != nil { record("Restored") } }
    }

    @objc private func swapDisplays() {
        cancelPendingRestores()
        reportingErrors {
            let displays = Display.active()
            guard canSwap(displays) else {
                throw AppError("Swapping needs exactly two monitors of the same size.")
            }
            try Display.move([
                (displays[0].id, displays[1].origin),
                (displays[1].id, displays[0].origin),
            ])
            record("Swapped")
        }
    }

    @objc private func renameMonitor(_ sender: NSMenuItem) {
        guard let serial = sender.representedObject as? String else { return }
        let defaultLabel = MonitorNames.defaultLabel(for: serial)

        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 230, height: 24))
        field.stringValue = names[serial] ?? ""
        field.placeholderString = defaultLabel

        let alert = NSAlert()
        alert.messageText = "Rename \(names.label(for: serial))"
        alert.informativeText = "Leave blank to use \(defaultLabel)."
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field

        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            names.rename(serial, to: field.stringValue)
        }
    }

    @objc private func toggleAutoRestore() {
        autoRestore.toggle()
        updateIcon()
        scheduleRestore()
    }

    @objc private func toggleLogin() {
        reportingErrors {
            let service = SMAppService.mainApp
            switch service.status {
            case .enabled: try service.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try service.register()
            }
        }
    }

    private func reportingErrors(_ action: () throws -> Void) {
        do { try action() } catch {
            let alert = NSAlert()
            alert.messageText = "Monitor Keeper"
            alert.informativeText = error.localizedDescription
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }
}

@main
enum MonitorKeeperApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
