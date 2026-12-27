import Defaults
import Luminare
import SFSafeSymbols
import SwiftUI
import TranslateKit

func settingsText(_ key: String.LocalizationValue) -> String {
    String(localized: key, table: "InvisibleSettings")
}

struct SettingsView: View {
    let model: Model
    @Environment(\.luminareTitleBarHeight) private var titleBarHeight
    @Environment(\.luminareAnimation) private var animation
    @Default(.showSettingsInspector) private var prefersInspector
    @Default(.hasPickedSection) private var hasPickedSection
    private var canInspect: Bool { model.state != .preparing && !model.needsAccess }
    private var showsInspector: Bool { tab == .sections && canInspect && prefersInspector }
    @State private var tab: SettingsTab

    init(model: Model) {
        self.model = model
        _tab = State(initialValue: model.authorized ? .sections : .general)
    }

    @State private var query = ""
    @State private var editor: BarSection?
    @State private var removing: BarSection?
    @State private var folded: Set<UUID> = []
    @State private var editingName: UUID?
    @State private var nameDraft = ""
    @FocusState private var focusedName: UUID?
    @State private var renameFrame = CGRect.zero

    @State private var drag = StripDrag()
    @State private var iconViewport: CGRect = .zero
    @State private var lastAutoScroll = Date.distantPast

    var body: some View {
        LuminareDividedStack {
            LuminareSidebar {
                LuminareSidebarSection(selection: $tab, items: [.sections, .general])
                LuminareSidebarSection(settingsText("Application"), selection: $tab, items: [.about])
            }
            .frame(width: 230)
            .padding(.top, titleBarHeight)
            .luminareBackground()

            LuminarePane {
                switch tab {
                case .sections: sections
                case .general: GeneralSettings(model: model)
                case .about: AboutSettingsView()
                }
            } header: {
                HStack(spacing: 10) {
                    tab.icon
                    Text(tab.title).font(.title2.weight(.semibold))
                    Spacer()
                    if tab == .sections, !canInspect {
                        newSectionButton.buttonStyle(.luminareToolbar)
                    } else if tab == .sections {
                        LuminareToolbarButtonGroup {
                            newSectionButton
                            if canInspect { inspectorButton }
                        }
                    }
                }
                .padding(.trailing, 8)
            }
            .frame(width: 390)

            if showsInspector {
                LuminarePane {
                    icons
                } header: {
                    HStack {
                        Text(settingsText("Menu Bar Icons")).font(.title2.weight(.semibold))
                        Spacer()
                        LuminareSearchField(settingsText("Find an icon…"), text: $query)
                            .frame(width: 210)
                        LuminareToolbarButtonGroup {
                            headerButton(.arrowUturnBackward, settingsText("Undo Move")) { model.undoMove() }
                                .keyboardShortcut("z", modifiers: .command)
                                .disabled(!model.canUndoMove)
                            headerButton(.arrowClockwise, settingsText("Refresh")) { model.refresh() }
                        }
                    }
                    .padding(.trailing, 8)
                }
                .frame(width: 520)
                .transition(.opacity.combined(with: .move(edge: .trailing)))
            }
        }
        .animation(animation, value: showsInspector)
        .environment(drag)
        .overlay {
            if let active = drag.active {
                StripIcon(icon: model.icon(for: active.item))
                    .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
                    .position(active.point)
                    .allowsHitTesting(false)
            }
        }
        .coordinateSpace(name: "board")
        .simultaneousGesture(SpatialTapGesture(coordinateSpace: .named("board")).onEnded { event in
            if let editingName, !renameFrame.contains(event.location) { finishRenaming(editingName) }
        }, isEnabled: editingName != nil)
        .onExitCommand { drag.cancel() }
        .onReceive(NotificationCenter.default.publisher(
            for: SettingsController.showPermissions,
            object: model
        )) { _ in
            tab = .general
        }
        .onChange(of: model.state) { previous, current in
            if current == .permissionRequired {
                drag.reset()
                tab = .general
            } else if current == .ready, tab == .general,
                      previous == .permissionRequired || previous == .preparing {
                tab = .sections
            }
        }
        .onChange(of: showsInspector) { _, visible in
            if !visible { drag.reset() }
        }
        .onDisappear { drag.reset() }
        .onChange(of: focusedName) { oldValue, newValue in
            if let oldValue, oldValue != newValue { finishRenaming(oldValue) }
        }
        .ignoresSafeArea()
        .luminareModal(isPresented: Binding(
            get: { editor != nil }, set: { if !$0 { editor = nil } }
        )) {
            if let editor { SectionEditor(section: editor, model: model) }
        }
        .luminareModalStyle(.sheet)
        .luminareModalClosesOnDefocus(false)
        .alert(settingsText("Remove Section?"), isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), presenting: removing) { section in
            Button(TK.Action.cancel, role: .cancel) {}
            Button(TK.Action.remove, role: .destructive) { model.remove(section) }
        } message: { section in
            Text(verbatim: String(
                format: settingsText("Items in “%@” will return to automatic placement."),
                section.name
            ))
        }
    }

    private var sections: some View {
        LuminareForm {
            ForEach(model.sections) { section in
                let expanded = Binding(
                    get: { !folded.contains(section.id) },
                    set: { open in
                        if open { folded.remove(section.id) } else { folded.insert(section.id) }
                    }
                )
                LuminareSection(isExpanded: expanded, disclosureLabel: Text(section.name)) {
                    displaySettings(section)
                } header: {
                    sectionHeader(section)
                }
                .modifier(SectionDropTarget(model: model, id: section.id))
            }
            if model.sections.isEmpty {
                Button(settingsText("New Section"), action: addSection)
            }
        }
        .animation(animation, value: model.sections.map(\.id))
    }

    private var newSectionButton: some View {
        headerButton(.plus, settingsText("New Section"), action: addSection)
    }

    private var inspectorButton: some View {
        headerButton(.sidebarRight, showsInspector ? settingsText("Hide Icons") : settingsText("Show Icons")) {
            prefersInspector.toggle()
        }
    }

    private func headerButton(_ symbol: SFSymbol, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemSymbol: symbol) }
            .help(title)
            .accessibilityLabel(title)
    }
}

