import AppKit
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private let controller = IslandController()
    private let dragMonitor = DragMonitor()

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMenu()

        dragMonitor.onFileDragMoved = { [weak self] point in
            self?.controller.pointerMoved(to: point, dragging: true)
        }
        dragMonitor.onPointerMoved = { [weak self] point in
            self?.controller.pointerMoved(to: point, dragging: false)
        }
        dragMonitor.onDragEnded = { [weak self] in
            self?.controller.fileDragEnded()
        }
        dragMonitor.onGlobalClick = { [weak self] in
            self?.controller.globalClick()
        }
        dragMonitor.start()
    }

    // MARK: Menu bar item (also a fallback if you don't want to drag)

    private func setupMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            if let image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled",
                                   accessibilityDescription: "NotchPDF") {
                button.image = image
            } else {
                button.title = "PDF"
            }
        }

        let menu = NSMenu()
        let header = NSMenuItem(title: "NotchPDF — hover the notch or drag a file to it", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(NSMenuItem.separator())

        for tool in Tool.allCases {
            let entry = NSMenuItem(title: tool.menuTitle, action: #selector(pickFiles(_:)), keyEquivalent: "")
            entry.target = self
            entry.representedObject = tool.rawValue
            menu.addItem(entry)
        }

        menu.addItem(NSMenuItem.separator())

        let login = NSMenuItem(title: "Open at login", action: #selector(toggleLogin(_:)), keyEquivalent: "")
        login.target = self
        login.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        menu.addItem(login)

        menu.addItem(NSMenuItem.separator())

        let help = NSMenuItem(title: "Troubleshoot…", action: #selector(showReport), keyEquivalent: "")
        help.target = self
        menu.addItem(help)

        let quit = NSMenuItem(title: "Quit NotchPDF", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        item.menu = menu
        statusItem = item
    }

    @objc private func pickFiles(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let tool = Tool(rawValue: raw) else { return }
        controller.pickFiles(for: tool)
    }

    @objc private func toggleLogin(_ sender: NSMenuItem) {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSSound.beep()
        }
        sender.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
    }

    @objc private func showReport() {
        let alert = NSAlert()
        alert.messageText = "NotchPDF status"
        alert.informativeText = dragMonitor.report()
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
