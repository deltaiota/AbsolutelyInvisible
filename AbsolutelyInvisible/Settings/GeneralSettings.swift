import ApplicationServices
import Defaults
import KeyboardShortcuts
import LaunchAtLogin
import Luminare
import SFSafeSymbols
import SwiftUI
import TranslateKit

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

struct GeneralSettings: View {
    let model: Model
    @State private var trusted = AXIsProcessTrusted()
    @Default(.statusIcon) private var icon
    var body: some View {
        LuminareForm {
            LuminareSection(settingsText("Permissions")) {
                AccessRow(model: model)
                PermissionRow(
                    title: settingsText("System & App Protection Override"),
                    symbol: .accessibility,
                    detail: trusted ? nil : settingsText("Optional. Open menus and close sections after use.")
                ) {
                    if trusted {
                        GrantedLabel()
                    } else {
                        Button(settingsText("Open Settings…"), action: Self.openAccessibility)
                    }
                }
            }
            if trusted, #available(macOS 27.3, *) {
                LuminareSection {
                    Button(settingsText("Manage Live Activities…"), action: Self.openAccessibility)
                        .buttonStyle(.luminare)
                        .help(settingsText(
                            "Open the app’s details and turn off Live Activities to hide its indicator."
                        ))
                }
            }
            LoginItemSettings()
            LuminareSection(settingsText("Menu Bar Icon")) {
                LuminarePicker(elements: StatusIcon.allCases, selection: $icon, columns: 3) { choice in
                    let symbol = NSImage(systemSymbolName: choice.symbol, accessibilityDescription: nil) == nil
                        ? "chevron.left.2" : choice.symbol
                    Label(choice.title, systemImage: symbol).frame(maxWidth: .infinity, minHeight: 32)
                }
                .luminareContentSize(hasFixedHeight: true)
            }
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
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            trusted = AXIsProcessTrusted()
        }
    }

    static func openAccessibility() {
        if !AXIsProcessTrusted() {
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
        let path = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        if let url = URL(string: path) { NSWorkspace.shared.open(url) }
    }
}

struct MenuPermissionAlert: ViewModifier {
    @Bindable var model: Model
    @State private var presented = false

    func body(content: Content) -> some View {
        content
            .onChange(of: model.interactionNeedsAccessibility) { _, needed in
                if needed { presented = true }
            }
            .alert(settingsText("System & App Protection Override"), isPresented: $presented) {
                Button(settingsText("Open Settings…"), action: GeneralSettings.openAccessibility)
                Button(TK.Action.cancel, role: .cancel) {}
            } message: {
                Text(String(localized: "Allow System & App Protection Override in System Settings to open menus."))
            }
            .onChange(of: presented) { _, open in
                if !open {
                    model.interactionError = nil
                    model.interactionNeedsAccessibility = false
                }
            }
    }
}

private struct PermissionRow<Action: View>: View {
    let title: String
    let symbol: SFSymbol
    let detail: String?
    @ViewBuilder let action: () -> Action

    var body: some View {
        HStack(spacing: 10) {
            Image(systemSymbol: symbol).frame(width: 18).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                if let detail {
                    Text(detail)
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            action().buttonStyle(.luminare).fixedSize()
        }
        .accessibilityElement(children: .contain)
        .padding(12)
    }
}

private struct GrantedLabel: View {
    var body: some View {
        Label(settingsText("Allowed"), systemSymbol: .checkmarkCircleFill)
            .foregroundStyle(.secondary)
    }
}

struct AccessRow: View {
    let model: Model
    private var detail: String? {
        guard model.needsAccess else { return model.state.message }
        return model.folderMismatch ? settingsText("Choose the preselected Preferences folder.") :
            settingsText("Required to show and hide menu bar icons.")
    }

    var body: some View {
        PermissionRow(title: settingsText("Control Center"), symbol: .menubarRectangle, detail: detail) {
            switch model.state {
            case .permissionRequired:
                Button(settingsText("Allow Access…")) { model.authorize() }
                    .buttonStyle(.luminare(tinted: true))
            case .ready:
                GrantedLabel()
            case .preparing:
                ProgressView().controlSize(.small)
            default:
                Button(settingsText("Refresh")) { model.refresh() }
            }
        }
    }
}
