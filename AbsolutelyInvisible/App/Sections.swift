import AppKit

struct BarItem: Identifiable, Equatable {
    let id: String
    let name: String
    let icon: NSImage?
    let manageable: Bool
    let visible: Bool
    let sectionID: UUID?
}

struct BarSection: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var rule: String = ""
    var collapsed: Bool = true
    var transient: Bool = false
}

struct Layout: Codable {
    var sections = [
        BarSection(name: String(localized: "Notifications"), collapsed: false, transient: true),
        BarSection(name: String(localized: "Tools"))
    ]
    var assignments: [String: UUID] = [:]
    var pinned: Set<String> = []
    /// Absent in older saved layouts. Keep positions for apps that aren't running.
    private var order: [String]?

    func arranged(_ items: [BarItem]) -> [BarItem] {
        guard let order else { return items }
        var remaining = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        var result = order.compactMap { remaining.removeValue(forKey: $0) }
        result.append(contentsOf: items.filter { remaining[$0.id] != nil })
        return result
    }

    @discardableResult
    mutating func move(_ id: String, to destination: UUID?, before anchor: String?, in items: [BarItem]) -> Bool {
        guard let item = items.first(where: { $0.id == id }), item.manageable,
              destination == nil || sections.contains(where: { $0.id == destination }),
              anchor != id else { return false }
        let siblings = items.filter { $0.sectionID == destination && $0.manageable }
        if let anchor, !siblings.contains(where: { $0.id == anchor }) { return false }
        if item.sectionID == destination {
            let index = siblings.firstIndex { $0.id == id }!
            guard siblings.dropFirst(index + 1).first?.id != anchor else { return false }
        } else {
            assignments[id] = destination
            if destination == nil { pinned.insert(id) } else { pinned.remove(id) }
        }

        var sequence = order ?? []
        let known = Set(sequence)
        sequence.append(contentsOf: items.lazy.map(\.id).filter { !known.contains($0) })
        sequence.removeAll { $0 == id }
        let index = anchor.flatMap { sequence.firstIndex(of: $0) } ?? sequence.endIndex
        sequence.insert(id, at: index)
        order = sequence
        return true
    }

    func section(for id: String, name: String) -> UUID? {
        if pinned.contains(id) { return nil }
        if let assigned = assignments[id] { return assigned }
        return sections.first { section in
            let rule = section.rule.trimmingCharacters(in: .whitespacesAndNewlines)
            return !rule.isEmpty && (name.localizedStandardContains(rule) || id.localizedStandardContains(rule))
        }?.id
    }

    mutating func remove(_ section: BarSection) {
        sections.removeAll { $0.id == section.id }
        assignments = assignments.filter { $0.value != section.id }
    }

    func hidden(_ items: [BarItem], revealing: String?) -> Set<String> {
        let collapsed = Set(sections.lazy.filter(\.collapsed).map(\.id))
        return Set(items.lazy.filter { item in
            item.manageable && item.id != revealing && item.sectionID.map(collapsed.contains) == true
        }.map(\.id))
    }
}
