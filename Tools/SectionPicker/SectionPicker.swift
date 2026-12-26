import AppKit
import SwiftUI

@main
@MainActor
final class SectionPicker: NSObject, NSApplicationDelegate {
    private let trigger = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let panel = PickerPanel()
    private var presentation = Presentation()
    private var icons: [UUID: [NSStatusItem]] = [:]
    private let groups = [
        BarSection(name: "通知", symbol: "bell", policy: .whenAppearing),
        BarSection(name: "更多", symbol: "square.grid.2x2"),
        BarSection(name: "开发", symbol: "chevron.left.forwardslash.chevron.right")
    ]

    static func main() {
        let app = NSApplication.shared
        let delegate = SectionPicker()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_: Notification) {
        guard let button = trigger.button else { return }
        button.image = NSImage(systemSymbolName: "eye.slash.circle.fill", accessibilityDescription: "分区选择")
        button.toolTip = "下拖选择分区，右键退出原型"
        button.target = self
        button.action = #selector(activate)
        button.sendAction(on: [.leftMouseDown, .rightMouseUp])
        panel.choose = { [weak self] group in self?.toggle(group) }
    }

    @objc private func activate() {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags
            .contains(.control) == true {
            panel.orderOut(nil)
            let menu = NSMenu()
            menu.addItem(withTitle: "退出分区原型", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            if let button = trigger.button {
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY), in: button)
            }
        } else if let button = trigger.button, let window = button.window {
            let origin = window.convertToScreen(button.convert(button.bounds, to: nil))
            Task { await followDrag(from: origin) }
        }
    }

    private func show(dragging: Bool = false) {
        guard let button = trigger.button, let window = button.window else { return }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
            ?? window.screen else { return }
        panel.present(
            dragging: dragging,
            groups,
            expanded: groups.filter(presentation.expanded).map(\.id),
            anchor: anchor,
            screen: screen.visibleFrame
        )
    }

    private func toggle(_ group: BarSection) {
        presentation.toggle(group, members: [])
        if let existing = icons.removeValue(forKey: group.id) {
            for item in existing { NSStatusBar.system.removeStatusItem(item) }
            return
        }
        // These are the prototype's own status items; never change Control Center preferences.
        let symbols: [String] = switch group.id {
        case groups[0].id: ["envelope.badge", "bubble.left"]
        case groups[1].id: ["clock.arrow.circlepath", "paperclip"]
        default: ["terminal", "shippingbox"]
        }
        icons[group.id] = symbols.map { name in
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: group.name)
            item.button?.toolTip = "收起“\(group.name)”"
            item.button?.target = self
            item.button?.action = #selector(collapse(_:))
            return item
        }
    }

    @objc private func collapse(_ sender: NSStatusBarButton) {
        if let group = groups.first(where: { icons[$0.id]?.contains(where: { $0.button === sender }) == true }) {
            toggle(group)
        }
    }
}

private extension SectionPicker {
    /// MenuBarAgent owns the drag and doesn't reliably forward its mouse-up to our window.
    func followDrag(from origin: CGRect) async {
        var dragging = false
        while true {
            let point = NSEvent.mouseLocation
            let released = NSEvent.pressedMouseButtons & 1 == 0
            if !dragging, point.y < origin.minY {
                dragging = true
                show(dragging: true)
            }
            if dragging {
                panel.track(point, release: released)
            } else if released, origin.contains(point) {
                show()
            }
            if released { return }
            try? await Task.sleep(for: .milliseconds(8))
        }
    }
}

private final class PickerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    var choose: ((BarSection) -> Void)?
    private let selection = Selection()
    private var groups: [BarSection] = []

    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        acceptsMouseMovedEvents = true
    }

    func present(dragging: Bool, _ groups: [BarSection], expanded: [UUID], anchor: CGRect, screen: CGRect) {
        self.groups = groups
        selection.active = nil
        let width = PickerStrip.cell * CGFloat(groups.count) + 2 * PickerStrip.inset + PickerStrip.extra
        let height = PickerStrip.height + 2 * PickerStrip.inset
        let left = min(max(anchor.midX - width / 2, screen.minX + 6), screen.maxX - width - 6)
        let top = min(anchor.minY, screen.maxY) - 5
        setFrame(CGRect(x: left.rounded(), y: top - height, width: width, height: height), display: false)
        contentView = NSHostingView(rootView: PickerStrip(
            groups: groups,
            expanded: expanded,
            selection: selection
        ) { [weak self] group in
            self?.finish(group)
        })
        if dragging {
            orderFrontRegardless()
        } else {
            makeKeyAndOrderFront(nil)
        }
    }

    func track(_ point: CGPoint, release: Bool) {
        guard isVisible else { return }
        let area = frame.insetBy(dx: PickerStrip.inset, dy: PickerStrip.inset)
        var left = area.minX + (selection.active == nil ? PickerStrip.extra / 2 : 0)
        let group = groups.first { group in
            let width = PickerStrip.cell + (selection.active == group.id ? PickerStrip.extra : 0)
            defer { left += width }
            return CGRect(x: left, y: area.minY, width: width, height: area.height).contains(point)
        }
        selection.active = group?.id
        if release { finish(group) }
    }

    private func finish(_ group: BarSection?) {
        orderOut(nil)
        if let group { choose?(group) }
    }

    override func cancelOperation(_: Any?) { orderOut(nil) }

    override func resignKey() {
        super.resignKey()
        orderOut(nil)
    }
}

@Observable
private final class Selection {
    var active: UUID?
}

private struct PickerStrip: View {
    static let cell: CGFloat = 48
    static let extra: CGFloat = 32
    static let height: CGFloat = 36
    static let inset: CGFloat = 4
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let groups: [BarSection]
    let expanded: [UUID]
    let selection: Selection
    let choose: (BarSection) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(groups) { group in
                let active = selection.active == group.id
                let visible = expanded.contains(group.id)
                Button { choose(group) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: group.symbol).font(.system(size: 16, weight: .medium))
                        if active {
                            Text(group.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        }
                    }
                    .frame(width: Self.cell + (active ? Self.extra : 0), height: Self.height)
                    .overlay(alignment: .bottom) {
                        if visible { Circle().frame(width: 4, height: 4).padding(.bottom, 3) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(group.name)
                .accessibilityValue(visible ? "已展开" : "已收起")
                .onHover { inside in
                    if inside {
                        selection.active = group.id
                    } else if selection.active == group.id {
                        selection.active = nil
                    }
                }
            }
        }
        .background(alignment: .leading) {
            if let index = groups.firstIndex(where: { $0.id == selection.active }) {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 0.75))
                    .frame(width: Self.cell + Self.extra, height: Self.height)
                    .offset(x: CGFloat(index) * Self.cell)
                    .allowsHitTesting(false)
            }
        }
        .padding(Self.inset)
        .glassEffect(.regular, in: .capsule)
        .animation(reduceMotion ? nil : .snappy(duration: 0.14), value: selection.active)
        .frame(maxWidth: .infinity)
    }
}
