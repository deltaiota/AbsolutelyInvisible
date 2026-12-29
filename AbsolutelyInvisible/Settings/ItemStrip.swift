import Luminare
import SFSafeSymbols
import SwiftUI

extension SettingsView {
    @ViewBuilder
    func placementHint(_ managed: [BarItem]) -> some View {
        if model.paused {
            Text(settingsText("Management Paused"))
        } else if managed.isEmpty {
            Text(settingsText("Open an app with a menu bar icon to get started."))
        } else if managed.allSatisfy({ $0.sectionID == nil }),
                  let target = model.sections.first(where: { $0.policy == .onDemand && !model.expanded($0) }) {
            let hint = settingsText("Drag an icon to “%@” to hide it. Click our menu bar icon to search.")
            Text(verbatim: String(format: hint, target.name))
        } else if !hasPickedSection, managed.contains(where: {
            $0.sectionID != nil && !model.isSearchOnly($0)
        }) {
            Text(String(localized: "Drag down from the menu bar icon to switch sections"))
        } else if !model.sections.isEmpty {
            Text(settingsText("Drag icons between sections. Drag within a section to arrange this view."))
        }
    }
}
enum IconScrollTarget: Hashable {
    case noMatches
    case always
    case section(UUID)
    case unavailable
}

struct StripFrames: PreferenceKey {
    static let defaultValue: [UUID?: CGRect] = [:]

    static func reduce(value: inout [UUID?: CGRect], nextValue: () -> [UUID?: CGRect]) {
        value.merge(nextValue()) { _, current in current }
    }
}

@MainActor
@Observable
final class StripDrag {
    struct Active {
        let item: BarItem
        let point: CGPoint
    }

    private(set) var active: Active?
    @ObservationIgnored var frames: [UUID?: CGRect] = [:]
    @ObservationIgnored private var cancelled = false
    @ObservationIgnored private var preview: NSPanel?

    private func outsideWindow(_ location: CGPoint) -> Bool {
        SettingsController.shared.windowFrame?.contains(location) == false
    }

    func update(_ item: BarItem, at point: CGPoint, model: Model) {
        guard !cancelled else { return }
        active = Active(item: item, point: point)
        // The settings window clips SwiftUI overlays at its edge. Follow the drag across screens.
        let location = NSEvent.mouseLocation
        if preview == nil {
            let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 32, height: 32),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.ignoresMouseEvents = true
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.draggingWindow)))
            panel.animationBehavior = .none
            panel.contentView = NSHostingView(rootView: StripIcon(icon: model.icon(for: item)))
            preview = panel
        }
        guard let preview else { return }
        preview.alphaValue = item.isInactive ? (outsideWindow(location) ? 0.2 : 0.6) : 1
        preview.setFrameOrigin(CGPoint(x: location.x - 16, y: location.y - 16))
        if !preview.isVisible { preview.orderFrontRegardless() }
    }

    func cancel() {
        guard active != nil else { return }
        reset()
        cancelled = true
    }

    func reset() {
        preview?.orderOut(nil)
        preview = nil
        active = nil
        cancelled = false
    }

    func finish(_ id: String, at point: CGPoint, model: Model) {
        defer { reset() }
        guard let active, active.item.id == id else { return }
        if outsideWindow(NSEvent.mouseLocation) {
            if active.item.isInactive { model.removeInactiveIcon(id) }
            return
        }
        guard let target = frames.first(where: { $0.value.contains(point) }) else { return }
        let items = model.placementItems().filter { $0.manageable && $0.sectionID == target.key }
        let index = StripMetrics.index(at: point, in: target.value, count: items.count)
        model.move(id, to: target.key, before: items.dropFirst(index).first?.id)
    }
}

