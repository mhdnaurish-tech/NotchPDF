import AppKit

/// Watches the whole Mac for two things:
///  1. the mouse moving (so the island can open when you hover the notch)
///  2. a file being dragged (so the island can open when you drag a file up to the notch)
/// While no mouse button is held, the only cost is a tiny check on each mouse move.
final class DragMonitor {
    var onFileDragMoved: ((NSPoint) -> Void)?
    var onDragEnded: (() -> Void)?
    var onGlobalClick: (() -> Void)?
    var onPointerMoved: ((NSPoint) -> Void)?

    // For the "Troubleshoot" menu item
    private(set) var mouseDownCount = 0
    private(set) var pointerMoveCount = 0
    private(set) var fileDragCount = 0
    private(set) var lastDragTypes: [String] = []
    private(set) var lastDragWasFile = false

    private var monitors: [Any] = []
    private var timer: Timer?
    private let dragBoard = NSPasteboard(name: .drag)
    private var baseline = 0
    private var fileDragSeen = false
    private var changeSeen = false
    private var releasedTicks = 0

    // Every way a file can appear on the drag clipboard (real files, old-style lists, "promised" files).
    private let fileTypeNames: Set<String> = [
        "public.file-url",
        "NSFilenamesPboardType",
        "com.apple.pasteboard.promised-file-url",
        "com.apple.pasteboard.promised-file-content-type",
        "NSFilesPromisePboardType",
        "com.apple.NSFilePromiseItemMetaData"
    ]

    func start() {
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] _ in
            self?.mouseWentDown()
        }) {
            monitors.append(monitor)
        }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] _ in
            self?.pointerMoved()
        }) {
            monitors.append(monitor)
        }
        // Mouse moves over our own island window arrive as "local" events.
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] event in
            self?.pointerMoved()
            return event
        }) {
            monitors.append(monitor)
        }
    }

    func report() -> String {
        var lines: [String] = []
        lines.append("Mouse clicks seen in other apps: \(mouseDownCount)")
        lines.append("Mouse moves seen: \(pointerMoveCount)")
        lines.append("Drags with files seen: \(fileDragCount)")
        if lastDragTypes.isEmpty {
            lines.append("Last drag: none yet")
        } else {
            lines.append("Last drag (\(lastDragWasFile ? "file" : "not a file")) carried:")
            lines.append(lastDragTypes.joined(separator: "\n"))
        }
        return lines.joined(separator: "\n")
    }

    private func pointerMoved() {
        pointerMoveCount += 1
        onPointerMoved?(NSEvent.mouseLocation)
    }

    private func mouseWentDown() {
        mouseDownCount += 1
        onGlobalClick?()
        baseline = dragBoard.changeCount
        fileDragSeen = false
        changeSeen = false
        releasedTicks = 0
        if timer == nil {
            let t = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
                self?.tick()
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
    }

    private func tick() {
        let leftDown = (NSEvent.pressedMouseButtons & 1) != 0
        if leftDown {
            releasedTicks = 0
            if !changeSeen && dragBoard.changeCount != baseline {
                // Something started a drag. Note what it is carrying.
                changeSeen = true
                let types = (dragBoard.types ?? []).map { $0.rawValue }
                lastDragTypes = types
                lastDragWasFile = types.contains(where: { fileTypeNames.contains($0) })
                if lastDragWasFile {
                    fileDragSeen = true
                    fileDragCount += 1
                }
            }
            if fileDragSeen {
                onFileDragMoved?(NSEvent.mouseLocation)
            }
        } else {
            releasedTicks += 1
            if releasedTicks >= 2 {
                timer?.invalidate()
                timer = nil
                if fileDragSeen {
                    fileDragSeen = false
                    onDragEnded?()
                }
            }
        }
    }
}
