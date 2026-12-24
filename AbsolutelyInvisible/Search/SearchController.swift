import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI

@MainActor
final class SearchController {
    private var panel: SearchPanel?

    func show(_ model: Model, below button: NSStatusBarButton? = nil) {
        if let panel, panel.isVisible {
            panel.orderOut(nil)
            return
        }
        model.refresh()
        let panel = panel ?? SearchPanel()
        self.panel = panel
        panel.present(model, below: button)
    }
}

@MainActor
@Observable
final class SearchSession {
    let model: Model
    private weak var panel: SearchPanel?
    private var index: SearchIndex
    private(set) var results: [SearchIndex.Entry]
    private(set) var selectedID: String?
    @ObservationIgnored private var lastPointer = NSEvent.mouseLocation
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            filter(keeping: nil)
        }
    }

    init(model: Model, panel: SearchPanel) {
        self.model = model
        self.panel = panel
        let index = SearchIndex(items: model.arrangedItems(), sections: model.sections)
        self.index = index
        self.results = index.matches("")
        self.selectedID = results.first?.id
    }

    func refresh() {
        index = SearchIndex(items: model.arrangedItems(), sections: model.sections)
        filter(keeping: selectedID)
    }

    private func filter(keeping id: String?) {
        lastPointer = NSEvent.mouseLocation
        results = index.matches(query)
        selectedID = results.contains { $0.id == id } ? id : results.first?.id
        panel?.fit(count: results.count)
    }

    func hover(_ id: String) {
        // Hover is also delivered when filtering moves a row under a stationary cursor.
        let pointer = NSEvent.mouseLocation
        guard pointer != lastPointer else { return }
        lastPointer = pointer
        if selectedID != id { selectedID = id }
    }

    func move(_ offset: Int) {
        guard let current = results.firstIndex(where: { $0.id == selectedID }) else { return }
        lastPointer = NSEvent.mouseLocation
        selectedID = results[min(max(0, current + offset), results.count - 1)].id
    }

    func submit() {
        guard let selected = results.first(where: { $0.id == selectedID }) else { return }
        open(selected.item)
    }

    func open(_ item: BarItem) {
        guard let panel, panel.isVisible,
              let current = model.items.first(where: { $0.id == item.id }) else { return }
        panel.orderOut(nil)
        model.open(current)
    }
}

@MainActor
final class SearchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    private weak var session: SearchSession?
    private var top: CGFloat = 0
    private var left: CGFloat = 0
    private var capacity = 8
    static let rowHeight: CGFloat = 40
    static let headerHeight: CGFloat = 52
    static let inset: CGFloat = 8
    private static let width: CGFloat = 416

    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        isFloatingPanel = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        hidesOnDeactivate = false
        titleVisibility = .hidden
        acceptsMouseMovedEvents = true
    }

    func present(_ model: Model, below button: NSStatusBarButton?) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        let anchor = button.flatMap { $0.window?.convertToScreen($0.convert($0.bounds, to: nil)) }
        let center = anchor?.midX ?? frame.midX
        left = min(max(center - Self.width / 2, frame.minX + 8), frame.maxX - Self.width - 8).rounded()
        top = anchor.map { min($0.minY, frame.maxY) - 5 } ?? (frame.maxY - frame.height * 0.16).rounded()
        let available = top - frame.minY - Self.headerHeight - Self.inset * 2
        capacity = min(8, max(1, Int(available / Self.rowHeight)))
        let state = SearchSession(model: model, panel: self)
        session = state
        fit(count: state.results.count)
        let host = NSHostingView(rootView: SearchView(session: state))
        host.sizingOptions = []
        contentView = host
        makeKeyAndOrderFront(nil)
        host.layoutSubtreeIfNeeded()
        makeFirstResponder(host.firstTextField)
    }

    func fit(count: Int) {
        let rows = CGFloat(min(capacity, max(1, count)))
        let height = Self.headerHeight + rows * Self.rowHeight + Self.inset
        let rect = NSRect(x: left, y: top - height, width: Self.width, height: height)
        if frame != rect { setFrame(rect, display: true) }
    }

    override func resignKey() {
        super.resignKey()
        if isVisible { orderOut(nil) }
    }

    override func orderOut(_ sender: Any?) {
        super.orderOut(sender)
        contentView = nil
    }

    override func sendEvent(_ event: NSEvent) {
        // The field editor owns candidate navigation and composition until the IME commits.
        if let session, event.type == .keyDown,
           event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]),
           (firstResponder as? NSTextView)?.hasMarkedText() != true {
            switch Int(event.keyCode) {
            case kVK_DownArrow: session.move(1)
            case kVK_UpArrow: session.move(-1)
            case kVK_Escape:
                if session.query.isEmpty { orderOut(nil) } else { session.query = "" }
            default: super.sendEvent(event)
            }
            return
        }
        super.sendEvent(event)
    }
}

private extension NSView {
    var firstTextField: NSTextField? {
        if let field = self as? NSTextField, field.isEditable { return field }
        for view in subviews {
            if let field = view.firstTextField { return field }
        }
        return nil
    }
}
