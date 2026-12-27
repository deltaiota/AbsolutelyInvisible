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
                    .buttonStyle(.luminareIcon)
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
            LuminareSection {
                LuminareButtonRow {
                    Button(AppUpdates.title) { AppUpdates.check() }
                        .disabled(!AppUpdates.canCheck)
                }
                .luminareRoundingBehavior(top: true, bottom: true)
            }
            LuminareSection(settingsText("Acknowledgements")) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "Luminare")
                        Text(settingsText("Settings design system"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        if let url = URL(string: "https://github.com/MrKai77/Luminare") { openURL(url) }
                    } label: {
                        Image(systemSymbol: .link)
                    }
                    .accessibilityLabel("Luminare GitHub")
                    .buttonStyle(.luminareIcon)
                    .luminareContentSize(aspectRatio: 1, contentMode: .fit, hasFixedHeight: true)
                    .luminareSurfaceStyle(.flat)
                }
                .padding(12)
                .luminareRoundingBehavior(top: true, bottom: true)
            }
        }
    }
}
