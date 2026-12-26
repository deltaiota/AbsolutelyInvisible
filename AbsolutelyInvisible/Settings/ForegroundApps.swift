import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension SettingsView {
    func foregroundApps(_ section: BarSection) -> some View {
        Menu {
            ForEach(section.triggers.keys.sorted(), id: \.self) { identifier in
                Button {
                    var updated = section
                    updated.triggers[identifier] = nil
                    model.save(updated)
                } label: {
                    Label(section.triggers[identifier] ?? identifier, systemImage: "minus.circle")
                }
            }
            Button(settingsText("Add Apps…")) {
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.applicationBundle]
                panel.allowsMultipleSelection = true
                panel.directoryURL = URL(filePath: "/Applications")
                guard panel.runModal() == .OK else { return }
                var updated = section
                for url in panel.urls {
                    if let identifier = Bundle(url: url)?.bundleIdentifier {
                        updated.triggers[identifier] = url.deletingPathExtension().lastPathComponent
                    }
                }
                model.save(updated)
            }
        } label: {
            Text(
                section.triggers.isEmpty ? settingsText("Add Apps…") : section.triggers.values.sorted()
                    .joined(separator: ", ")
            )
            .lineLimit(1)
        }
        .padding(10)
    }
}