private extension SettingsView {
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

    var icons: some View {
        let managed = model.arrangedItems().filter(\.manageable)
        let grouped = Dictionary(grouping: managed, by: \.sectionID)
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let unavailable = model.items.filter { !$0.manageable }
        let match = term.isEmpty ? nil : (managed.first { $0.matchesIcon(term) } ??
            unavailable.first { $0.matchesIcon(term) })
        return ScrollViewReader { proxy in
            LuminareForm {
                if model.state.message != nil {
                    LuminareSection { AccessRow(model: model) }
                } else if !model.interactionNeedsAccessibility, let error = model.interactionError {
                    Text(error).font(.callout).foregroundStyle(.secondary)
                }
                if !term.isEmpty, match == nil {
                    Text(settingsText("No matching icons"))
                        .foregroundStyle(.secondary)
                        .id(IconScrollTarget.noMatches)
                }
                strip(grouped[nil] ?? [], in: nil, query: term)
                ForEach(model.sections) { section in
                    strip(grouped[section.id] ?? [], in: section, query: term)
                }
                if model.authorized, term.isEmpty {
                    placementHint(managed).font(.caption).foregroundStyle(.secondary)
                }
                if !unavailable.isEmpty {
                    LuminareSection(settingsText("Unavailable")) {
                        ItemStrip(
                            model: model,
                            sectionID: nil,
                            items: unavailable,
                            query: term,
                            acceptsDrops: false
                        )
                        .id(IconScrollTarget.unavailable)
                    }
                }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("board")) } action: {
                iconViewport = $0
            }
            .animation(drag.active == nil ? animation : nil, value: managed.map(\.sectionID))
            .animation(drag.active == nil ? animation : nil, value: managed.map(\.id))
            .animation(animation, value: model.sections.map(\.id))
            .onPreferenceChange(StripFrames.self) { frames in
                drag.frames = frames
            }
            .onChange(of: term) { _, text in
                guard drag.active == nil, !text.isEmpty else { return }
                if let match {
                    proxy.scrollTo(match.id)
                } else {
                    proxy.scrollTo(IconScrollTarget.noMatches)
                }
            }
            .modifier(MenuPermissionAlert(model: model))
            .onChange(of: drag.active?.point) { _, point in
                autoScroll(point, with: proxy)
            }
        }
    }

    @ViewBuilder private func strip(_ items: [BarItem], in section: BarSection?, query: String) -> some View {
        let target = section.map { IconScrollTarget.section($0.id) } ?? .always
        let label = Label(section?.name ?? settingsText("Always Visible"), systemImage: section?.symbol ?? "eye")
        let strip = ItemStrip(
            model: model,
            sectionID: section?.id,
            items: items,
            query: query,
            emptyLabel: items.isEmpty ? label : nil
        )
        if items.isEmpty {
            // Move the inset inside the surface while dragging, without shifting subsequent targets.
            LuminareSection { strip }
                .padding(.vertical, drag.active == nil ? StripMetrics.inset : 0)
                .id(target)
        } else {
            LuminareSection { strip } header: {
                label.fontWeight(.medium).lineLimit(1)
            }
            .id(target)
        }
    }

    private func sectionHeader(_ section: BarSection) -> some View {
        HStack(spacing: 8) {
            SectionIconPicker(section: section, model: model)
            if editingName == section.id {
                TextField(settingsText("Section Name"), text: $nameDraft)
                    .textFieldStyle(.plain)
                    .fontWeight(.medium)
                    .focused($focusedName, equals: section.id)
                    .onSubmit { focusedName = nil }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("board")) } action: { renameFrame = $0 }
            } else {
                Text(section.name).fontWeight(.medium).lineLimit(1).help(section.name)
                    .onTapGesture(count: 2) { beginRenaming(section) }
                    .draggable(section.id.uuidString) { Label(section.name, systemImage: section.symbol) }
            }
            if !section.rule.isEmpty {
                Image(systemSymbol: .wandAndSparkles)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .help(section.rule)
            }
            Spacer()
            if folded.contains(section.id), editingName != section.id {
                Text(policyTitle(section.policy)).foregroundStyle(.secondary).lineLimit(1)
            }
            Menu {
                Button(settingsText("Rename")) { beginRenaming(section) }
                Button(settingsText("Edit Automatic Placement…")) { editor = section }
                Button(TK.Action.remove, role: .destructive) { removing = section }
            } label: {
                Image(systemSymbol: .ellipsis)
                    .frame(width: 22, height: 20).contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.luminareIcon)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(String(format: settingsText("Options for %@"), section.name))
        }
    }
}

