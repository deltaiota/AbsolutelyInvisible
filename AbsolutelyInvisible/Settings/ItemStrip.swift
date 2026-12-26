import Luminare
import SFSafeSymbols
import SwiftUI

@MainActor
@Observable
final class StripDrag {
    struct Active {
        let item: BarItem
        let point: CGPoint
    }

    var active: Active?
    @ObservationIgnored var frames: [UUID?: CGRect] = [:]

    func finish(_ id: String, at point: CGPoint, model: Model) {
        defer { active = nil }
        guard active?.item.id == id,
              let target = frames.first(where: { $0.value.contains(point) }) else { return }
        let items = model.arrangedItems().filter { $0.manageable && $0.sectionID == target.key }
        let index = StripMetrics.index(at: point, in: target.value, count: items.count)
        model.move(id, to: target.key, before: items.dropFirst(index).first?.id)
    }
}

private enum StripMetrics {
    static let cell: CGFloat = 44
    static let inset: CGFloat = 8

    static func columns(in frame: CGRect) -> Int { max(1, Int((frame.width - inset * 2) / cell)) }

    static func index(at point: CGPoint, in frame: CGRect, count: Int) -> Int {
        let columns = columns(in: frame)
        let row = max(0, Int((point.y - frame.minY - inset) / cell))
        let column = min(columns, max(0, Int(((point.x - frame.minX - inset) / cell).rounded())))
        return min(count, row * columns + column)
    }
}

extension BarItem {
    func matchesIcon(_ query: String) -> Bool {
        query.isEmpty || name.localizedStandardContains(query) || id.localizedStandardContains(query)
    }
}

struct ItemStrip: View {
    let model: Model
    let sectionID: UUID?
    let items: [BarItem]
    let query: String
    var acceptsDrops = true

    @Environment(StripDrag.self) private var drag
    @State private var frame: CGRect = .zero
    @State private var hovered: String?

    private var insertion: Int? {
        guard acceptsDrops, let point = drag.active?.point, frame.contains(point) else { return nil }
        return StripMetrics.index(at: point, in: frame, count: items.count)
    }

    var body: some View {
        let size = StripMetrics.cell
        let columns = StripMetrics.columns(in: frame)
        let target = insertion != nil
        let grid = Array(repeating: GridItem(.fixed(size), spacing: 0), count: columns)
        LazyVGrid(columns: grid, alignment: .leading, spacing: 0) {
            ForEach(items) { item in
                if acceptsDrops {
                    cell(item)
                        .opacity(drag.active?.item.id == item.id ? 0.25 : 1)
                        .highPriorityGesture(
                            DragGesture(minimumDistance: 4, coordinateSpace: .named("board"))
                                .onChanged { drag.active = .init(item: item, point: $0.location) }
                                .onEnded { drag.finish(item.id, at: $0.location, model: model) }
                        )
                } else {
                    cell(item)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: size, alignment: .leading)
        .overlay(alignment: .topLeading) {
            if let insertion {
                let last = insertion == items.count && insertion > 0
                let slot = last ? insertion - 1 : insertion
                Capsule().fill(Color.accentColor)
                    .frame(width: 3, height: 28)
                    .offset(
                        x: CGFloat(slot % columns + (last ? 1 : 0)) * size - 1.5,
                        y: CGFloat(slot / columns) * size + 8
                    )
            } else if items.isEmpty, drag.active != nil, acceptsDrops {
                Text(settingsText("Drop icons here"))
                    .font(.callout)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, minHeight: size)
            }
        }
        .padding(StripMetrics.inset)
        .background(target ? Color.accentColor.opacity(0.12) : .clear)
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: target ? 1.5 : 0)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("board")) } action: { rect in
            frame = rect
            if acceptsDrops { drag.frames[sectionID] = rect }
        }
        .onDisappear { if acceptsDrops { drag.frames[sectionID] = nil } }
    }

    private func cell(_ item: BarItem) -> some View {
        let matches = item.matchesIcon(query)
        let suspended = model.suspended.contains(item.id)
        let searchOnly = model.isSearchOnly(item)
        let label = StripIcon(icon: model.icon(for: item))
            .frame(width: 42, height: 42)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(hovered == item.id ? Color.primary.opacity(0.08) : .clear)
            }
            .overlay(alignment: .bottomTrailing) {
                if suspended {
                    Image(systemSymbol: .exclamationmarkTriangleFill)
                        .font(.system(size: 10))
                        .foregroundStyle(.yellow)
                        .shadow(color: .black.opacity(0.3), radius: 1)
                }
            }
            .contentShape(Rectangle())
        return Group {
            if searchOnly, item.manageable {
                Menu { placementActions(item) } label: { label }
                    .menuStyle(.button)
                    .buttonStyle(.luminareIcon)
                    .menuIndicator(.hidden)
            } else {
                Button { model.open(item) } label: { label }
                    .buttonStyle(.luminareIcon)
                    .disabled(searchOnly)
            }
        }
        .frame(width: StripMetrics.cell, height: StripMetrics.cell)
        .id(item.id)
        .opacity(matches ? 1 : 0.25)
        .onHover { inside in hovered = inside ? item.id : nil }
        .accessibilityLabel(item.name)
        .accessibilityHint(suspended ? settingsText("Changed Externally") : "")
        .help(suspended ? "\(item.name) — \(settingsText("Changed Externally"))" : item.name)
        .contextMenu {
            if !searchOnly {
                Button(settingsText("Open Menu")) { model.open(item) }
                if item.manageable { Divider() }
            }
            if item.manageable { placementActions(item) }
        }
        .accessibilityActions {
            if item.manageable { placementActions(item) }
        }
    }

    @ViewBuilder private func placementActions(_ item: BarItem) -> some View {
        if !model.usesRules(item) {
            Button(settingsText("Use Automatic Placement")) { model.automate(item) }
        }
        if sectionID != nil {
            Button(settingsText("Always Visible")) { model.move(item.id, to: nil) }
        }
        ForEach(model.sections.filter { $0.id != sectionID }) { section in
            Button(String(format: settingsText("Move to %@"), section.name)) {
                model.move(item.id, to: section.id)
            }
        }
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            if index > 0 {
                Button(settingsText("Move Left")) {
                    model.move(item.id, to: sectionID, before: items[index - 1].id)
                }
            }
            if index + 1 < items.count {
                Button(settingsText("Move Right")) {
                    model.move(item.id, to: sectionID, before: items.dropFirst(index + 2).first?.id)
                }
            }
        }
    }
}

struct StripIcon: View {
    let icon: NSImage?

    var body: some View {
        if let icon {
            Image(nsImage: icon).resizable().scaledToFit().frame(width: 32, height: 32)
        } else {
            Image(systemSymbol: .appDashed).font(.title)
        }
    }
}
