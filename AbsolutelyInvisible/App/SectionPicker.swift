import AppKit
import Carbon.HIToolbox
import Defaults
import SwiftUI

@MainActor
final class SectionPicker {
    private var tracking: Task<Void, Never>?
    private var panel: PickerPanel?

    init() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.activeSpaceDidChangeNotification] {
            center.addObserver(self, selector: #selector(cancel), name: name, object: nil)
        }
    }

    @objc func cancel() {
        tracking?.cancel()
        finish()
    }

    private func finish() {
        tracking = nil
        panel?.orderOut(nil)
        panel = nil
    }

    func begin(button: NSStatusBarButton, model: Model, click: @escaping () -> Void) {
        cancel()
        guard let window = button.window else { return }
        let pointer = NSEvent.mouseLocation
        let pointedScreen = NSScreen.screens.first(where: { $0.frame.contains(pointer) })
        guard let screen = pointedScreen ?? window.screen else { return }
        var anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        if window.screen != screen {
            anchor.origin = CGPoint(x: pointer.x - anchor.width / 2, y: screen.frame.maxY - anchor.height)
        }
        let visible = screen.visibleFrame
        tracking = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            await follow(anchor: anchor, screen: visible, model: model, click: click)
        }
    }

    private func makePanel(_ model: Model, anchor: CGRect, screen: CGRect) -> PickerPanel? {
        let groups = model.menuGroups().compactMap(\.section)
        guard !model.paused, !groups.isEmpty else { return nil }
        return PickerPanel(
            groups: groups,
            expanded: Set(groups.filter(model.expanded).map(\.id)),
            anchor: anchor,
            screen: screen
        )
    }

    private func commit(_ id: UUID?, model: Model) {
        guard let id, let group = model.menuGroups().first(where: { $0.section?.id == id }),
              let section = group.section else { return }
        model.toggle(section)
        if !Defaults[.hasPickedSection] { Defaults[.hasPickedSection] = true }
    }

    /// MenuBarAgent may consume the mouse-up. Sample only for the duration of this press.
    private func follow(anchor: CGRect, screen: CGRect, model: Model, click: () -> Void) async {
        defer { if !Task.isCancelled { finish() } }
        while !Task.isCancelled {
            if NSEvent.modifierFlags.contains(.command) { return }
            let point = NSEvent.mouseLocation
            let released = NSEvent.pressedMouseButtons & 1 == 0
            if panel == nil, point.y < anchor.minY {
                guard model.authorized,
                      let picker = makePanel(model, anchor: anchor, screen: screen) else { return }
                panel = picker
                picker.present(unlessReleased: released)
            }
            if let panel {
                guard model.authorized, !panel.cancelled else { return }
                let id = panel.track(point)
                if released {
                    panel.orderOut(nil)
                    commit(id, model: model)
                    return
                }
            } else if released {
                if anchor.contains(point) { click() }
                return
            }
            try? await Task.sleep(for: .milliseconds(8))
        }
    }
}

private final class PickerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    private(set) var cancelled = false
    private let geometry: SectionPickerLayout
    private let groups: [BarSection]
    private let selection = PickerSelection()
    private var lastPoint: CGPoint?

    private var paging = SectionPickerLayout.Paging()
    private let start = ContinuousClock.now

    init?(groups: [BarSection], expanded: Set<UUID>, anchor: CGRect, screen: CGRect) {
        self.groups = groups
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let widths = groups.map { ($0.name as NSString).size(withAttributes: [.font: font]).width }
        self.geometry = SectionPickerLayout(anchor: anchor, screen: screen, labelWidths: widths)
        guard !geometry.frame.isEmpty else { return nil }
        super.init(
            contentRect: geometry.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        backgroundColor = .clear
        isOpaque = false
        ignoresMouseEvents = true
        let host = NSHostingView(rootView: PickerStrip(
            groups: groups,
            expanded: expanded,
            geometry: geometry,
            selection: selection
        ))
        host.sizingOptions = []
        contentView = host
        setFrame(geometry.frame, display: false)
    }

    func present(unlessReleased released: Bool) {
        if !released { makeKeyAndOrderFront(nil) }
    }

    func track(_ point: CGPoint) -> UUID? {
        if geometry.pageCount > 1 {
            let step = geometry.pageStep(at: point, page: paging.page)
            if paging.advance(step, at: start.duration(to: .now)) { selection.page = paging.page }
        }
        if lastPoint != point {
            lastPoint = point
            let next = geometry.target(at: point, active: selection.hit, page: paging.page)
            if next != selection.hit { selection.hit = next }
        }
        return selection.hit.map { groups[$0.index].id }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == kVK_Escape { cancelOperation(nil) } else { super.keyDown(with: event) }
    }

    override func cancelOperation(_: Any?) {
        cancelled = true
        orderOut(nil)
    }

    override func resignKey() {
        super.resignKey()
        cancelled = true
    }
}

