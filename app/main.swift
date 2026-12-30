// SecretBox: menu bar and window app. Storage and .env collection live in core.swift.
import AppKit
import ServiceManagement
import SwiftUI

final class App: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let defaults = UserDefaults.standard
    var watcher: Watcher?
    let store = Store()
    var window: NSWindow?
    var lastLog = "" { didSet { store.lastLog = lastLog } }

    var folder: String? {
        get { defaults.string(forKey: "folder") }
        set { defaults.set(newValue, forKey: "folder") }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        item.button?.image = NSImage(systemSymbolName: "key.fill", accessibilityDescription: "SecretBox")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        installEditMenu()
        startWatching()
        // When launched at login, stay in the menu bar without opening a window.
        let event = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
            == keyAELaunchedAsLogInItem
        if !atLogin { showWindow() }
    }

    // MARK: window

    // Clicking the app in Applications or the Dock while it is running.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return false
    }

    @objc func showWindow() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: MainView(store: store, app: self)))
            w.title = "SecretBox"
            w.setContentSize(NSSize(width: 860, height: 560))
            w.styleMask.insert(.fullSizeContentView)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        NSApp.setActivationPolicy(.regular)  // show a Dock icon while the window is open
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        store.reload()
    }

    func windowWillClose(_ n: Notification) { NSApp.setActivationPolicy(.accessory) }

    // Without an Edit menu, ⌘V does not work in text fields.
    func installEditMenu() {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let main = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: "Quit SecretBox", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appHolder = NSMenuItem()
        appHolder.submenu = appMenu
        main.addItem(appHolder)
        let holder = NSMenuItem()
        holder.submenu = edit
        main.addItem(holder)
        NSApp.mainMenu = main
    }

    // MARK: folder watching

    func startWatching() {
        watcher = nil
        store.folder = folder
        store.running = false
        guard let dir = folder else { return }
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dir, isDirectory: &isFolder), isFolder.boolValue else {
            lastLog = "Folder not found"
            return
        }
        watcher = Watcher(folder: dir, interval: 10) { [weak self] line in
            DispatchQueue.main.async {
                self?.lastLog = line
                if self?.window?.isVisible == true { self?.store.reload() }
            }
        }
        store.running = true
    }

    // MARK: menu

    func add(_ menu: NSMenu, _ title: String, _ action: Selector?, _ value: String? = nil) -> NSMenuItem {
        let i = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
        i.target = self
        i.representedObject = value
        return i
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        _ = add(menu, "Open SecretBox", #selector(showWindow))
        menu.addItem(.separator())
        let listed = try? listSecrets()
        let names = listed ?? []
        if listed == nil {
            _ = add(menu, "Error: cannot read the list", nil)
        } else if names.isEmpty {
            _ = add(menu, "No secrets yet", nil)
        } else {
            _ = add(menu, "Click to copy, hold ⌥ to delete", nil)
        }
        let groups = Dictionary(grouping: names) { name -> String in
            name.lastIndex(of: "/").map { String(name[..<$0]) } ?? "(other)"
        }
        for project in groups.keys.sorted() {
            let sub = NSMenu()
            for name in groups[project]!.sorted() {
                let key = String(name.split(separator: "/").last!)
                _ = add(sub, key, #selector(copySecret(_:)), name)
                let del = add(sub, "Delete \(key)…", #selector(removeSecret(_:)), name)
                del.isAlternate = true
                del.keyEquivalentModifierMask = .option
            }
            menu.addItem(withTitle: project, action: nil, keyEquivalent: "").submenu = sub
        }
        menu.addItem(.separator())
        _ = add(menu, "Add Secret…", #selector(addFromMenu))
        _ = add(menu, folder == nil ? "Choose a Folder to Auto-Save…" : "Change Watched Folder…",
                #selector(chooseFolder))
        if let dir = folder {
            let running = watcher != nil
            _ = add(menu, "\(running ? "Watching" : "STOPPED"): \((dir as NSString).abbreviatingWithTildeInPath)", nil)
            if !lastLog.isEmpty { _ = add(menu, String(lastLog.prefix(80)), nil) }
            _ = add(menu, "Stop Watching", #selector(stopWatching))
        }
        menu.addItem(.separator())
        let login = add(menu, "Open at Login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        _ = add(menu, "Quit SecretBox", #selector(quit))
    }

    // MARK: actions

    func alert(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    @objc func copySecret(_ sender: NSMenuItem) {
        if let name = sender.representedObject as? String { copy(name) }
    }

    @objc func removeSecret(_ sender: NSMenuItem) {
        if let name = sender.representedObject as? String { remove(name) }
    }

    @objc func addFromMenu() { addSecret(prefix: nil) }

    /// Reads a value, showing an alert if that fails.
    func value(of name: String) -> String? {
        do {
            if let value = try readSecret(name) { return value }
            alert("Could not read the secret", "No secret named \(name)")
        } catch {
            alert("Could not read the secret", error.localizedDescription)
        }
        return nil
    }

    func toggleReveal(_ name: String) {
        if store.revealed.removeValue(forKey: name) != nil { return }
        store.revealed[name] = value(of: name)
    }

    func copy(_ name: String) {
        guard let value = value(of: name) else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(value, forType: .string)
        // Ask clipboard managers not to keep it.
        board.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        store.copied = name
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            if self?.store.copied == name { self?.store.copied = nil }
        }
        let count = board.changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
            if board.changeCount == count { board.clearContents() }
        }
    }

    func remove(_ name: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Delete \(name)?"
        a.informativeText = "The secret is removed from the Keychain and cannot be recovered. If it is still in a watched .env file, it will be saved again when that file changes."
        a.addButton(withTitle: "Cancel")
        a.addButton(withTitle: "Delete")
        if a.runModal() == .alertSecondButtonReturn {
            do { try deleteSecret(name) } catch { alert("Could not delete", error.localizedDescription) }
            store.reload()
        }
    }

    func newFolder() {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "New Folder"
        a.informativeText = "Use letters, digits, . _ - (use / for subfolders)."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.placeholderString = "e.g. shop"
        a.accessoryView = field
        a.addButton(withTitle: "Create")
        a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = field
        if a.runModal() != .alertFirstButtonReturn { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespaces)
        if !validPath(name) { return alert("Invalid folder name", "Use letters, digits, . _ - and /") }
        if !store.projects.contains(name) { store.folders.append(name) }
        store.selected = name
    }

    func editSecret(_ name: String) {
        addSecret(prefix: projectOf(name), editing: name)
    }

    // Shared by adding (editing = nil) and editing.
    func addSecret(prefix: String?, editing old: String? = nil) {
        NSApp.activate(ignoringOtherApps: true)
        store.reload()
        var current = ""
        if let old = old {
            guard let found = value(of: old) else { return }
            current = found
        }
        let a = NSAlert()
        a.messageText = old == nil ? "Add Secret" : "Edit \(old!)"
        a.informativeText = "Pick a folder or type a new one. Use letters, digits, . _ -"
        if old != nil && folder != nil {
            a.informativeText += "\nIf this secret comes from a watched .env file, edit the file too, or its value will be saved again."
        }
        let dir = NSComboBox(frame: NSRect(x: 0, y: 64, width: 280, height: 26))
        dir.placeholderString = "folder (optional)"
        dir.addItems(withObjectValues: store.projects.filter { $0 != "(other)" })
        if let p = prefix, p != "(other)" { dir.stringValue = p }
        let key = NSTextField(frame: NSRect(x: 0, y: 32, width: 280, height: 24))
        key.placeholderString = "name, e.g. API_KEY"
        let value = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        value.placeholderString = "value"
        if let old = old {
            key.stringValue = keyOf(old)
            value.stringValue = current
        }
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 92))
        [dir, key, value].forEach { box.addSubview($0) }
        dir.nextKeyView = key
        key.nextKeyView = value
        value.nextKeyView = dir
        a.accessoryView = box
        a.addButton(withTitle: "Save")
        a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = dir.stringValue.isEmpty ? dir : key
        // Reopen the dialog on invalid input, keeping what was typed.
        while a.runModal() == .alertFirstButtonReturn {
            let folderName = dir.stringValue.trimmingCharacters(in: .whitespaces)
            let keyName = key.stringValue.trimmingCharacters(in: .whitespaces)
            if (!folderName.isEmpty && !validPath(folderName)) || !validPath(keyName) || keyName.contains("/") {
                alert("Invalid name", "Folder and name may only use letters, digits, . _ -")
                continue
            }
            let full = folderName.isEmpty ? keyName : "\(folderName)/\(keyName)"
            // Never overwrite an existing secret silently.
            if full != old && store.names.contains(full) {
                let c = NSAlert()
                c.messageText = "\(full) already exists. Overwrite?"
                c.informativeText = "The old value will be lost."
                c.addButton(withTitle: "Cancel")
                c.addButton(withTitle: "Overwrite")
                if c.runModal() != .alertSecondButtonReturn { continue }
            }
            do { try saveSecret(full, value.stringValue) } catch {
                alert("Could not save", error.localizedDescription)
                continue
            }
            // Rename or move: delete the old entry only after the new one is saved.
            if let old = old, old != full {
                do { try deleteSecret(old) } catch {
                    alert("Saved \(full) but could not delete \(old)", error.localizedDescription)
                }
            }
            store.reload()
            store.selected = folderName.isEmpty ? nil : folderName
            return
        }
    }

    @objc func chooseFolder() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "Every variable in the .env files under this folder will be saved to the Keychain."
        if panel.runModal() == .OK, let url = panel.url {
            folder = url.path
            lastLog = ""
            startWatching()
        }
    }

    @objc func stopWatching() {
        folder = nil
        lastLog = ""
        startWatching()
    }

    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { alert("Could not change the setting", error.localizedDescription) }
    }

    @objc func quit() { NSApp.terminate(nil) }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = App()
app.delegate = delegate
app.run()
