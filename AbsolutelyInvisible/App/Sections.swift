import Foundation

struct BarItem: Identifiable, Equatable {
    let id: String
    let name: String
    let processIdentifier: pid_t
    let manageable: Bool
    let visible: Bool
    let sectionID: UUID?
}

enum DisplayPolicy: String, Codable, CaseIterable {
    case always
    case onDemand
    case whenAppearing
    case temporarily
}

struct BarSection: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var rule = ""
    var policy: DisplayPolicy = .onDemand
    var duration = 15

    init(
        id: UUID = UUID(),
        name: String,
        rule: String = "",
        policy: DisplayPolicy = .onDemand,
        duration: Int = 15
    ) {
        self.id = id
        self.name = name
        self.rule = rule
        self.policy = policy
        self.duration = duration
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, rule, policy, duration
        case collapsed, transient
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.name = try container.decode(String.self, forKey: .name)
        self.rule = try container.decodeIfPresent(String.self, forKey: .rule) ?? ""
        self.duration = try container.decodeIfPresent(Int.self, forKey: .duration) ?? 15

        if let savedPolicy = try container.decodeIfPresent(DisplayPolicy.self, forKey: .policy) {
            self.policy = savedPolicy
        } else if try container.decodeIfPresent(Bool.self, forKey: .collapsed) == false {
            self.policy = .always
        } else if try container.decodeIfPresent(Bool.self, forKey: .transient) == true {
            self.policy = .whenAppearing
        } else {
            self.policy = .onDemand
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(rule, forKey: .rule)
        try container.encode(policy, forKey: .policy)
        try container.encode(duration, forKey: .duration)
    }
}

struct Layout: Codable {
    var sections = [
        BarSection(name: String(localized: "Notifications"), policy: .whenAppearing),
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
}
