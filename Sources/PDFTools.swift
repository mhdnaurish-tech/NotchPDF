import Foundation
import AppKit
import PDFKit
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers

typealias ProgressFn = (String) -> Void

enum PDFToolError: Error {
    case failure(String)   // something went wrong
    case info(String)      // not an error, just "nothing to do"

    var message: String {
        switch self {
        case .failure(let text): return text
        case .info(let text): return text
        }
    }

    var isInfo: Bool {
        if case .info = self { return true }
        return false
    }
}

struct CompressOutcome {
    let url: URL
    let before: Int64
    let after: Int64
    let rasterized: Bool
    let reachedTarget: Bool
}

/// All the actual PDF work. No UI in here.
enum PDFTools {

    // 1.9 MB so it stays under 2 MB whether you count in 1000s or 1024s.
    static let target2MB: Int64 = 1_900_000

    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "gif", "bmp", "webp"]

    static func isPDF(_ url: URL) -> Bool {
        return url.pathExtension.lowercased() == "pdf"
    }

    static func isImage(_ url: URL) -> Bool {
        return imageExtensions.contains(url.pathExtension.lowercased())
    }

    // MARK: - Small helpers

    static func fileSize(_ url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }

    static func sizeString(_ bytes: Int64) -> String {
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func sizeString(of url: URL) -> String {
        return sizeString(fileSize(url))
    }

    static func stem(_ url: URL) -> String {
        return url.deletingPathExtension().lastPathComponent
    }

    /// Results go next to the original file (or Downloads if that folder is read-only).
    static func outputDir(for source: URL) -> URL {
        let dir = source.deletingLastPathComponent()
        if FileManager.default.isWritableFile(atPath: dir.path) {
            return dir
        }
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        return downloads ?? FileManager.default.temporaryDirectory
    }

    /// Never overwrite anything: "name.pdf", "name 2.pdf", "name 3.pdf" ...
    static func uniqueURL(in dir: URL, base: String, ext: String) -> URL {
        func make(_ n: Int) -> URL {
            let name = (n == 1) ? base : "\(base) \(n)"
            if ext.isEmpty {
                return dir.appendingPathComponent(name, isDirectory: true)
            }
            return dir.appendingPathComponent("\(name).\(ext)")
        }
        var n = 1
        while FileManager.default.fileExists(atPath: make(n).path) {
            n += 1
        }
        return make(n)
    }

    static func openPDF(_ url: URL) throws -> PDFDocument {
        guard let doc = PDFDocument(url: url) else {
            throw PDFToolError.failure("Couldn't open \(url.lastPathComponent).")
        }
        if doc.isLocked {
            throw PDFToolError.failure("\(url.lastPathComponent) is password-protected. Unlock it first.")
        }
        return doc
    }

    // MARK: - Split

    /// "1-3, 5, 8-10" -> zero-based page numbers, in the order typed.
    static func parsePages(_ spec: String, total: Int) throws -> [Int] {
        let cleaned = spec.lowercased()
            .replacingOccurrences(of: " to ", with: "-")
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "—", with: "-")
            .replacingOccurrences(of: " ", with: "")
        let tokens = cleaned.split(whereSeparator: { $0 == "," || $0 == ";" }).map { String($0) }
        if tokens.isEmpty {
            throw PDFToolError.failure("Type the pages you want, like 1-3, 5, 8-10.")
        }
        var result: [Int] = []
        for token in tokens {
            if token.contains("-") {
                let parts = token.split(separator: "-", omittingEmptySubsequences: false).map { String($0) }
                guard parts.count == 2, let a = Int(parts[0]) else {
                    throw PDFToolError.failure("“\(token)” isn't a valid page range.")
                }
                let b = parts[1].isEmpty ? total : (Int(parts[1]) ?? -1)
                guard a >= 1, b >= a, b <= total else {
                    throw PDFToolError.failure("“\(token)” doesn't fit — this PDF has \(total) pages.")
                }
                result.append(contentsOf: (a - 1)...(b - 1))
            } else {
                guard let p = Int(token), p >= 1, p <= total else {
                    throw PDFToolError.failure("“\(token)” doesn't fit — this PDF has \(total) pages.")
                }
                result.append(p - 1)
            }
        }
        return result
    }

    /// Pull the given pages (zero-based) out into one new PDF.
    static func extract(url: URL, pages: [Int], label: String) throws -> URL {
        let doc = try openPDF(url)
        let out = PDFDocument()
        var count = 0
        for index in pages {
            if let page = doc.page(at: index), let copy = page.copy() as? PDFPage {
                out.insert(copy, at: count)
                count += 1
            }
        }
        if count == 0 {
            throw PDFToolError.failure("No pages to save.")
        }
        let dest = uniqueURL(in: outputDir(for: url), base: "\(stem(url)) \(label)", ext: "pdf")
        if !out.write(to: dest) {
            throw PDFToolError.failure("Couldn't save \(dest.lastPathComponent).")
        }
        return dest
    }

    /// One new file for every `n` pages, saved into a new folder next to the original.
    /// Returns (folder, files).
    static func splitEvery(url: URL, n: Int, progress: ProgressFn) throws -> (URL, [URL]) {
        let doc = try openPDF(url)
        let total = doc.pageCount
        let step = max(1, n)
        let parts = Int((Double(total) / Double(step)).rounded(.up))
        let folder = uniqueURL(in: outputDir(for: url), base: "\(stem(url)) split", ext: "")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let width = max(2, String(total).count)
        var files: [URL] = []
        var done = 0
        var start = 0
        while start < total {
            let end = min(start + step, total)
            let out = PDFDocument()
            var k = 0
            for index in start..<end {
                if let page = doc.page(at: index), let copy = page.copy() as? PDFPage {
                    out.insert(copy, at: k)
                    k += 1
                }
            }
            let first = String(format: "%0\(width)d", start + 1)
            let last = String(format: "%0\(width)d", end)
            let name = (end - start == 1) ? "\(stem(url)) page \(first)" : "\(stem(url)) pages \(first)-\(last)"
            let dest = folder.appendingPathComponent("\(name).pdf")
            if !out.write(to: dest) {
                throw PDFToolError.failure("Couldn't save \(dest.lastPathComponent).")
            }
            files.append(dest)
            done += 1
            progress("Splitting… \(done)/\(parts)")
            start = end
        }
        return (folder, files)
    }

    // MARK: - Merge

    static func merge(urls: [URL], progress: ProgressFn) throws -> URL {
        guard let first = urls.first else {
            throw PDFToolError.failure("Nothing to merge.")
        }
        let out = PDFDocument()
        var keepAlive: [PDFDocument] = []
        var temps: [URL] = []
        defer {
            for t in temps { try? FileManager.default.removeItem(at: t) }
        }

        var count = 0
        for (i, url) in urls.enumerated() {
            progress("Merging \(i + 1)/\(urls.count)…")
            var source = url
            if isImage(url) {
                let tmp = FileManager.default.temporaryDirectory
                    .appendingPathComponent("notchpdf-\(UUID().uuidString).pdf")
                try writeImagesPDF([url], to: tmp, progress: { _ in })
                temps.append(tmp)
                source = tmp
            }
            let doc = try openPDF(source)
            keepAlive.append(doc)
            for index in 0..<doc.pageCount {
                if let page = doc.page(at: index), let copy = page.copy() as? PDFPage {
                    out.insert(copy, at: count)
                    count += 1
                }
            }
        }
        if count == 0 {
            throw PDFToolError.failure("Those files have no pages.")
        }
        let dest = uniqueURL(in: outputDir(for: first), base: "\(stem(first)) merged", ext: "pdf")
        if !out.write(to: dest) {
            throw PDFToolError.failure("Couldn't save \(dest.lastPathComponent).")
        }
        return dest
    }

    // MARK: - Images -> PDF

    private static func loadImage(_ url: URL) -> (CGImage, Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return nil
        }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientation = (props?[kCGImagePropertyOrientation] as? Int) ?? 1
        return (image, orientation)
    }

    private static func pageInfo(for rect: CGRect) -> CFDictionary {
        var box = rect
        let data = NSData(bytes: &box, length: MemoryLayout<CGRect>.size)
        return [kCGPDFContextMediaBox as String: data] as CFDictionary
    }

    /// One image per page. Each page is the image's own shape, scaled so the long side is A4-sized.
    /// JPEG photos are embedded as-is (no extra quality loss) and phone rotation is respected.
    static func writeImagesPDF(_ images: [URL], to dest: URL, progress: ProgressFn) throws {
        var firstBox = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let ctx = CGContext(dest as CFURL, mediaBox: &firstBox, nil) else {
            throw PDFToolError.failure("Couldn't create \(dest.lastPathComponent).")
        }

        for (i, url) in images.enumerated() {
            if images.count > 1 { progress("Adding image \(i + 1)/\(images.count)…") }
            guard let (image, orientation) = loadImage(url) else {
                ctx.closePDF()
                try? FileManager.default.removeItem(at: dest)
                throw PDFToolError.failure("Couldn't read \(url.lastPathComponent).")
            }

            let iw = CGFloat(image.width)
            let ih = CGFloat(image.height)
            let rotated = (orientation >= 5 && orientation <= 8)
            let dispW = rotated ? ih : iw
            let dispH = rotated ? iw : ih

            let landscape = dispW > dispH
            let maxW: CGFloat = landscape ? 842 : 595
            let maxH: CGFloat = landscape ? 595 : 842
            let scale = min(maxW / dispW, maxH / dispH)

            let rw = iw * scale      // raw (unrotated) drawing size
            let rh = ih * scale
            let pageW = rotated ? rh : rw
            let pageH = rotated ? rw : rh
            let pageBox = CGRect(x: 0, y: 0, width: pageW, height: pageH)

            var transform = CGAffineTransform.identity
            switch orientation {
            case 2:
                transform = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: rw, ty: 0)
            case 3:
                transform = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: rw, ty: rh)
            case 4:
                transform = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: rh)
            case 5, 6:
                transform = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: rw)
            case 7, 8:
                transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: rh, ty: 0)
            default:
                break
            }

            ctx.beginPDFPage(pageInfo(for: pageBox))
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(pageBox)
            ctx.saveGState()
            ctx.concatenate(transform)
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: rw, height: rh))
            ctx.restoreGState()
            ctx.endPDFPage()
        }
        ctx.closePDF()
    }

    // MARK: - Compress

    /// PDFKit (macOS 13+) can re-save a PDF with smaller images. Those option names are looked up by
    /// their system symbol names at run time, so a rename in a future macOS can't break the build.
    private static func pdfKitOption(_ symbol: String) -> PDFDocumentWriteOption? {
        guard let address = dlsym(UnsafeMutableRawPointer(bitPattern: -2), symbol) else { return nil }
        guard let raw = address.load(as: UnsafeRawPointer?.self) else { return nil }
        let text = Unmanaged<NSString>.fromOpaque(raw).takeUnretainedValue() as String
        return PDFDocumentWriteOption(rawValue: text)
    }

    private static func imageShrinkOptions() -> [PDFDocumentWriteOption: Any] {
        var options: [PDFDocumentWriteOption: Any] = [:]
        for name in ["PDFDocumentSaveImagesAsJPEGOption", "PDFDocumentSaveAllImagesAsJPEGOption"] {
            if let key = pdfKitOption(name) {
                options[key] = true
                break
            }
        }
        if let key = pdfKitOption("PDFDocumentOptimizeImagesForScreenOption") {
            options[key] = true
        }
        return options
    }

    /// Compress one PDF. With `targetBytes` it keeps shrinking until it fits (or says it couldn't).
    static func compress(url: URL, targetBytes: Int64?, progress: ProgressFn) throws -> CompressOutcome {
        let before = fileSize(url)
        let doc = try openPDF(url)

        if let target = targetBytes, before <= target {
            throw PDFToolError.info("\(url.lastPathComponent) is already \(sizeString(before)) — under 2 MB.")
        }

        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("notchpdf-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        // Step 1: keep the text and vectors, just shrink the pictures inside.
        progress("Optimizing images…")
        let stepOne = work.appendingPathComponent("a.pdf")
        let options = imageShrinkOptions()
        var best: URL? = nil
        var bestSize = Int64.max
        var rasterized = false
        if !options.isEmpty && doc.write(to: stepOne, withOptions: options) {
            best = stepOne
            bestSize = fileSize(stepOne)
        }

        let goal: Int64 = targetBytes ?? Int64(Double(before) * 0.9)

        // Step 2: if that wasn't enough, turn pages into compressed pictures.
        if bestSize > goal {
            if let target = targetBytes {
                // From gentle to harsh. Jump ahead when we're far from the target.
                let ladder: [(Double, Double)] = [
                    (170, 0.75), (150, 0.65), (130, 0.55), (110, 0.50), (96, 0.45),
                    (80, 0.40), (72, 0.35), (60, 0.30), (50, 0.25)
                ]
                var passing: URL? = nil
                var smallest: URL? = nil
                var smallestSize = Int64.max
                var previousTried = -1
                var index = 0
                var attempt = 0
                while index < ladder.count {
                    let dpi = ladder[index].0
                    let quality = ladder[index].1
                    let out = work.appendingPathComponent("r\(attempt).pdf")
                    attempt += 1
                    try rasterize(url: url, to: out, dpi: dpi, quality: quality, progress: progress)
                    let size = fileSize(out)
                    if size < smallestSize {
                        smallest = out
                        smallestSize = size
                    }
                    if size <= target {
                        passing = out
                        // If we skipped a gentler step on the way, try the one just before.
                        if index - previousTried > 1 {
                            let gentler = index - 1
                            let out2 = work.appendingPathComponent("r\(attempt).pdf")
                            attempt += 1
                            try rasterize(url: url, to: out2, dpi: ladder[gentler].0, quality: ladder[gentler].1, progress: progress)
                            if fileSize(out2) <= target {
                                passing = out2
                            }
                        }
                        break
                    }
                    previousTried = index
                    let ratio = Double(size) / Double(target)
                    var next = index + (ratio > 3 ? 3 : (ratio > 1.8 ? 2 : 1))
                    if next >= ladder.count && index < ladder.count - 1 {
                        next = ladder.count - 1
                    }
                    index = next
                }

                if let passing = passing {
                    best = passing
                    bestSize = fileSize(passing)
                    rasterized = true
                } else if let smallest = smallest, smallestSize < bestSize {
                    best = smallest
                    bestSize = smallestSize
                    rasterized = true
                }
            } else {
                // Plain "Compress": one sensible try at pictures-only.
                let out = work.appendingPathComponent("r0.pdf")
                try rasterize(url: url, to: out, dpi: 150, quality: 0.6, progress: progress)
                let size = fileSize(out)
                if size < bestSize {
                    best = out
                    bestSize = size
                    rasterized = true
                }
            }
        }

        guard let chosen = best, bestSize < before else {
            throw PDFToolError.info("\(url.lastPathComponent) is already well optimized — I couldn't make it smaller.")
        }

        let suffix = (targetBytes == nil) ? "compressed" : "under 2MB"
        let dest = uniqueURL(in: outputDir(for: url), base: "\(stem(url)) \(suffix)", ext: "pdf")
        try fm.copyItem(at: chosen, to: dest)

        let reached: Bool
        if let target = targetBytes {
            reached = bestSize <= target
        } else {
            reached = true
        }
        return CompressOutcome(url: dest, before: before, after: bestSize, rasterized: rasterized, reachedTarget: reached)
    }

    /// Re-draw every page as a JPEG picture at the given resolution and write a new PDF.
    /// Page sizes stay exactly the same; text is no longer selectable.
    static func rasterize(url: URL, to dest: URL, dpi: Double, quality: Double, progress: ProgressFn) throws {
        guard let cgDoc = CGPDFDocument(url as CFURL) else {
            throw PDFToolError.failure("Couldn't open \(url.lastPathComponent).")
        }
        if cgDoc.isEncrypted && !cgDoc.isUnlocked {
            _ = cgDoc.unlockWithPassword("")
        }
        if !cgDoc.isUnlocked {
            throw PDFToolError.failure("\(url.lastPathComponent) is password-protected. Unlock it first.")
        }
        let pageCount = cgDoc.numberOfPages
        if pageCount < 1 {
            throw PDFToolError.failure("\(url.lastPathComponent) has no pages.")
        }

        var firstBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let out = CGContext(dest as CFURL, mediaBox: &firstBox, nil) else {
            throw PDFToolError.failure("Couldn't create a temporary file.")
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()

        for number in 1...pageCount {
            try autoreleasepool {
                guard let page = cgDoc.page(at: number) else { return }
                progress("Shrinking pages… \(number)/\(pageCount) · \(Int(dpi)) dpi")

                let box = page.getBoxRect(.cropBox)
                let turned = abs(Int(page.rotationAngle)) % 180 == 90
                let w = turned ? box.height : box.width     // size in points as you see it
                let h = turned ? box.width : box.height
                if w < 1 || h < 1 { return }

                var scale = CGFloat(dpi / 72.0)
                let longest = max(w, h) * scale
                if longest > 3600 { scale = scale * 3600 / longest }
                let pxW = max(1, Int((w * scale).rounded()))
                let pxH = max(1, Int((h * scale).rounded()))

                guard let bitmap = CGContext(
                    data: nil, width: pxW, height: pxH, bitsPerComponent: 8, bytesPerRow: 0,
                    space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                ) else {
                    throw PDFToolError.failure("Ran out of memory while shrinking pages.")
                }

                let pixelRect = CGRect(x: 0, y: 0, width: pxW, height: pxH)
                bitmap.setFillColor(CGColor(gray: 1, alpha: 1))
                bitmap.fill(pixelRect)
                bitmap.interpolationQuality = .high
                bitmap.concatenate(page.getDrawingTransform(.cropBox, rect: pixelRect, rotate: 0, preserveAspectRatio: true))
                bitmap.drawPDFPage(page)

                guard let rendered = bitmap.makeImage(),
                      let jpeg = jpegData(rendered, quality: quality),
                      let provider = CGDataProvider(data: jpeg as CFData),
                      let picture = CGImage(jpegDataProviderSource: provider, decode: nil,
                                            shouldInterpolate: true, intent: .defaultIntent) else {
                    throw PDFToolError.failure("Couldn't compress page \(number).")
                }

                let pageBox = CGRect(x: 0, y: 0, width: w, height: h)
                out.beginPDFPage(pageInfo(for: pageBox))
                out.draw(picture, in: pageBox)
                out.endPDFPage()
            }
        }
        out.closePDF()
    }

    private static func jpegData(_ image: CGImage, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        if !CGImageDestinationFinalize(destination) { return nil }
        return data as Data
    }
}
