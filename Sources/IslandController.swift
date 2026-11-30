import AppKit
import SwiftUI
import Combine
import UniformTypeIdentifiers

/// A borderless window that floats above everything (even the menu bar) at the top of the screen.
final class IslandPanel: NSPanel {
    override var canBecomeKey: Bool { return true }
    override var canBecomeMain: Bool { return false }

    // Normally macOS pushes windows below the menu bar. We want to sit in the notch area.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        return frameRect
    }
}

final class IslandController {
    let model = IslandModel()
    private let panel: IslandPanel
    private var cancellables = Set<AnyCancellable>()
    private var autoDismissWork: DispatchWorkItem?
    private var hideWork: DispatchWorkItem?
    private var hoverWork: DispatchWorkItem?
    private var leaveWork: DispatchWorkItem?
    private var currentScreen: NSScreen?
    private var previousApp: NSRunningApplication?

    init() {
        let size = IslandView.canvas
        panel = IslandPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isMovable = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.acceptsMouseMovedEvents = true

        let host = NSHostingView(rootView: IslandView(model: model))
        host.sizingOptions = []
        panel.contentView = host

        model.controller = self
        model.$phase
            .receive(on: DispatchQueue.main)
            .sink { [weak self] phase in
                self?.phaseChanged(phase)
            }
            .store(in: &cancellables)
    }

    // MARK: - Reacting to the mouse

    /// Called when a file is being dragged (dragging = true) or the mouse just moves (dragging = false).
    func pointerMoved(to point: NSPoint, dragging: Bool) {
        guard let screen = screenContaining(point) else { return }

        switch model.phase {
        case .hidden:
            if dragging {
                if inDragZone(point, on: screen) {
                    cancelHoverOpen()
                    show(on: screen, phase: .tools)
                }
            } else if hasNotch(screen) && inHoverZone(point, on: screen) {
                if hoverWork == nil {
                    scheduleHoverOpen()
                }
            } else {
                cancelHoverOpen()
            }
        case .tools:
            // The island stays open while you go and grab a file (e.g. from Chrome downloads).
            // It only folds away after the mouse has been away for a while, never during a drag.
            if inKeepZone(point, on: currentScreen ?? screen) || dragging {
                cancelLeave()
            } else if leaveWork == nil {
                scheduleLeave()
            }
        case .done, .failed:
            if dragging && inDragZone(point, on: screen) {
                show(on: screen, phase: .tools)
            }
        default:
            break
        }
    }

