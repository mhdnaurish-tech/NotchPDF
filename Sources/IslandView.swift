import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Shape (flush with the screen top, bottom corners rounded, "ears" that blend into the notch)

struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { return AnimatablePair(topRadius, bottomRadius) }
        set {
            topRadius = newValue.first
            bottomRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let t = topRadius
        let b = bottomRadius
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.minX + t, y: rect.minY + t),
                          control: CGPoint(x: rect.minX + t, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + t, y: rect.maxY - b))
        path.addQuadCurve(to: CGPoint(x: rect.minX + t + b, y: rect.maxY),
                          control: CGPoint(x: rect.minX + t, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - t - b, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - t, y: rect.maxY - b),
                          control: CGPoint(x: rect.maxX - t, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - t, y: rect.minY + t))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                          control: CGPoint(x: rect.maxX - t, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

private struct HeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

// MARK: - Root

struct IslandView: View {
    /// Size of the transparent window the island lives in.
    static let canvas = CGSize(width: 640, height: 360)

    @ObservedObject var model: IslandModel

    var body: some View {
        let notch = model.notch
        let islandWidth = max(model.islandWidth, notch.width)
        let islandHeight = model.islandHeight

        ZStack(alignment: .top) {
            Color.clear

            ZStack(alignment: .top) {
                NotchShape(topRadius: model.expanded ? 10 : 5,
                           bottomRadius: model.expanded ? 24 : 9)
                    .fill(Color.black)

                content
                    .frame(width: islandWidth - 56)
                    .fixedSize(horizontal: false, vertical: true)
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(key: HeightKey.self, value: proxy.size.height)
                        }
                    )
                    .padding(.top, notch.height + 8)
                    .opacity(model.expanded ? 1 : 0)

                if model.phase == .tools && model.expanded {
                    HStack {
                        Spacer()
                        Button(action: { model.requestClose() }) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 15))
                                .foregroundColor(Color.white.opacity(0.45))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.trailing, 30)
                    .padding(.top, max(6, (notch.height - 16) / 2))
                }
            }
            .frame(width: model.expanded ? islandWidth : notch.width,
                   height: model.expanded ? islandHeight : notch.height,
                   alignment: .top)
        }
        .frame(width: IslandView.canvas.width, height: IslandView.canvas.height, alignment: .top)
        .onPreferenceChange(HeightKey.self) { value in
            DispatchQueue.main.async {
                if abs(model.contentHeight - value) > 0.5 {
                    model.contentHeight = value
                }
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: model.expanded)
        .animation(.spring(response: 0.40, dampingFraction: 0.82), value: model.phase)
        .animation(.spring(response: 0.40, dampingFraction: 0.82), value: model.contentHeight)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .hidden:
            EmptyView()
        case .tools:
            ToolsRow(model: model)
        case .split:
            SplitPanel(model: model)
        case .merge:
            MergePanel(model: model)
        case .images:
            ImagesPanel(model: model)
        case .working:
            WorkingPanel(model: model)
        case .done:
            DonePanel(model: model)
        case .failed:
            FailedPanel(model: model)
        }
    }
}

// MARK: - Small reusable pieces

struct PillButton: View {
    let title: String
    var prominent: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .foregroundColor(prominent ? Color.black : Color.white)
                .background(Capsule().fill(prominent ? Color.white : Color.white.opacity(0.14)))
        }
        .buttonStyle(.plain)
    }
}

struct PanelHeader: View {
    @ObservedObject var model: IslandModel
    let symbol: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Color.white.opacity(0.85))
            Text(model.headerTitle)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Color.white.opacity(0.9))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            Button(action: { model.requestClose() }) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 15))
                    .foregroundColor(Color.white.opacity(0.45))
            }
            .buttonStyle(.plain)
        }
    }
}

struct IslandField: ViewModifier {
    var width: CGFloat

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.center)
            .frame(width: width)
    }
}

extension View {
    func islandField(width: CGFloat = 64) -> some View {
        modifier(IslandField(width: width))
    }
}

