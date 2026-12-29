import Foundation

struct BarItem: Identifiable, Equatable {
    let id: String
    let name: String
    let processIdentifier: pid_t
    var isInactive: Bool { processIdentifier == 0 }
    let manageable: Bool
    let visible: Bool
    let sectionID: UUID?
}

enum DisplayPolicy: String, Codable, CaseIterable {
    case always
    case onDemand
    case whenAppearing
    case temporarily
    case foreground
    case running
    case externalDisplay
    case searchOnly

    var conditional: Bool { self == .foreground || self == .running || self == .externalDisplay }

    var defaultSymbol: String {
        switch self {
        case .always: "eye"
        case .onDemand: "folder"
        case .whenAppearing: "bell"
        case .temporarily: "timer"
        case .foreground, .running: "app"
        case .externalDisplay: "display"
        case .searchOnly: "eye.slash"
        }
    }
}

struct BarSection: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var symbol: String
    var rule = ""
    var keywords: [String] {
        get { rule.components(separatedBy: "\n") }
        set {
            var seen = Set<String>()
            rule = newValue.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
                .joined(separator: "\n")
        }
    }

    var policy: DisplayPolicy = .onDemand
    var duration = 15
    var triggers: [String: String] = [:]
    var orDisplay = false

    init(
        id: UUID = UUID(),
        name: String,
        symbol: String = "folder",
        rule: String = "",
        policy: DisplayPolicy = .onDemand,
        duration: Int = 15
    ) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.rule = rule
        self.policy = policy
        self.duration = duration
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, symbol, rule, policy, duration
        case collapsed, transient
        case triggers, orDisplay
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.name = try container.decode(String.self, forKey: .name)
        self.orDisplay = try container.decodeIfPresent(Bool.self, forKey: .orDisplay) ?? false
        self.triggers = try container.decodeIfPresent([String: String].self, forKey: .triggers) ?? [:]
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
        self.symbol = try container.decodeIfPresent(String.self, forKey: .symbol) ?? policy.defaultSymbol
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(symbol, forKey: .symbol)
        try container.encode(rule, forKey: .rule)
        try container.encode(policy, forKey: .policy)
        try container.encode(duration, forKey: .duration)
        if orDisplay { try container.encode(true, forKey: .orDisplay) }
        if !triggers.isEmpty { try container.encode(triggers, forKey: .triggers) }
    }
}

struct InstalledIcon: Equatable, Sendable {
    let name: String
    let url: URL

    // A versioned helper in its parent’s support folder is not a second installed app.
    static func isBundledService(_ id: String, at url: URL) -> Bool {
        let parts = url.pathComponents
        guard let index = parts.lastIndex(of: "Application Support"), index + 2 < parts.count else { return false }
        let owner = parts[index + 1]
        return owner.contains(".") && id.hasPrefix(owner + ".")
    }
}

struct MenuGroup {
    let section: BarSection?
    let items: [BarItem]
}

struct Layout: Codable {
    var sections: [BarSection]
    private var version = 2
    var assignments: [String: UUID] = [:]
    var pinned: Set<String> = []
    /// Absent in older saved layouts. Keep positions for apps that aren't running.
    private var order: [String]?

    private static var invisible: BarSection {
        BarSection(name: String(localized: "Always Invisible"), symbol: "eye.slash", policy: .searchOnly)
    }

    init() {
        self.sections = [
            BarSection(name: String(localized: "Notifications"), symbol: "bell", policy: .whenAppearing),
            BarSection(name: String(localized: "Infrequent"), symbol: "square.grid.2x2"),
            Self.invisible
        ]
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.sections = try container.decode([BarSection].self, forKey: .sections)
        self.assignments = try container.decode([String: UUID].self, forKey: .assignments)
        self.pinned = try container.decode(Set<String>.self, forKey: .pinned)
        self.order = try container.decodeIfPresent([String].self, forKey: .order)
        guard !container.contains(.version) else { return }

        // Legacy sections had random IDs. Only rename the original, unedited preset pair.
        if sections.count >= 2, sections[0].policy == .whenAppearing, sections[1].policy == .onDemand,
           sections[0].rule.isEmpty, sections[1].rule.isEmpty,
           [["Notifications", "Tools"], ["通知", "工具"]].contains(sections.prefix(2).map(\.name)) {
            sections[1].name = String(localized: "Infrequent")
            sections[1].symbol = "square.grid.2x2"
        }
        if !sections
            .contains(where: { $0.policy == .searchOnly || ["Always Invisible", "始终隐身"].contains($0.name) }) {
            sections.append(Self.invisible)
        }
    }