enum StripMetrics {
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
    @Environment(\.luminareCornerRadii) private var radii
    @State private var frame: CGRect = .zero
    @GestureState private var dragging = false
    @State private var placementID: String?
    var emptyLabel: Label<Text, Image>?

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
                                .updating($dragging) { _, active, _ in active = true }
                                .onChanged { drag.update(item, at: $0.location, model: model) }
                                .onEnded { drag.finish(item.id, at: $0.location, model: model) }
                        )
                } else {
                    cell(item)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: size, alignment: .leading)
        .overlay(alignment: .topLeading) {
            if let emptyLabel {
                HStack(spacing: 8) {
                    emptyLabel.fontWeight(.medium).lineLimit(1)
                    Spacer(minLength: 0)
                    if target {
                        Text(settingsText("Drop icons here")).font(.callout)
                    }
                }
                .padding(.horizontal, 6)
                .frame(height: size)
                .foregroundStyle(target ? Color.accentColor : Color.secondary)
            } else if let insertion {
                let last = insertion == items.count && insertion > 0
                let slot = last ? insertion - 1 : insertion
                Capsule().fill(Color.accentColor)
                    .frame(width: 3, height: 28)
                    .offset(
                        x: CGFloat(slot % columns + (last ? 1 : 0)) * size - 1.5,
                        y: CGFloat(slot / columns) * size + 8
                    )
            }
        }
        .padding(StripMetrics.inset)
        .onChange(of: dragging) { _, current in
            if !current { drag.reset() }
        }
        .background { if target { dropHighlight } }
        .contentShape(Rectangle())
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("board")) } action: { frame = $0 }
        .preference(key: StripFrames.self, value: acceptsDrops ? [sectionID: frame] : [:])
    }

    private var dropHighlight: some View {
        // Account for Luminare’s four-point row inset and one-point section border.
        let shape = UnevenRoundedRectangle(cornerRadii: radii).inset(by: 5)
        return shape.fill(Color.accentColor.opacity(0.12))
            .overlay { shape.strokeBorder(Color.accentColor, lineWidth: 1.5) }
            .padding(-5)
    }

    private func reason(_ item: BarItem) -> String {
        if model.suspended.contains(item.id) { return settingsText("Changed Externally") }
        if model.management == .paused { return settingsText("Management Paused") }
        if model.paused { return model.management.title }
        if item.visible, model.revealing == item.id { return settingsText("Temporarily Visible") }
        guard let section = model.sections.first(where: { $0.id == item.sectionID }) else {
            if !item.visible { return settingsText("Hidden") }
            return model.isPinned(item) ? settingsText("Pinned") : settingsText("Always Visible")
        }
        if !item
            .visible { return section.policy == .searchOnly ? settingsText("Search Only") : settingsText("Hidden")
        }
        if model.presentation.waitingToHide(section) { return settingsText("Waiting to Hide") }
        if model.presentation.isTemporaryExpansion(section) || !model.expanded(section) {
            return settingsText("Temporarily Visible")
        }
        if section.orDisplay, model.presentation.externalConnected { return policyTitle(.externalDisplay) }
        return policyTitle(section.policy)
    }

    private func icon(_ item: BarItem) -> some View {
        StripIcon(icon: model.icon(for: item))
            .frame(width: 42, height: 42)
            .overlay(alignment: .bottomTrailing) {
                if !item.isInactive, model.suspended.contains(item.id) {
                    Image(systemSymbol: .exclamationmarkTriangleFill)
                        .font(.system(size: 10))
                        .foregroundStyle(.yellow)
                        .shadow(color: .black.opacity(0.3), radius: 1)
                }
            }
            .contentShape(Rectangle())
    }

    private func cell(_ item: BarItem) -> some View {
        let hint = item.isInactive ? settingsText("Not Running") : reason(item)
        let matches = item.matchesIcon(query)
        let label = icon(item)
        let canOpen = !item.isInactive && !model.isSearchOnly(item)
        return Group {
            if !canOpen, item.manageable {
                Button { placementID = item.id } label: { label }
                    .buttonStyle(.luminareIcon)
                    .popover(isPresented: Binding(
                        get: { placementID == item.id }, set: { if !$0 { placementID = nil } }
                    )) {
                        ScrollView {
                            VStack { placementActions(item) }
                                .buttonStyle(.luminare)
                                .padding(8)
                        }
                        .frame(width: 250, height: min(320, CGFloat(model.sections.count + 1) * 44))
                    }
            } else {
                Button { model.open(item) } label: { label }
                    .buttonStyle(.luminareIcon)
                    .disabled(!canOpen)
            }
        }
        .frame(width: StripMetrics.cell, height: StripMetrics.cell)
        .id(item.id)
        .opacity(item.isInactive ? 0.45 : 1)
        .opacity(matches ? 1 : 0.25)
        .accessibilityLabel(item.name)
        .accessibilityHint(hint)
        .help("\(item.name) — \(hint)")
        .contextMenu {
            if canOpen {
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
        if item.isInactive {
            Button(settingsText("Remove from List")) {
                placementID = nil
                model.removeInactiveIcon(item.id)
            }
        }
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

struct SectionDropTarget: ViewModifier {
    let model: Model
    let id: UUID
    @State private var height: CGFloat = 0
    @State private var below: Bool?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .overlay(alignment: below == true ? .bottom : .top) {
                if below != nil { Capsule().fill(Color.accentColor).frame(height: 2).allowsHitTesting(false) }
            }
            .dropDestination(for: String.self) { values, session in
                guard session.localSession != nil, let value = values.first, let source = UUID(uuidString: value),
                      source != id, let index = model.sections.firstIndex(where: { $0.id == id }) else { return }
                let anchor = session.location.y > height / 2 ? model.sections.dropFirst(index + 1).first?.id : id
                model.reorderSection(source, before: anchor)
            }
            .onDropSessionUpdated { session in
                switch session.phase {
                case .entering, .active: below = session.localSession == nil ? nil : session.location.y > height / 2
                default: below = nil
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
