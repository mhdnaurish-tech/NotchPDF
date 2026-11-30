import AppKit
import SwiftUI

/// A see-through square that accepts files dragged from ANY app (Chrome downloads, Finder, Safari, ...)
/// and also handles a plain click. Works with real files and with "file promises" (some apps hand
/// over a file that doesn't exist on disk yet).
final class DropView: NSView {
    var onTargeted: ((Bool) -> Void)?
    var onURLs: (([URL]) -> Void)?
    var onClick: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        var types: [NSPasteboard.PasteboardType] = [
            .fileURL,
            NSPasteboard.PasteboardType("NSFilenamesPboardType")
        ]
        for name in NSFilePromiseReceiver.readableDraggedTypes {
            types.append(NSPasteboard.PasteboardType(name))
        }
        registerForDraggedTypes(types)
    }

    required init?(coder: NSCoder) {
        fatalError("not used")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return true
    }

    override func mouseDown(with event: NSEvent) {
        // swallow, the click is reported on mouse-up
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if bounds.contains(point) {
            onClick?()
        }
    }

    // MARK: Drag destination

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        onTargeted?(true)
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onTargeted?(false)
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        onTargeted?(false)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        return true
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onTargeted?(false)
        let board = sender.draggingPasteboard

        // 1) Normal files
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let urls = board.readObjects(forClasses: [NSURL.self], options: options) as? [URL], !urls.isEmpty {
            onURLs?(urls)
            return true
        }

        // 1b) Old-style list of file paths (some apps still use this)
        let legacyType = NSPasteboard.PasteboardType("NSFilenamesPboardType")
        if let paths = board.propertyList(forType: legacyType) as? [String], !paths.isEmpty {
            onURLs?(paths.map { URL(fileURLWithPath: $0) })
            return true
        }

        // 2) File promises (the sender creates the file for us in Downloads)
        if let receivers = board.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver],
           !receivers.isEmpty {
            receivePromised(receivers)
            return true
        }
        return false
    }

    private func receivePromised(_ receivers: [NSFilePromiseReceiver]) {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        let destination = downloads ?? FileManager.default.temporaryDirectory
        let collector = URLCollector()
        let group = DispatchGroup()
        let queue = OperationQueue()

        for (index, receiver) in receivers.enumerated() {
            group.enter()
            receiver.receivePromisedFiles(atDestination: destination, options: [:], operationQueue: queue) { url, error in
                if error == nil {
                    collector.add(index, url)
                }
                group.leave()
            }
        }

        group.notify(queue: .main) { [weak self] in
            let urls = collector.ordered()
            if !urls.isEmpty {
                self?.onURLs?(urls)
            }
        }
    }
}

struct DropZone: NSViewRepresentable {
    var onTargeted: (Bool) -> Void
    var onURLs: ([URL]) -> Void
    var onClick: () -> Void

    func makeNSView(context: Context) -> DropView {
        let view = DropView(frame: .zero)
        view.onTargeted = onTargeted
        view.onURLs = onURLs
        view.onClick = onClick
        return view
    }

    func updateNSView(_ view: DropView, context: Context) {
        view.onTargeted = onTargeted
        view.onURLs = onURLs
        view.onClick = onClick
    }
}