private func dimLabel(_ text: String) -> some View {
    Text(text)
        .font(.system(size: 12))
        .foregroundColor(Color.white.opacity(0.75))
}

// MARK: - Tools row (shown when you hover the notch or drag a file to it)

struct ToolsRow: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                ForEach(Tool.allCases) { tool in
                    ToolTile(tool: tool, model: model)
                }
            }
            RecentShelf(model: model)
        }
    }
}

struct ToolTile: View {
    let tool: Tool
    @ObservedObject var model: IslandModel

    private var targeted: Bool {
        return model.targetedTool == tool
    }

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: tool.symbol)
                .font(.system(size: 20, weight: .medium))
                .padding(.bottom, 2)
            Text(tool.title)
                .font(.system(size: 11, weight: .semibold))
            Text(tool.subtitle)
                .font(.system(size: 9.5, weight: .regular))
                .opacity(0.7)
        }
        .foregroundColor(Color.white)
        .frame(maxWidth: .infinity, minHeight: 66)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(targeted ? Color.accentColor : Color.white.opacity(0.10))
        )
        .overlay(
            DropZone(
                onTargeted: { over in
                    if over {
                        model.targetedTool = tool
                    } else if model.targetedTool == tool {
                        model.targetedTool = nil
                    }
                },
                onURLs: { urls in
                    model.handleDrop(urls: urls, tool: tool)
                },
                onClick: {
                    model.toolTapped(tool)
                }
            )
        )
        .scaleEffect(targeted ? 1.07 : 1.0)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: targeted)
    }
}

struct RecentChip: View {
    let url: URL
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: PDFTools.isPDF(url) ? "doc.fill" : "photo")
                .font(.system(size: 11))
            Text(url.lastPathComponent)
                .font(.system(size: 11))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .foregroundColor(Color.white.opacity(isSelected ? 1.0 : 0.8))
        .padding(.horizontal, 10)
        .frame(width: 160, height: 30)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isSelected ? Color.accentColor : Color.white.opacity(0.10))
        )
        .contentShape(Rectangle())
    }
}

struct RecentShelf: View {
    @ObservedObject var model: IslandModel

