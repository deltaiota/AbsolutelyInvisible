import AppKit
import Defaults
import Observation

@MainActor
@Observable
final class InactiveIcons {
    @ObservationIgnored private var known = Defaults[.knownIcons]
    @ObservationIgnored private var images: [String: NSImage] = [:]
    private var candidates: Set<String> = []
    private(set) var revision = 0
    private(set) var installed: [String: InstalledIcon] = [:]

    func update(_ snapshot: Snapshot, running: [String: NSRunningApplication], layout: Layout) {
        // Seed once. Importing Control Center's history on every read would undo removals.
        var ids = known ?? Set(snapshot.states.compactMap { $1 ? $0 : nil })
            .union(snapshot.owned).union(layout.assignments.keys).union(layout.pinned)
        for id in running.keys where !ids.contains(id) && (snapshot.states[id] == true || snapshot.owned.contains(id)) {
            ids.insert(id)
        }
        if let ownID = Bundle.main.bundleIdentifier, ids.contains(ownID) { ids.remove(ownID) }
        if ids != known {
            known = ids
            Defaults[.knownIcons] = ids
        }
        let inactive = ids.subtracting(running.keys)
        if inactive != candidates {
            installed = installed.filter { inactive.contains($0.key) }
            candidates = inactive
            refresh()
        }
    }

    func remove(_ id: String) {
        guard installed.removeValue(forKey: id) != nil else { return }
        images[id] = nil
        candidates.remove(id)
        known?.remove(id)
        Defaults[.knownIcons] = known
    }

    func image(for id: String) -> NSImage? {
        guard let app = installed[id] else { return nil }
        if let image = images[id] { return image }
        let image = NSWorkspace.shared.icon(forFile: app.url.path)
        images[id] = image
        return image
    }

    func refresh() { revision += 1 }

    func clear() {
        images.removeAll()
        installed.removeAll()
    }

    func resolve() async {
        let ids = candidates
        let apps = await Self.lookup(ids)
        guard !Task.isCancelled, ids == candidates, apps != installed else { return }
        images.removeAll()
        installed = apps
    }

    @concurrent private static func lookup(_ ids: Set<String>) async -> [String: InstalledIcon] {
        var apps: [String: InstalledIcon] = [:]
        for id in ids {
            if Task.isCancelled { break }
            guard let url = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: id).first(where: {
                !$0.pathComponents.contains(".Trash") && !$0.pathComponents.contains(".Trashes") &&
                    FileManager.default.fileExists(atPath: $0.path) && Bundle(url: $0)?.bundleIdentifier == id
            }) else { continue }
            let name = FileManager.default.displayName(atPath: url.path)
            apps[id] = InstalledIcon(name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name, url: url)
        }
        return apps
    }
}
