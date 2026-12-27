import AppKit
import Luminare
import SwiftUI
import UniformTypeIdentifiers

struct TriggerApps: View {
    let model: Model
    let section: BarSection
    @State private var showing = false
    @State private var query = ""
    @FocusState private var searching: Bool
    @State private var apps: [App] = []

    private struct App: Identifiable {
        let id: String
        let name: String
        let url: URL?
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(section.triggers.keys.sorted(), id: \.self) { id in
                let name = section.triggers[id] ?? id
                HStack {
                    Text(name).lineLimit(1)
                    Spacer()
                    if !model.paused, model.presentation.triggered(by: id, in: section) {
                        Text(settingsText("Active Trigger")).font(.caption).foregroundStyle(.secondary)
                    }
                    Button { set(id, nil) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.luminareIcon)
                        .accessibilityLabel(String(format: settingsText("Remove %@ as a trigger"), name))
                }
            }
            if !model.paused, model.presentation.waitingToHide(section) {
                Text(settingsText("Waiting to Hide")).font(.caption).foregroundStyle(.secondary)
            }
            Button(settingsText("Add Apps…")) {
                query = ""
                showing = true
            }
            .buttonStyle(.luminare)
            .popover(isPresented: $showing) {
                chooser
                    .buttonStyle(.luminare)
                    .onAppear { apps = catalog() }
            }
            Toggle(settingsText("Or external display connected"), isOn: Binding(
                get: { section.orDisplay }, set: { value in update { $0.orDisplay = value } }
            ))
        }
        .padding(10)
    }

    private var chooser: some View {
        VStack {
            LuminareTextField(settingsText("Search apps"), text: Binding(
                get: { query }, set: { query = $0 ?? "" }
            ))
            .focused($searching)
            .onAppear { searching = true }
            let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
            let matches = term.isEmpty ? apps : apps.filter {
                $0.name.localizedStandardContains(term) || $0.id.localizedStandardContains(term)
            }
            List {
                Group {
                    ForEach(matches) { app in
                        Toggle(isOn: Binding(
                            get: { section.triggers[app.id] != nil },
                            set: { set(app.id, $0 ? app.name : nil) }
                        )) {
                            HStack {
                                if let url = app.url {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(
                                        width: 20,
                                        height: 20
                                    )
                                }
                                Text(app.name).lineLimit(1)
                            }
                        }.toggleStyle(.checkbox).help(app.id)
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .overlay {
                if matches.isEmpty { Text(settingsText("No matching apps")).foregroundStyle(.secondary) }
            }
            Button(settingsText("Browse…")) {
                showing = false
                let panel = NSOpenPanel()
                panel.allowedContentTypes = [.applicationBundle]
                panel.allowsMultipleSelection = true
                guard panel.runModal() == .OK else { return }
                update { current in
                    for url in panel.urls {
                        if let id = Bundle(url: url)?
                            .bundleIdentifier {
                            current.triggers[id] = url.deletingPathExtension().lastPathComponent
                        }
                    }
                }
            }
        }.padding(12).frame(width: 290, height: 320)
    }

    private func set(_ id: String, _ name: String?) { update { $0.triggers[id] = name } }

    private func update(_ edit: (inout BarSection) -> Void) {
        guard var current = model.sections.first(where: { $0.id == section.id }) else { return }
        edit(&current)
        model.save(current)
    }

    private func catalog() -> [App] {
        var entries: [String: App] = [:]
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let id = app.bundleIdentifier, let name = app.localizedName else { continue }
            entries[id] = App(id: id, name: name, url: app.bundleURL)
        }
        if section.policy == .running {
            for item in model.items where entries[item.id] == nil {
                entries[item.id] = App(id: item.id, name: item.name, url: model.applications[item.id]?.bundleURL)
            }
        }
        let running = Set(entries.keys)
        let recent = model.usage.recentMenus()
        let folders = ["/Applications", "/System/Applications", "/System/Applications/Utilities"]
            .map { URL(filePath: $0) } + [URL.homeDirectory.appending(path: "Applications")]
        for folder in folders {
            let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            for url in urls ?? [] where url.pathExtension == "app" {
                guard let id = Bundle(url: url)?.bundleIdentifier, entries[id] == nil else { continue }
                entries[id] = App(id: id, name: url.deletingPathExtension().lastPathComponent, url: url)
            }
        }
        return entries.values.sorted {
            if running.contains($0.id) != running.contains($1.id) { return running.contains($0.id) }
            let lhs = recent.firstIndex(of: $0.id) ?? Int.max
            let rhs = recent.firstIndex(of: $1.id) ?? Int.max
            if lhs != rhs { return lhs < rhs }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
}
