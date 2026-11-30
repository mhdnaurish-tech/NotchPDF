import AppKit
import SwiftUI
import Combine
import PDFKit
import UniformTypeIdentifiers

// MARK: - Tools

enum Tool: String, CaseIterable, Identifiable {
    case split, merge, compress, compressTo2MB, imagesToPDF

    var id: String { return rawValue }

    var title: String {
        switch self {
        case .split: return "Split"
        case .merge: return "Merge"
        case .compress: return "Compress"
        case .compressTo2MB: return "Compress"
        case .imagesToPDF: return "JPG"
        }
    }

    var subtitle: String {
        switch self {
        case .split: return "PDF"
        case .merge: return "PDFs"
        case .compress: return "PDF"
        case .compressTo2MB: return "under 2 MB"
        case .imagesToPDF: return "to PDF"
        }
    }

    var symbol: String {
        switch self {
        case .split: return "scissors"
        case .merge: return "arrow.triangle.merge"
        case .compress: return "arrow.down.right.and.arrow.up.left"
        case .compressTo2MB: return "arrow.down.doc"
        case .imagesToPDF: return "photo.on.rectangle"
        }
    }

    var menuTitle: String {
        switch self {
        case .split: return "Split PDF…"
        case .merge: return "Merge PDFs…"
        case .compress: return "Compress PDF…"
        case .compressTo2MB: return "Compress PDF under 2 MB…"
        case .imagesToPDF: return "JPG to PDF…"
        }
    }

    var pickerTypes: [UTType] {
        switch self {
        case .split, .compress, .compressTo2MB: return [UTType.pdf]
        case .merge: return [UTType.pdf, UTType.image]
        case .imagesToPDF: return [UTType.image]
        }
    }
}

enum SplitMode: String, CaseIterable, Identifiable {
    case range = "Page range"
    case pages = "Pick pages"
    case every = "Every N pages"

    var id: String { return rawValue }
}

enum Phase: Equatable {
    case hidden      // nothing on screen
    case tools       // island is open, waiting for you to drop a file on a tool
    case split       // asking which pages
    case merge       // showing the merge order
    case images      // one PDF or many?
    case working
    case done
    case failed
}

struct JobResult {
    var reveal: [URL]
    var headline: String
    var detail: String
}

/// Collects file URLs coming back from several drag providers at once.
final class URLCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [(Int, URL)] = []

    func add(_ index: Int, _ url: URL) {
        lock.lock()
        items.append((index, url))
        lock.unlock()
    }

    func ordered() -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        return items.sorted { $0.0 < $1.0 }.map { $0.1 }
    }
}

// MARK: - Model

final class IslandModel: ObservableObject {
    weak var controller: IslandController?

    @Published var phase: Phase = .hidden
    @Published var expanded = false
    @Published var notch = CGSize(width: 190, height: 32)
    @Published var contentHeight: CGFloat = 70
    @Published var recents: [URL] = []
    @Published var selected: [URL] = []
    @Published var hint: String? = nil
    @Published var targetedTool: Tool? = nil

    // Input
    @Published var files: [URL] = []
    @Published var pageCount = 0
    @Published var splitMode: SplitMode = .range
    @Published var fromText = "1"
    @Published var toText = ""
    @Published var pagesText = ""
    @Published var everyText = "1"
    @Published var combineImages = true
    @Published var inlineError: String? = nil

    // Output
    @Published var message = ""
    @Published var detail = ""
    @Published var isInfo = false
    @Published var outputs: [URL] = []

    var islandWidth: CGFloat {
        switch phase {
        case .hidden: return notch.width
        case .tools: return 580
        case .split, .merge, .images: return 520
        case .working: return 340
        case .done, .failed: return 480
        }
    }

    var islandHeight: CGFloat {
        return notch.height + 8 + contentHeight + 18
    }

    var headerTitle: String {
        switch phase {
        case .split:
            let name = files.first?.lastPathComponent ?? "PDF"
            return "\(name) · \(pageCount) page\(pageCount == 1 ? "" : "s")"
        case .merge:
            return "Merge \(files.count) file\(files.count == 1 ? "" : "s")"
        case .images:
            return "\(files.count) images → PDF"
        default:
            return ""
        }
    }

