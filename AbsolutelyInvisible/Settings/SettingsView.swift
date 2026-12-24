import ApplicationServices
import Defaults
import KeyboardShortcuts
import LaunchAtLogin
import Luminare
import SFSafeSymbols
import SwiftUI
import TranslateKit

func settingsText(_ key: String.LocalizationValue) -> String {
    String(localized: key, table: "InvisibleSettings")
}

private struct LoginItemSettings: View {
    @State private var enabled = LaunchAtLogin.isEnabled
    @State private var failed = false

    var body: some View {
        LuminareSection {
            LuminareToggle(settingsText("Launch at login"), isOn: Binding(
                get: { enabled }, set: { requested in
                    LaunchAtLogin.isEnabled = requested
                    enabled = LaunchAtLogin.isEnabled
                    failed = enabled != requested
                }
            ))
            .luminareRoundingBehavior(top: true, bottom: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            enabled = LaunchAtLogin.isEnabled
        }
        .alert(settingsText("Check Login Items in System Settings."), isPresented: $failed) {
            Button(TK.Action.done) {}
        }
    }
}

private enum SettingsTab: LuminareTabItem {
    case sections, general, about

    var id: Self { self }
    var title: String {
        switch self {
        case .sections: settingsText("Sections")
        case .general: settingsText("General")
        case .about: settingsText("About")
        }
    }

