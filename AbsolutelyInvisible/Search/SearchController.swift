import AppKit
import Carbon.HIToolbox
import Observation
import QuartzCore
import SwiftUI

@MainActor
final class SearchController {
    fileprivate var panel: SearchPanel?
    private let index = SearchIndex()
    private var notice: NSPanel?
    private var dismissal: Task<Void, Never>?
    private var request = 0
    private var noticeFrame = NSRect.zero

    func show(_ model: Model, below button: NSStatusBarButton? = nil) {
        if let panel {
            panel.orderOut(nil)
            return
        }
        request += 1
        clearNotice()
        model.cancelMenuInteraction()
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
        else { return }
        let panel = SearchPanel(controller: self, index: index)
        self.panel = panel
        model.beginInspecting()
        panel.present(model, below: button, in: screen.visibleFrame)
    }

    fileprivate func activate(_ item: BarItem, action: Model.MenuAction, session: SearchSession, frame: NSRect) {
        noticeFrame = NSRect(x: frame.minX, y: frame.maxY - 60, width: frame.width, height: 60)
        let current = request
        let origin = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let query = session.query
        let model = session.model
        if action == .open {
            dismissal = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(320))
                guard !Task.isCancelled else { return }
                self?.showNotice(String(localized: "Opening \(item.name)…"))
            }
        }
        session.model
            .open(item, action: action, fromSearch: true, context: session.context) { [weak self] result in
                guard let self, current == request else { return }
                clearNotice()
                switch result {
                case .opened: break
                case let .manual(message):
                    if let message { showNotice(message) }
                case let .failed(message):
                    guard origin == NSWorkspace.shared.frontmostApplication?.processIdentifier,
                          let screen = NSScreen.screens.first(where: { $0.frame.contains(frame.origin) })
                    else { return }
                    let retry = SearchPanel(controller: self, index: index)
                    panel = retry
                    model.beginInspecting()
                    retry.restore(model, frame: frame, screen: screen) {
                        $0.restore(query: query, item: item, message: message)
                    }
                }
            }
    }

    private func clearNotice() {
        dismissal?.cancel()
        dismissal = nil
        notice?.close()
        notice = nil
    }

    private func showNotice(_ message: String) {
        let panel = NSPanel(
            contentRect: noticeFrame,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.contentView = NSHostingView(
            rootView: Text(message).lineLimit(2).padding(12)
                .glassEffect(.regular, in: .rect(cornerRadius: 14))
        )
        panel.orderFrontRegardless()
        notice = panel
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { self?.clearNotice() }
        }
    }
}

@MainActor
@Observable
final class SearchSession {
    let model: Model
    private weak var panel: SearchPanel?
    private let index: SearchIndex
    fileprivate let context: String?
    private let scores: [String: Double]
    private(set) var results: [SearchIndex.Entry]
    private(set) var selectedID: String?
    @ObservationIgnored private var lastPointer = NSEvent.mouseLocation
    var blurRadius: CGFloat = 0
    var failure: String?

    func restore(query: String, item: BarItem, message: String) {
        self.query = query
        selectedID = results.first { $0.id == item.id && $0.item.processIdentifier == item.processIdentifier }?.id
        failure = message
    }

    var query = "" {
        didSet {
            guard query != oldValue else { return }
            failure = nil
            filter()
        }
    }

    init(model: Model, panel: SearchPanel) {
        self.model = model
        self.panel = panel
        let index = panel.index
        self.context = model.searchContext()
        self.scores = model.usage.scores(context: context, prioritizeRecent: true)
        index.update(items: model.arrangedItems(), sections: model.sections, scores: scores)
        self.index = index
        self.results = index.matches("")
        self.selectedID = results.first?.id
    }

    func refresh() {
        guard panel?.isVisible == true, panel?.ignoresMouseEvents == false else { return }
        index.update(items: model.arrangedItems(), sections: model.sections, scores: scores)
        filter(refreshing: true)
    }

    private func filter(refreshing: Bool = false) {
        lastPointer = NSEvent.mouseLocation
        let matches = index.matches(query)
        selectedID = refreshing ? SearchIndex.refreshedSelection(selectedID, from: results, to: matches) : matches
            .first?.id
        results = matches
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
        lastPointer = NSEvent.mouseLocation
        guard let current = results.firstIndex(where: { $0.id == selectedID }) else {
            selectedID = offset < 0 ? results.last?.id : results.first?.id
            return
        }
        let target = (current + offset + results.count) % results.count
        selectedID = results[target].id
    }

    var modifiers: NSEvent.ModifierFlags = []

    func submit(_ action: Model.MenuAction = .open) {
        guard let selected = results.first(where: { $0.id == selectedID }) else { return }
        open(selected.item, action: action)
    }

    func open(_ item: BarItem, action: Model.MenuAction = .open) {
        guard let panel, panel.isVisible,
              let current = model.items.first(where: { $0.id == item.id }),
              current.processIdentifier == item.processIdentifier,
              action == .open || (!model.paused && model.authorized && current.manageable),
              !model.isSearchOnly(current) || (action != .pin && !query.isEmpty) else { return }
        panel.orderOut(nil)
        panel.controller?.activate(current, action: action, session: self, frame: panel.searchFrame)
    }
}