    func reset() {
        phase = .hidden
        targetedTool = nil
        files = []
        pageCount = 0
        inlineError = nil
        message = ""
        detail = ""
        isInfo = false
        outputs = []
        selected = []
        hint = nil
    }

    // MARK: Recent downloads shelf + tapping tools

    func loadRecents() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
            let keys: [URLResourceKey] = [.contentModificationDateKey]
            let items = (try? FileManager.default.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
            let wanted = items.filter { PDFTools.isPDF($0) || PDFTools.isImage($0) }
            var dated: [(URL, Date)] = []
            for url in wanted {
                let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                dated.append((url, date ?? Date.distantPast))
            }
            dated.sort { $0.1 > $1.1 }
            let newest = dated.prefix(8).map { $0.0 }
            DispatchQueue.main.async {
                self?.recents = newest
            }
        }
    }

    func toggleSelect(_ url: URL) {
        hint = nil
        if let index = selected.firstIndex(of: url) {
            selected.remove(at: index)
        } else {
            selected.append(url)
        }
    }

    /// Tapping a tool with files already picked from the shelf.
    func toolTapped(_ tool: Tool) {
        if selected.isEmpty {
            hint = "Tap a file below first, or drag one onto \(tool.title) \(tool.subtitle)."
            return
        }
        let urls = selected
        selected = []
        hint = nil
        message = "Reading files…"
        detail = ""
        phase = .working
        begin(tool: tool, urls: IslandModel.expandFolders(urls))
    }

    // MARK: Dropping

    func handleDrop(urls: [URL], tool: Tool) {
        targetedTool = nil
        selected = []
        hint = nil
        message = "Reading files…"
        detail = ""
        phase = .working
        begin(tool: tool, urls: IslandModel.expandFolders(urls))
    }

    func appendMerge(urls: [URL]) {
        for url in IslandModel.expandFolders(urls) {
            let ok = PDFTools.isPDF(url) || PDFTools.isImage(url)
            if ok && !files.contains(url) {
                files.append(url)
            }
        }
    }

    func appendMerge(_ providers: [NSItemProvider]) {
        IslandModel.loadURLs(from: providers) { [weak self] urls in
            self?.appendMerge(urls: urls)
        }
    }

    static func loadURLs(from providers: [NSItemProvider], completion: @escaping ([URL]) -> Void) {
        let collector = URLCollector()
        let group = DispatchGroup()
        let typeID = UTType.fileURL.identifier

        for (index, provider) in providers.enumerated() {
            if !provider.hasItemConformingToTypeIdentifier(typeID) { continue }
            group.enter()
            provider.loadItem(forTypeIdentifier: typeID, options: nil) { item, _ in
                var url: URL? = nil
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else if let direct = item as? URL {
                    url = direct
                } else if let text = item as? String {
                    url = URL(string: text)
                }
                if let url = url {
                    collector.add(index, url)
                }
                group.leave()
            }
        }

        group.notify(queue: .main) {
            completion(expandFolders(collector.ordered()))
        }
    }

    /// Dropping a folder? Use the files inside it (one level deep).
    static func expandFolders(_ urls: [URL]) -> [URL] {
        var result: [URL] = []
        for url in urls {
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            if isDir {
                let inside = (try? FileManager.default.contentsOfDirectory(
                    at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                result.append(contentsOf: inside)
            } else {
                result.append(url)
            }
        }
        return result
    }

    // MARK: Start a tool

    func begin(tool: Tool, urls: [URL]) {
        let sorted = urls.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
        let pdfs = sorted.filter { PDFTools.isPDF($0) }
        let images = sorted.filter { PDFTools.isImage($0) }
        inlineError = nil

        switch tool {
        case .split:
            guard let first = pdfs.first else {
                fail("Split needs a PDF — drop a .pdf file.")
                return
            }
            guard let doc = PDFDocument(url: first) else {
                fail("Couldn't open \(first.lastPathComponent).")
                return
            }
            if doc.isLocked {
                fail("\(first.lastPathComponent) is password-protected. Unlock it first.")
                return
            }
            files = [first]
            pageCount = doc.pageCount
            splitMode = .range
            fromText = "1"
            toText = ""
            pagesText = ""
            everyText = "1"
            phase = .split

        case .merge:
            let all = sorted.filter { PDFTools.isPDF($0) || PDFTools.isImage($0) }
            guard !all.isEmpty else {
                fail("Merge needs PDFs — drop two or more.")
                return
            }
            files = all
            phase = .merge

        case .compress:
            guard !pdfs.isEmpty else {
                fail("Compress needs a PDF — drop a .pdf file.")
                return
            }
            runCompress(urls: pdfs, target: nil)

        case .compressTo2MB:
            guard !pdfs.isEmpty else {
                fail("Compress needs a PDF — drop a .pdf file.")
                return
            }
            runCompress(urls: pdfs, target: PDFTools.target2MB)

        case .imagesToPDF:
            guard !images.isEmpty else {
                fail("Drop JPG or PNG images to turn them into a PDF.")
                return
            }
            files = images
            combineImages = true
            if images.count == 1 {
                runImages()
            } else {
                phase = .images
            }
        }
    }

    // MARK: Jobs

    private func run(_ title: String, job: @escaping (ProgressFn) throws -> JobResult) {
        inlineError = nil
        message = title
        detail = ""
        phase = .working

        let report: ProgressFn = { [weak self] text in
            DispatchQueue.main.async { self?.message = text }
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let result = try job(report)
                DispatchQueue.main.async { self?.finish(result) }
            } catch let error as PDFToolError {
                DispatchQueue.main.async { self?.fail(error.message, info: error.isInfo) }
            } catch {
                DispatchQueue.main.async { self?.fail(error.localizedDescription) }
            }
        }
    }

    func runSplit() {
        guard let url = files.first else { return }
        let total = pageCount
        let mode = splitMode

        do {
            switch mode {
            case .range:
                let fromRaw = fromText.trimmingCharacters(in: .whitespaces)
                let toRaw = toText.trimmingCharacters(in: .whitespaces)
                guard let from = Int(fromRaw) else {
                    throw PDFToolError.failure("Type the first page number.")
                }
                let to = toRaw.isEmpty ? total : (Int(toRaw) ?? -1)
                guard from >= 1, to >= from, to <= total else {
                    throw PDFToolError.failure("Use pages 1–\(total), and “to” can't be smaller than “from”.")
                }
                let pages = Array((from - 1)...(to - 1))
                let label = (from == to) ? "page \(from)" : "pages \(from)-\(to)"
                run("Splitting…") { _ in
                    let out = try PDFTools.extract(url: url, pages: pages, label: label)
                    return JobResult(
                        reveal: [out],
                        headline: "Saved \(pages.count) page\(pages.count == 1 ? "" : "s")",
                        detail: "\(out.lastPathComponent) · \(PDFTools.sizeString(of: out))")
                }

            case .pages:
                let spec = pagesText
                let pages = try PDFTools.parsePages(spec, total: total)
                let compact = String(spec.filter { !$0.isWhitespace }.prefix(40))
                let label = "pages \(compact)"
                run("Splitting…") { _ in
                    let out = try PDFTools.extract(url: url, pages: pages, label: label)
                    return JobResult(
                        reveal: [out],
                        headline: "Saved \(pages.count) page\(pages.count == 1 ? "" : "s")",
                        detail: "\(out.lastPathComponent) · \(PDFTools.sizeString(of: out))")
                }

            case .every:
                let raw = everyText.trimmingCharacters(in: .whitespaces)
                guard let n = Int(raw), n >= 1 else {
                    throw PDFToolError.failure("Type how many pages per file, like 1 or 5.")
                }
                run("Splitting…") { progress in
                    let (folder, made) = try PDFTools.splitEvery(url: url, n: n, progress: progress)
                    return JobResult(
                        reveal: [folder],
                        headline: "Made \(made.count) file\(made.count == 1 ? "" : "s")",
                        detail: "In the folder “\(folder.lastPathComponent)”")
                }
            }
        } catch let error as PDFToolError {
            inlineError = error.message
        } catch {
            inlineError = error.localizedDescription
        }
    }

    func runMerge() {
        let urls = files
        if urls.count < 2 {
            inlineError = "Add at least two files to merge."
            return
        }
        run("Merging…") { progress in
            let out = try PDFTools.merge(urls: urls, progress: progress)
            return JobResult(
                reveal: [out],
                headline: "Merged \(urls.count) files",
                detail: "\(out.lastPathComponent) · \(PDFTools.sizeString(of: out))")
        }
    }

    func runCompress(urls: [URL], target: Int64?) {
        let title = (target == nil) ? "Compressing…" : "Shrinking under 2 MB…"
        run(title) { progress in
            var made: [CompressOutcome] = []
            var firstError: PDFToolError? = nil

            for (i, url) in urls.enumerated() {
                let prefix = urls.count > 1 ? "File \(i + 1)/\(urls.count) · " : ""
                do {
                    let outcome = try PDFTools.compress(url: url, targetBytes: target) { text in
                        progress(prefix + text)
                    }
                    made.append(outcome)
                } catch let error as PDFToolError {
                    if firstError == nil { firstError = error }
                }
            }

            if made.isEmpty, let error = firstError {
                throw error
            }

            let reveal = made.map { $0.url }
            let before = made.reduce(Int64(0)) { $0 + $1.before }
            let after = made.reduce(Int64(0)) { $0 + $1.after }
            let sawImages = made.contains { $0.rasterized }
            let missed = made.contains { !$0.reachedTarget }

            let headline: String
            if target != nil {
                headline = missed
                    ? "Smallest I could get: \(PDFTools.sizeString(after))"
                    : "Now \(PDFTools.sizeString(after)) — under 2 MB"
            } else {
                let saved = before > 0 ? Int((1.0 - Double(after) / Double(before)) * 100) : 0
                headline = "\(PDFTools.sizeString(before)) → \(PDFTools.sizeString(after))  (−\(saved)%)"
            }

            var detail = made.count == 1 ? made[0].url.lastPathComponent : "\(made.count) files compressed"
            if sawImages { detail += " · pages became images, text isn't selectable" }
            if missed { detail += " · couldn't reach 2 MB" }

            return JobResult(reveal: reveal, headline: headline, detail: detail)
        }
    }

    func runImages() {
        let images = files
        let combine = combineImages || images.count == 1
        run("Making PDF…") { progress in
            if combine {
                let first = images[0]
                let base = images.count == 1
                    ? PDFTools.stem(first)
                    : "\(PDFTools.stem(first)) + \(images.count - 1) more"
                let dest = PDFTools.uniqueURL(in: PDFTools.outputDir(for: first), base: base, ext: "pdf")
                try PDFTools.writeImagesPDF(images, to: dest, progress: progress)
                return JobResult(
                    reveal: [dest],
                    headline: "PDF ready — \(PDFTools.sizeString(of: dest))",
                    detail: "\(dest.lastPathComponent) · \(images.count) page\(images.count == 1 ? "" : "s")")
            }

            var made: [URL] = []
            for (i, url) in images.enumerated() {
                progress("Converting \(i + 1)/\(images.count)…")
                let dest = PDFTools.uniqueURL(in: PDFTools.outputDir(for: url), base: PDFTools.stem(url), ext: "pdf")
                try PDFTools.writeImagesPDF([url], to: dest, progress: { _ in })
                made.append(dest)
            }
            return JobResult(
                reveal: made,
                headline: "Made \(made.count) PDFs",
                detail: "Saved next to the original images")
        }
    }

    // MARK: Results

    func finish(_ result: JobResult) {
        outputs = result.reveal
        message = result.headline
        detail = result.detail
        isInfo = false
        phase = .done
    }

    func fail(_ text: String, info: Bool = false) {
        message = text
        detail = ""
        isInfo = info
        phase = .failed
    }

    func revealOutputs() {
        if !outputs.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(outputs)
        }
        controller?.dismiss()
    }

    func requestClose() {
        controller?.dismiss()
    }

    // MARK: Merge list editing

    func move(_ index: Int, by delta: Int) {
        let other = index + delta
        guard files.indices.contains(index), files.indices.contains(other) else { return }
        files.swapAt(index, other)
    }

    func remove(at index: Int) {
        guard files.indices.contains(index) else { return }
        files.remove(at: index)
        if files.isEmpty {
            controller?.dismiss()
        }
    }
}