    var icon: some View {
        let style: (SFSymbol, Color) = switch self {
        case .sections: (.rectangleSplit3x1Fill, .indigo)
        case .general: (.gearshapeFill, .gray)
        case .about: (.infoCircleFill, .blue)
        }
        return RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(style.1.gradient)
            .overlay {
                Image(systemSymbol: style.0)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 22, height: 22)
    }
}

struct SettingsView: View {
    let model: Model
    @Environment(\.luminareTitleBarHeight) private var titleBarHeight
    @Environment(\.luminareAnimation) private var animation
    @Default(.showSettingsInspector) private var showsInspector
    @State private var tab = SettingsTab.sections
    @State private var query = ""
    @State private var editor: BarSection?
    @State private var removing: BarSection?
    @State private var trusted = AXIsProcessTrusted()
    @State private var drag = StripDrag()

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
                case .general: general
                case .about: AboutSettingsView()
                }
            } header: {
                HStack(spacing: 10) {
                    tab.icon
                    Text(tab.title).font(.title2.weight(.semibold))
                    Spacer()
                    HStack(spacing: 6) {
                        if tab == .sections {
                            headerButton(.plus, settingsText("New Section")) { editor = BarSection(name: "") }
                        }
                        headerButton(
                            .sidebarRight,
                            showsInspector ? settingsText("Hide Icons") : settingsText("Show Icons")
                        ) {
                            drag.active = nil
                            showsInspector.toggle()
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
                        headerButton(.arrowClockwise, settingsText("Refresh")) { model.refresh() }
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
                StripIcon(item: active.item)
                    .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
                    .position(active.point)
                    .allowsHitTesting(false)
            }
        }
        .coordinateSpace(name: "board")
        .onExitCommand { drag.active = nil }
        .onDisappear { drag.active = nil }
        .ignoresSafeArea()
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            trusted = AXIsProcessTrusted()
        }
        .sheet(item: $editor) { section in
            SectionEditor(section: section, model: model)
        }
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
                LuminareSection {
                    LuminareToggle(settingsText("Show in Menu Bar"), isOn: Binding(
                        get: { !section.collapsed }, set: { _ in model.toggle(section) }
                    ))
                    .luminareRoundingBehavior(top: true)
                    LuminareToggle(settingsText("Show newly appearing items"), isOn: Binding(
                        get: { section.transient }, set: { value in
                            var next = section
                            next.transient = value
                            model.save(next)
                        }
                    ))
                    .luminareRoundingBehavior(bottom: true)
                } header: {
                    sectionHeader(section)
                }
            }
            if model.sections.isEmpty {
                Button(settingsText("New Section")) { editor = BarSection(name: "") }
            }
        }
    }

    private func headerButton(_ symbol: SFSymbol, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemSymbol: symbol).frame(width: 16, height: 16) }
            .luminareContentSize(aspectRatio: 1, contentMode: .fit, hasFixedHeight: true)
            .frame(width: 26, height: 26)
            .help(title)
            .accessibilityLabel(title)
    }

    private var icons: some View {
        let grouped = Dictionary(grouping: model.arrangedItems().filter(\.manageable), by: \.sectionID)
        let unavailable = model.items.filter { !$0.manageable }
        return LuminareForm {
            if !model.authorized || model.error != nil {
                LuminareSection { accessRow }
            }
            if model.authorized {
                LuminareSearchField(settingsText("Find an icon…"), text: $query)
                    .luminareRoundingBehavior(top: true, bottom: true)
                LuminareSection {
                    strip(grouped[nil] ?? [], in: nil)
                } header: {
                    Label(settingsText("Always Visible"), systemSymbol: .eye)
                        .fontWeight(.medium)
                }
                ForEach(model.sections) { section in
                    LuminareSection {
                        strip(grouped[section.id] ?? [], in: section.id)
                    } header: {
                        Label(section.name, systemSymbol: section.collapsed ? .eyeSlash : .eye)
                            .fontWeight(.medium).lineLimit(1)
                    }
                }
                Text(settingsText("Drag icons between sections. Drag within a section to arrange this view."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !unavailable.isEmpty {
                LuminareSection(settingsText("Unavailable")) {
                    ItemStrip(model: model, sectionID: nil, items: unavailable, query: query, acceptsDrops: false)
                }
            }
        }
    }

    private func strip(_ items: [BarItem], in section: UUID?) -> some View {
        ItemStrip(
            model: model,
            sectionID: section,
            items: items,
            query: query.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    private func sectionHeader(_ section: BarSection) -> some View {
        HStack(spacing: 8) {
            Image(systemSymbol: section.rule.isEmpty ? (section.transient ? .bell : .tray) : .wandAndSparkles)
            Text(section.name).fontWeight(.medium).lineLimit(1).help(section.name)
            if !section.rule.isEmpty {
                Text(section.rule).font(.caption).foregroundStyle(.tertiary).lineLimit(1)
            }
            Spacer()
            Menu {
                Button(settingsText("Edit…")) { editor = section }
                Button(TK.Action.remove, role: .destructive) { removing = section }
            } label: {
                Image(systemSymbol: .ellipsis)
                    .frame(width: 22, height: 20).contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(section.name)
        }
    }

    private var general: some View {
        LuminareForm {
            LoginItemSettings()
            LuminareSection(settingsText("Search")) {
                LuminareToggle(settingsText("Global Search Shortcut"), isOn: Binding(
                    get: { model.shortcutEnabled }, set: { model.shortcutEnabled = $0 }
                ))
                .luminareRoundingBehavior(top: true)
                HStack {
                    Text(settingsText("Shortcut"))
                    Spacer()
                    KeyboardShortcuts.Recorder(for: .menuSearch) { shortcut in
                        model.shortcutEnabled = shortcut != nil
                    }
                    .fixedSize()
                }
                .padding(10)
            }
            LuminareSection(settingsText("Permissions")) {
                accessRow
                HStack {
                    Label(settingsText("Accessibility"), systemSymbol: .accessibility)
                    Spacer()
                    if trusted {
                        granted
                    } else {
                        Button(settingsText("Open System Settings…")) {
                            let path = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
                            if let url = URL(string: path) { NSWorkspace.shared.open(url) }
                        }
                        .buttonStyle(.bordered).fixedSize()
                    }
                }
                .padding(12)
            }
        }
    }

    private var granted: some View {
        Label(settingsText("Allowed"), systemSymbol: .checkmarkCircleFill)
            .foregroundStyle(.secondary)
    }

    private var accessRow: some View {
        HStack(spacing: 10) {
            Label(model.error ?? settingsText("Control Center"), systemSymbol: .menubarRectangle)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
            if !model.authorized {
                Button(settingsText("Choose Folder…")) { model.authorize() }
                    .buttonStyle(.bordered).fixedSize()
            } else if model.error == nil {
                granted
            }
        }
        .padding(12)
    }
}