    func fileDragEnded() {
        // Nothing dropped? Start the "mouse is away" countdown instead of snapping shut.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            guard let self = self else { return }
            if self.model.phase == .tools, self.leaveWork == nil {
                let p = NSEvent.mouseLocation
                if let screen = self.currentScreen, !self.inKeepZone(p, on: screen) {
                    self.scheduleLeave()
                }
            }
        }
    }

    func globalClick() {
        // Clicking anywhere else closes a finished/failed message.
        if model.phase == .done || model.phase == .failed {
            collapse()
        }
    }

    // MARK: - Zones

    private func hasNotch(_ screen: NSScreen) -> Bool {
        return screen.safeAreaInsets.top > 0
    }

    private func screenContaining(_ point: NSPoint) -> NSScreen? {
        for screen in NSScreen.screens {
            if screen.frame.insetBy(dx: -2, dy: -2).contains(point) {
                return screen
            }
        }
        return NSScreen.main
    }

    /// Mouse resting right on the notch (the camera area).
    private func inHoverZone(_ p: NSPoint, on screen: NSScreen) -> Bool {
        let f = screen.frame
        let notch = IslandController.notchSize(of: screen)
        return (f.maxY - p.y) <= notch.height + 4 && abs(p.x - f.midX) <= notch.width / 2 + 8
    }

    /// While dragging a file, a roomier area around the notch.
    private func inDragZone(_ p: NSPoint, on screen: NSScreen) -> Bool {
        let f = screen.frame
        return (f.maxY - p.y) <= 60 && abs(p.x - f.midX) <= 260
    }

    /// The island plus a margin. Leave it and the island folds back into the notch.
    private func inKeepZone(_ p: NSPoint, on screen: NSScreen) -> Bool {
        let f = screen.frame
        let w = model.islandWidth + 60
        let h = model.islandHeight + 40
        let zone = NSRect(x: f.midX - w / 2, y: f.maxY - h, width: w, height: h)
        return zone.insetBy(dx: -2, dy: -2).contains(p)
    }

    private func scheduleHoverOpen() {
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.hoverWork = nil
            guard self.model.phase == .hidden else { return }
            let p = NSEvent.mouseLocation
            guard let screen = self.screenContaining(p), self.hasNotch(screen), self.inHoverZone(p, on: screen) else { return }
            self.show(on: screen, phase: .tools)
        }
        hoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func cancelHoverOpen() {
        hoverWork?.cancel()
        hoverWork = nil
    }

    private func scheduleLeave() {
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.leaveWork = nil
            guard self.model.phase == .tools, let screen = self.currentScreen else { return }
            let p = NSEvent.mouseLocation
            if self.inKeepZone(p, on: screen) { return }
            let buttonDown = (NSEvent.pressedMouseButtons & 1) != 0
            if buttonDown {
                self.scheduleLeave()   // you're mid-click or mid-drag, wait some more
            } else {
                self.collapse()
            }
        }
        leaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8.0, execute: work)
    }

    private func cancelLeave() {
        leaveWork?.cancel()
        leaveWork = nil
    }

    // MARK: - Showing / hiding

    func show(on screen: NSScreen, phase: Phase) {
        hideWork?.cancel()
        autoDismissWork?.cancel()
        cancelLeave()
        currentScreen = screen

        model.notch = IslandController.notchSize(of: screen)
        model.expanded = false
        model.targetedTool = nil
        if model.phase == .done || model.phase == .failed {
            model.reset()
        }
        model.selected = []
        model.hint = nil
        model.phase = phase
        if phase == .tools {
            model.loadRecents()
        }

        let f = screen.frame
        let size = IslandView.canvas
        let frame = NSRect(x: f.midX - size.width / 2, y: f.maxY - size.height, width: size.width, height: size.height)
        panel.setFrame(frame, display: false)
        panel.ignoresMouseEvents = false
        panel.orderFrontRegardless()

        // Wait a beat so the notch-sized pill is drawn first, then grow it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
            self?.model.expanded = true
        }
    }

    func collapse() {
        autoDismissWork?.cancel()
        cancelLeave()
        model.expanded = false
        model.reset()
        panel.ignoresMouseEvents = true   // clicks pass through while it folds away

        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.panel.orderOut(nil)
            // Hand keyboard focus back to whatever app you were using before.
            if NSApp.isActive, let previous = self.previousApp {
                previous.activate(options: [])
            }
            self.previousApp = nil
        }
        hideWork?.cancel()
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    func dismiss() {
        collapse()
    }

    private func phaseChanged(_ phase: Phase) {
        autoDismissWork?.cancel()
        switch phase {
        case .split, .merge, .images:
            // These need typing / clicking, so the panel has to take keyboard focus.
            if previousApp == nil, let front = NSWorkspace.shared.frontmostApplication,
               front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
                previousApp = front
            }
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        case .done:
            scheduleAutoDismiss(after: 15)
        case .failed:
            scheduleAutoDismiss(after: 10)
        default:
            break
        }
    }

    private func scheduleAutoDismiss(after seconds: Double) {
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            if self.model.phase == .done || self.model.phase == .failed {
                self.collapse()
            }
        }
        autoDismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    // MARK: - Menu bar fallback: pick files with a normal file dialog

    func pickFiles(for tool: Tool) {
        NSApp.activate(ignoringOtherApps: true)
        let dialog = NSOpenPanel()
        dialog.allowsMultipleSelection = true
        dialog.canChooseFiles = true
        dialog.canChooseDirectories = false
        dialog.allowedContentTypes = tool.pickerTypes
        dialog.message = tool.menuTitle.replacingOccurrences(of: "…", with: "") + " — choose your file(s)"
        guard dialog.runModal() == .OK, !dialog.urls.isEmpty else { return }

        let screen = NSScreen.main ?? NSScreen.screens[0]
        show(on: screen, phase: .working)
        model.begin(tool: tool, urls: dialog.urls)
    }

    // MARK: - Notch geometry

    static func notchSize(of screen: NSScreen) -> CGSize {
        if screen.safeAreaInsets.top > 0 {
            let height = screen.safeAreaInsets.top
            var width: CGFloat = 190
            if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
                width = screen.frame.width - left.width - right.width
            }
            return CGSize(width: width, height: height)
        }
        // No notch on this screen: start from a small pill at the top centre.
        return CGSize(width: 170, height: 28)
    }
}
