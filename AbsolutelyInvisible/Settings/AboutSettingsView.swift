import AppKit
import Luminare
import SFSafeSymbols
import SwiftUI

struct AboutSettingsView: View {
    @State private var copied = false
    @Environment(\.openURL) private var openURL

    private var version: String {
        let info = Bundle.main.infoDictionary
        let release = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return "\(release) (\(build))"
    }

    var body: some View {
        LuminareForm {
            LuminareSection {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable().scaledToFit().frame(width: 60, height: 60)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Absolutely Invisible")).fontWeight(.medium)
                        Text(version).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.setString(
                            "Absolutely Invisible \(version)",
                            forType: .string
                        )
                    } label: {
                        Image(systemSymbol: copied ? .checkmark : .documentOnClipboard)
                    }
                    .luminareContentSize(aspectRatio: 1, contentMode: .fit, hasFixedHeight: true)
                    .help(settingsText("Copy Version"))
                    .accessibilityLabel(settingsText("Copy Version"))
                    .task(id: copied) {
                        guard copied else { return }
                        try? await Task.sleep(for: .seconds(2))
                        copied = false
                    }
                }
                .padding(.trailing, 8).padding(4)
            }
            LuminareSection(settingsText("Acknowledgements")) {
                credit("Luminare", project: "KrLite/Luminare")
                    .luminareRoundingBehavior(top: true)
                credit("KeyboardShortcuts", project: "sindresorhus/KeyboardShortcuts")
                credit("LaunchAtLogin-Modern", project: "sindresorhus/LaunchAtLogin-Modern")
                credit("Defaults", project: "sindresorhus/Defaults")
                credit("TranslateKit", project: "FlineDev/TranslateKit")
                credit("SFSafeSymbols", project: "SFSafeSymbols/SFSafeSymbols")
                    .luminareRoundingBehavior(bottom: true)
            }
        }
    }

    private func credit(_ name: String, project: String) -> some View {
        Button {
            if let url = URL(string: "https://github.com/\(project)") { openURL(url) }
        } label: {
            HStack {
                Text(verbatim: name)
                Spacer()
                Image(systemSymbol: .arrowUpRight).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 6)
        }
    }
}