    mutating func reorderSection(_ id: UUID, before anchor: UUID?) -> Bool {
        guard let source = sections.firstIndex(where: { $0.id == id }) else { return false }
        let target = anchor.flatMap { id in sections.firstIndex { $0.id == id } } ?? sections.endIndex
        guard anchor == nil || target < sections.endIndex, target != source, target != source + 1 else { return false }
        let section = sections.remove(at: source)
        sections.insert(section, at: target > source ? target - 1 : target)
        return true
    }

    enum LaunchInterest { case none, conditions, catalog }

    func launchInterest(inspecting: Bool, managing: Bool, hasOverrides: Bool) -> LaunchInterest {
        // Missing owners stay journaled until their next launch, even while paused.
        if inspecting || hasOverrides { return .catalog }
        guard managing else { return .none }
        if assignments.keys.contains(where: { !pinned.contains($0) }) ||
            sections.contains(where: { !$0.rule.isEmpty }) { return .catalog }
        return sections.contains { $0.policy == .running && !$0.triggers.isEmpty } ? .conditions : .none
    }

    func searchOnlyIDs(_ items: [BarItem]) -> Set<String> {
        let privateSections = Set(sections.lazy.filter { $0.policy == .searchOnly }.map(\.id))
        guard !privateSections.isEmpty else { return [] }
        var excluded = Set<String>()
        for (id, section) in assignments where privateSections.contains(section) && !pinned.contains(id) {
            excluded.insert(id)
        }
        for item in items where item.sectionID.map(privateSections.contains) == true {
            excluded.insert(item.id)
        }
        return excluded
    }

    func menuGroups(_ items: [BarItem]) -> [MenuGroup] {
        let grouped = Dictionary(grouping: arranged(items).filter(\.manageable), by: \.sectionID)
        var result: [MenuGroup] = []
        if let visible = grouped[nil] { result.append(MenuGroup(section: nil, items: visible)) }
        for section in sections where section.policy != .searchOnly {
            if let members = grouped[section.id] { result.append(MenuGroup(section: section, items: members)) }
        }
        return result
    }

    func placementItems(_ live: [BarItem], inactive: [String: InstalledIcon]) -> [BarItem] {
        guard !inactive.isEmpty else { return arranged(live) }
        let running = Set(live.map(\.id))
        var combined = live
        for (id, app) in inactive where !running.contains(id) {
            combined.append(BarItem(
                id: id, name: app.name, processIdentifier: 0, manageable: true, visible: false,
                sectionID: section(for: id, name: app.name)
            ))
        }
        combined.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return arranged(combined)
    }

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
            guard !section.rule.isEmpty else { return false }
            return section.keywords.contains { keyword in
                let term = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
                return !term
                    .isEmpty && (name.localizedStandardContains(term) || id.localizedStandardContains(term))
            }
        }?.id
    }

    func placementChanges(for draft: BarSection, items: [BarItem]) -> [(item: BarItem, destination: String?)] {
        guard let index = sections.firstIndex(where: { $0.id == draft.id }) else { return [] }
        var proposed = self
        proposed.sections[index].rule = draft.rule.trimmingCharacters(in: .whitespacesAndNewlines)
        return items.compactMap { item in
            guard item.manageable else { return nil }
            let next = proposed.section(for: item.id, name: item.name)
            guard next != item.sectionID else { return nil }
            return (item, sections.first { $0.id == next }?.name)
        }
    }

    mutating func remove(_ section: BarSection) {
        sections.removeAll { $0.id == section.id }
        assignments = assignments.filter { $0.value != section.id }
    }
}