@MainActor
final class SearchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    fileprivate weak var controller: SearchController?
    let index: SearchIndex
    private var session: SearchSession?
    private var top: CGFloat = 0
    private var left: CGFloat = 0
    private var capacity = 8
    static let rowHeight: CGFloat = 42
    static let headerHeight: CGFloat = 56
    static let inset: CGFloat = 7
    private static let width: CGFloat = 480
    private static let blurRadius: CGFloat = 5
    // Keep the glass blur inside the backing surface without changing the visible anchor.
    static let bleed = blurRadius * 3
    fileprivate var searchFrame: NSRect { frame.insetBy(dx: Self.bleed, dy: Self.bleed) }

    init(controller: SearchController, index: SearchIndex) {
        self.controller = controller
        self.index = index
        super.init(
            contentRect: .zero,
            styleMask: [.nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        animationBehavior = .none
        isFloatingPanel = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        hidesOnDeactivate = false
        titleVisibility = .hidden
        acceptsMouseMovedEvents = true
    }

    func present(_ model: Model, below button: NSStatusBarButton?, in frame: CGRect) {
        let anchor = button.flatMap { button -> CGRect? in
            guard let window = button.window, window.screen?.visibleFrame == frame else { return nil }
            return window.convertToScreen(button.convert(button.bounds, to: nil))
        }
        let center = anchor?.midX ?? frame.midX
        left = min(max(center - Self.width / 2, frame.minX + 8), frame.maxX - Self.width - 8).rounded()
        top = anchor.map { min($0.minY, frame.maxY) - 5 } ?? (frame.maxY - frame.height * 0.16).rounded()
        display(model, in: frame)
    }

    func restore(_ model: Model, frame: CGRect, screen: NSScreen, configure: (SearchSession) -> Void) {
        left = frame.minX
        top = frame.maxY
        display(model, in: screen.visibleFrame, configure: configure)
    }

    private func display(_ model: Model, in frame: CGRect, configure: (SearchSession) -> Void = { _ in }) {
        let available = top - frame.minY - Self.headerHeight - Self.inset * 2
        capacity = min(8, max(1, Int(available / Self.rowHeight)))
        let state = SearchSession(model: model, panel: self)
        session = state
        configure(state)
        fit(count: state.results.count)
        let animated = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if animated {
            alphaValue = 0
            state.blurRadius = Self.blurRadius
        }
        let host = NSHostingView(rootView: SearchView(session: state))
        host.sizingOptions = []
        contentView = host
        makeKeyAndOrderFront(nil)
        host.layoutSubtreeIfNeeded()
        makeFirstResponder(host.firstTextField)
        if animated { transition(state, showing: true) }
    }

    private func transition(_ state: SearchSession, showing: Bool) {
        let duration = showing ? 0.16 : 0.12
        withAnimation(showing ? .easeOut(duration: duration) : .easeIn(duration: duration)) {
            state.blurRadius = showing ? 0 : Self.blurRadius
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: showing ? .easeInEaseOut : .easeOut)
            animator().alphaValue = showing ? 1 : 0
        } completionHandler: { [self] in
            if !showing { finishDismissal() }
        }
    }

    func fit(count: Int) {
        let rows = CGFloat(min(capacity, max(1, count)))
        let height = Self.headerHeight + rows * Self.rowHeight + Self.inset + (session?.failure == nil ? 0 : 24)
        let rect = NSRect(x: left, y: top - height, width: Self.width, height: height)
        if searchFrame != rect {
            setFrame(rect.insetBy(dx: -Self.bleed, dy: -Self.bleed), display: true)
        }
    }

    override func resignKey() {
        super.resignKey()
        if session != nil { orderOut(nil) }
    }

    override func orderOut(_ sender: Any?) {
        guard let session else { super.orderOut(sender); return }
        self.session = nil
        controller?.panel = nil
        index.releaseResults()
        session.model.endInspecting()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, isVisible else {
            finishDismissal()
            return
        }
        ignoresMouseEvents = true
        if isKeyWindow { resignKey() }
        transition(session, showing: false)
    }

    private func finishDismissal() {
        super.orderOut(nil)
        contentView = nil
    }

    private func handleReturn(_ event: NSEvent, modifiers: NSEvent.ModifierFlags, session: SearchSession) {
        switch modifiers {
        case []: session.submit()
        case .option: session.submit(.reveal)
        case .command: session.submit(.pin)
        default: super.sendEvent(event)
        }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .flagsChanged {
            session?.modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        }
        // The field editor owns candidate navigation and composition until the IME commits.
        if let session, event.type == .keyDown,
           (firstResponder as? NSTextView)?.hasMarkedText() != true {
            let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if [kVK_Return, kVK_ANSI_KeypadEnter].contains(Int(event.keyCode)) {
                handleReturn(event, modifiers: modifiers, session: session)
                return
            }
            guard modifiers.isEmpty else { super.sendEvent(event); return }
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
