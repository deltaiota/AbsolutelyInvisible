import ApplicationServices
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
    var body: some View {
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
                AccessRow(model: model)
                HStack {
                    Label {
                        VStack(alignment: .leading) {
                            Text(settingsText("Accessibility"))
                            if !trusted {
                                Text(settingsText("Optional. Open menus and close sections after use."))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    } icon: { Image(systemSymbol: .accessibility) }
                    Spacer()
                    if trusted {
                        GrantedLabel()
                    } else {
                        Button(settingsText("Open System Settings…")) {
                            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                            let path = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
                            if let url = URL(string: path) { NSWorkspace.shared.open(url) }
                        }
                        .buttonStyle(.bordered).fixedSize()
                    }
                }
                .padding(12)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            trusted = AXIsProcessTrusted()
        }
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
    var body: some View {
        HStack(spacing: 10) {
            Label(
                model.folderMismatch ? settingsText("Choose the preselected Preferences folder.") :
                    model.state.message ?? settingsText("Control Center"),
                systemSymbol: .menubarRectangle
            )
            .fixedSize(horizontal: false, vertical: true)
            Spacer()
            if model.needsAccess {
                Button(settingsText("Choose Folder…")) { model.authorize() }
                    .buttonStyle(.bordered).fixedSize()
            } else if model.authorized {
                GrantedLabel()
            } else if model.state != .preparing {
                Button(settingsText("Refresh")) { model.refresh() }.fixedSize()
            }
        }
        .padding(12)
    }
}