private extension SettingsView {
    func addSection() {
        let section = BarSection(name: settingsText("New Section"))
        model.save(section)
        beginRenaming(section)
    }

    private func beginRenaming(_ section: BarSection) {
        if let editingName { finishRenaming(editingName) }
        editingName = section.id
        nameDraft = section.name
        Task { @MainActor in
            await Task.yield()
            focusedName = section.id
        }
    }

    private func finishRenaming(_ id: UUID) {
        guard editingName == id else { return }
        defer { editingName = nil }
        guard var section = model.sections.first(where: { $0.id == id }) else { return }
        let name = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty, name != section.name {
            section.name = name
            model.save(section)
        }
    }

    private func autoScroll(_ point: CGPoint?, with proxy: ScrollViewProxy) {
        guard let point, drag.active != nil, iconViewport.width > 0,
              (iconViewport.minX ... iconViewport.maxX).contains(point.x) else { return }
        let direction: Int
        let anchor: UnitPoint
        if point.y < iconViewport.minY + 44 {
            direction = -1
            anchor = .top
        } else if point.y > iconViewport.maxY - 44 {
            direction = 1
            anchor = .bottom
        } else {
            return
        }

        let now = Date.now
        guard now.timeIntervalSince(lastAutoScroll) >= 0.15 else { return }
        let ordered = drag.frames.map { entry in
            let target = entry.key.map(IconScrollTarget.section) ?? .always
            return (target: target, frame: entry.value)
        }.sorted { $0.frame.minY < $1.frame.minY }
        guard ordered.count > 1,
              let current = ordered.indices.min(by: {
                  abs(ordered[$0].frame.midY - point.y) < abs(ordered[$1].frame.midY - point.y)
              }) else { return }
        let destination = current + direction
        guard ordered.indices.contains(destination) else { return }
        lastAutoScroll = now
        proxy.scrollTo(ordered[destination].target, anchor: anchor)
    }
}