@Observable
private final class PickerSelection {
    var hit: SectionPickerLayout.Hit?
    var page = 0
}

struct MenuSelectionHighlight: View {
    var cornerRadius: CGFloat = 9
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var fill: Color {
        if reduceTransparency { return Color(nsColor: .unemphasizedSelectedContentBackgroundColor) }
        let opacity = scheme == .dark ? 0.13 : 0.08
        return Color.primary.opacity(contrast == .increased ? 0.22 : opacity)
    }

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(fill)
            .transition(.opacity)
    }
}

private struct PickerStrip: View {
    typealias Metrics = SectionPickerLayout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let groups: [BarSection]
    let expanded: Set<UUID>
    let geometry: Metrics
    let selection: PickerSelection

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.pitch - Metrics.rowHeight) {
            ForEach(geometry.visibleRange(page: selection.page), id: \.self) { row in
                strip(row)
            }
        }
        .frame(width: geometry.frame.width, height: geometry.frame.height, alignment: .topLeading)
        .overlay(alignment: .bottom) {
            if geometry.pageCount > 1 { pager }
        }
        .environment(\.layoutDirection, .leftToRight)
        .animation(reduceMotion ? nil : .snappy(duration: 0.14), value: selection.hit)
    }

    private var pager: some View {
        HStack(spacing: 0) {
            Image(systemName: "chevron.left")
                .frame(width: Metrics.arrowWidth)
                .opacity(selection.page == 0 ? 0.3 : 1)
            Text(verbatim: "\(selection.page + 1)/\(geometry.pageCount)")
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity)
            Image(systemName: "chevron.right")
                .frame(width: Metrics.arrowWidth)
                .opacity(selection.page + 1 == geometry.pageCount ? 0.3 : 1)
        }
        .font(.system(size: 12, weight: .medium))
        .frame(width: Metrics.pagerWidth, height: Metrics.pagerHeight)
        .glassEffect(.regular, in: .capsule)
    }

    private func strip(_ row: Int) -> some View {
        let indices = geometry.indices(in: row)
        let hit = selection.hit.flatMap { indices.contains($0.index) ? $0 : nil }
        return HStack(spacing: 0) {
            ForEach(indices, id: \.self) { index in
                cell(index, active: hit?.index == index)
            }
        }
        .background(alignment: .leading) {
            if let hit {
                MenuSelectionHighlight(cornerRadius: Metrics.height / 2)
                    .frame(width: Metrics.cell + geometry.extra[hit.index], height: Metrics.height)
                    .offset(x: CGFloat(hit.index - indices.lowerBound) * Metrics.cell)
            }
        }
        .padding(Metrics.inset)
        .glassEffect(.regular, in: .capsule)
        .offset(x: hit?.stripX ?? geometry.restingX(in: row))
    }

    private func cell(_ index: Int, active: Bool) -> some View {
        let section = groups[index]
        return HStack(spacing: 6) {
            Image(systemName: section.symbol).font(.system(size: 16, weight: .medium)).frame(width: 22)
            if active {
                Text(section.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .frame(width: Metrics.cell + (active ? geometry.extra[index] : 0), height: Metrics.height)
        .overlay(alignment: .bottom) {
            if expanded.contains(section.id) { Circle().frame(width: 4, height: 4).padding(.bottom, 3) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(section.name)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