    private var title: String {
        if model.selected.isEmpty {
            return "Recent downloads: tap a file, then tap a tool"
        }
        return "\(model.selected.count) selected: now tap a tool above"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(Color.white.opacity(0.55))

            if model.recents.isEmpty {
                Text("No PDFs or images found in Downloads. You can still drag any file onto a tool.")
                    .font(.system(size: 11))
                    .foregroundColor(Color.white.opacity(0.45))
                    .frame(height: 30, alignment: .leading)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(model.recents, id: \.self) { url in
                            RecentChip(url: url, isSelected: model.selected.contains(url))
                                .onTapGesture {
                                    model.toggleSelect(url)
                                }
                        }
                    }
                }
                .frame(height: 30)
            }

            if let hint = model.hint {
                Text(hint)
                    .font(.system(size: 11))
                    .foregroundColor(Color.orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Split

struct SplitPanel: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        VStack(spacing: 10) {
            PanelHeader(model: model, symbol: "scissors")

            Picker("", selection: $model.splitMode) {
                ForEach(SplitMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Group {
                switch model.splitMode {
                case .range:
                    HStack(spacing: 8) {
                        dimLabel("From page")
                        TextField("1", text: $model.fromText)
                            .islandField()
                        dimLabel("to page")
                        TextField("last", text: $model.toText)
                            .islandField()
                        Spacer()
                    }
                case .pages:
                    HStack(spacing: 8) {
                        dimLabel("Pages")
                        TextField("e.g. 1-3, 5, 8-10", text: $model.pagesText)
                            .textFieldStyle(.roundedBorder)
                    }
                case .every:
                    HStack(spacing: 8) {
                        dimLabel("Make a new file every")
                        TextField("1", text: $model.everyText)
                            .islandField(width: 54)
                        dimLabel("page(s)")
                        Spacer()
                    }
                }
            }

            if let error = model.inlineError {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundColor(Color.red.opacity(0.9))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack {
                Spacer()
                PillButton(title: "Split") { model.runSplit() }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}

// MARK: - Merge

struct MergePanel: View {
    @ObservedObject var model: IslandModel

    private var visibleRows: Int {
        return min(max(model.files.count, 1), 5)
    }

    var body: some View {
        VStack(spacing: 8) {
            PanelHeader(model: model, symbol: "arrow.triangle.merge")

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(Array(model.files.enumerated()), id: \.element) { item in
                        row(index: item.offset, url: item.element)
                    }
                }
            }
            .frame(height: CGFloat(visibleRows) * 28)

            if let error = model.inlineError {
                Text(error)
                    .font(.system(size: 11))
                    .foregroundColor(Color.red.opacity(0.9))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack {
                Text("Drop more files here to add them")
                    .font(.system(size: 11))
                    .foregroundColor(Color.white.opacity(0.45))
                    .frame(width: 230, height: 26, alignment: .leading)
                    .overlay(
                        DropZone(
                            onTargeted: { _ in },
                            onURLs: { urls in model.appendMerge(urls: urls) },
                            onClick: { }
                        )
                    )
                Spacer()
                PillButton(title: "Merge") { model.runMerge() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .onDrop(of: [UTType.fileURL], isTargeted: nil) { providers in
            model.appendMerge(providers)
            return true
        }
    }

    private func row(index: Int, url: URL) -> some View {
        HStack(spacing: 8) {
            Text("\(index + 1)")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundColor(Color.white.opacity(0.45))
                .frame(width: 16)
            Image(systemName: PDFTools.isPDF(url) ? "doc.fill" : "photo")
                .font(.system(size: 11))
                .foregroundColor(Color.white.opacity(0.7))
            Text(url.lastPathComponent)
                .font(.system(size: 12))
                .foregroundColor(Color.white.opacity(0.9))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            iconButton("chevron.up", enabled: index > 0) { model.move(index, by: -1) }
            iconButton("chevron.down", enabled: index < model.files.count - 1) { model.move(index, by: 1) }
            iconButton("xmark", enabled: true) { model.remove(at: index) }
        }
        .frame(height: 28)
    }

    private func iconButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundColor(Color.white.opacity(enabled ? 0.8 : 0.25))
        .disabled(!enabled)
    }
}

// MARK: - Images -> PDF choice

struct ImagesPanel: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        VStack(spacing: 12) {
            PanelHeader(model: model, symbol: "photo.on.rectangle")

            Picker("", selection: $model.combineImages) {
                Text("One PDF (one image per page)").tag(true)
                Text("A separate PDF for each").tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            HStack {
                Spacer()
                PillButton(title: "Make PDF") { model.runImages() }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}

// MARK: - Progress / results

struct WorkingPanel: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Text(model.message)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(Color.white.opacity(0.9))
                .lineLimit(1)
            Spacer()
        }
        .frame(height: 28)
    }
}

struct DonePanel: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 22))
                .foregroundColor(Color.green)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.message)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Color.white)
                    .lineLimit(2)
                if !model.detail.isEmpty {
                    Text(model.detail)
                        .font(.system(size: 11))
                        .foregroundColor(Color.white.opacity(0.6))
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            PillButton(title: "Show in Finder") { model.revealOutputs() }
            Button(action: { model.requestClose() }) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 15))
                    .foregroundColor(Color.white.opacity(0.45))
            }
            .buttonStyle(.plain)
        }
    }
}

struct FailedPanel: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: model.isInfo ? "info.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 22))
                .foregroundColor(model.isInfo ? Color.blue : Color.orange)
            Text(model.message)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(Color.white.opacity(0.92))
                .lineLimit(3)
            Spacer(minLength: 8)
            Button(action: { model.requestClose() }) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 15))
                    .foregroundColor(Color.white.opacity(0.45))
            }
            .buttonStyle(.plain)
        }
    }
}
