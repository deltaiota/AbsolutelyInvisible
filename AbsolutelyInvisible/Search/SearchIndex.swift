import Foundation
import Fuse

final class SearchIndex {
    struct Entry: Identifiable {
        let item: BarItem
        let section: String?
        var id: String { item.id }

        fileprivate let name: Terms
        fileprivate let group: Terms?
        fileprivate let bundle: String
        fileprivate let fuzzyFields: [FuzzyField]

        fileprivate init(item: BarItem, section: String?, name: Terms, group: Terms?, bundle: String) {
            self.item = item
            self.section = section
            self.name = name
            self.group = group
            self.bundle = bundle

            var fields: [FuzzyField] = []
            fields.reserveCapacity(7)
            fields.appendUnique(name.literal, penalty: 0)
            fields.appendUnique(name.latin, penalty: 0.03)
            fields.appendUnique(name.initials, penalty: 0.08)
            if let group {
                fields.appendUnique(group.literal, penalty: 0.15)
                fields.appendUnique(group.latin, penalty: 0.18)
                fields.appendUnique(group.initials, penalty: 0.2)
            }
            fields.appendUnique(bundle, penalty: 0.22)
            self.fuzzyFields = fields
        }

        fileprivate func directRank(for query: Terms) -> Int? {
            var best: Int?
            best = bestRank(best, candidate: name.literal, queries: query.keys, base: 0)
            best = bestRank(best, candidate: name.latin, queries: query.keys, base: 10)
            best = bestRank(best, candidate: name.initials, queries: query.keys, base: 20)
            if let group {
                best = bestRank(best, candidate: group.literal, queries: query.keys, base: 30)
                best = bestRank(best, candidate: group.latin, queries: query.keys, base: 40)
                best = bestRank(best, candidate: group.initials, queries: query.keys, base: 50)
            }
            return bestRank(best, candidate: bundle, queries: query.keys, base: 60)
        }
    }

    private struct ItemCache {
        let name: String
        let terms: Terms
        let bundle: String
    }

    private struct GroupCache {
        let name: String
        let terms: Terms
        let searchOnly: Bool
    }

    fileprivate struct Terms {
        let literal: String
        let latin: String
        let initials: String
        let keys: [String]

        init(_ text: String) {
            self.literal = text.searchKey
            let words = text.utf8.allSatisfy { $0 < 128 }
                ? text
                : text.applyingTransform(.toLatin, reverse: false) ?? text
            self.latin = words.searchKey
            self.initials = String(words.split { !$0.isLetter && !$0.isNumber }.compactMap(\.first)).searchKey
            self.keys = literal == latin || latin.isEmpty ? [literal] : [literal, latin]
        }
    }

    fileprivate struct FuzzyField {
        let value: String
        let penalty: Double
    }

    private struct Ranked {
        let entry: Entry
        let direct: Int?
        let fuzzy: Double?
        let order: Int
    }

    private static let maxFuzzyPatternLength = 32
    private let fuse = Fuse(
        location: 0,
        distance: 1000,
        threshold: 0.38,
        maxPatternLength: 32,
        isCaseSensitive: true
    )
    private var itemCache: [String: ItemCache] = [:]
    private var groupCache: [UUID: GroupCache] = [:]
    private var entries: [Entry] = []
    private var recentRanks: [String: Int] = [:]

    func releaseResults() {
        entries.removeAll()
    }

    func update(items: [BarItem], sections: [BarSection], recent: [String]) {
        var nextGroups: [UUID: GroupCache] = [:]
        nextGroups.reserveCapacity(sections.count)
        for section in sections {
            let cached = groupCache[section.id]
            let terms = cached.flatMap { $0.name == section.name ? $0.terms : nil } ?? Terms(section.name)
            nextGroups[section.id] = GroupCache(
                name: section.name,
                terms: terms,
                searchOnly: section.policy == .searchOnly
            )
        }

        var nextItems: [String: ItemCache] = [:]
        nextItems.reserveCapacity(items.count)
        var nextEntries: [Entry] = []
        nextEntries.reserveCapacity(items.count)
        for item in items {
            let cached: ItemCache = if let existing = itemCache[item.id], existing.name == item.name {
                existing
            } else {
                ItemCache(name: item.name, terms: Terms(item.name), bundle: item.id.searchKey)
            }
            nextItems[item.id] = cached

            let group = item.sectionID.flatMap { nextGroups[$0] }
            nextEntries.append(Entry(
                item: item,
                section: group?.name,
                name: cached.terms,
                group: group?.terms,
                bundle: cached.bundle
            ))
        }

        var nextRecent: [String: Int] = [:]
        nextRecent.reserveCapacity(recent.count)
        for (rank, id) in recent.enumerated() where nextRecent[id] == nil {
            nextRecent[id] = rank
        }

        groupCache = nextGroups
        itemCache = nextItems
        entries = nextEntries
        recentRanks = nextRecent
    }

    func matches(_ query: String) -> [Entry] {
        let terms = Terms(query)
        guard !terms.literal.isEmpty else { return emptyQueryEntries() }

        let patterns = terms.keys.compactMap { key -> Fuse.Pattern? in
            guard key.count <= Self.maxFuzzyPatternLength else { return nil }
            return fuse.createPattern(from: key)
        }

        var ranked: [Ranked] = []
        ranked.reserveCapacity(entries.count)
        for (order, entry) in entries.enumerated() {
            let direct = entry.directRank(for: terms)
            let fuzzy = direct == nil ? fuzzyScore(entry, patterns: patterns) : nil
            if direct != nil || fuzzy != nil {
                ranked.append(Ranked(entry: entry, direct: direct, fuzzy: fuzzy, order: order))
            }
        }

        ranked.sort { lhs, rhs in
            switch (lhs.direct, rhs.direct) {
            case let (left?, right?):
                return left == right ? lhs.order < rhs.order : left < right
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                let left = lhs.fuzzy ?? 1
                let right = rhs.fuzzy ?? 1
                return left == right ? lhs.order < rhs.order : left < right
            }
        }
        return ranked.map(\.entry)
    }

    private func emptyQueryEntries() -> [Entry] {
        entries.lazy.filter { entry in
            guard let group = entry.item.sectionID else { return true }
            return self.groupCache[group]?.searchOnly != true
        }.enumerated().sorted { lhs, rhs in
            let left = emptyRank(lhs.element, order: lhs.offset)
            let right = emptyRank(rhs.element, order: rhs.offset)
            return left.group == right.group
                ? left.order < right.order
                : left.group < right.group
        }.map(\.element)
    }

    private func emptyRank(_ entry: Entry, order: Int) -> (group: Int, order: Int) {
        if !entry.item.visible, let rank = recentRanks[entry.id] {
            return (0, rank)
        }
        return entry.item.visible ? (2, order) : (1, order)
    }

    private func fuzzyScore(_ entry: Entry, patterns: [Fuse.Pattern]) -> Double? {
        var best: Double?
        for pattern in patterns {
            for field in entry.fuzzyFields {
                guard let result = fuse.search(pattern, in: field.value) else { continue }
                let score = result.score + field.penalty
                if best == nil || score < best! { best = score }
            }
        }
        return best
    }
}

private func bestRank(
    _ current: Int?,
    candidate: String,
    queries: [String],
    base: Int
) -> Int? {
    guard !candidate.isEmpty else { return current }
    var best = current
    for query in queries where !query.isEmpty {
        let quality: Int? = if candidate == query {
            0
        } else if candidate.hasPrefix(query) {
            1
        } else if candidate.contains(query) {
            2
        } else {
            nil
        }
        if let quality {
            let rank = base + quality
            if best == nil || rank < best! { best = rank }
        }
    }
    return best
}

private extension [SearchIndex.FuzzyField] {
    mutating func appendUnique(_ value: String, penalty: Double) {
        guard !value.isEmpty, !contains(where: { $0.value == value }) else { return }
        append(.init(value: value, penalty: penalty))
    }
}

private extension String {
    var searchKey: String {
        folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        ).filter { !$0.isWhitespace && !$0.isPunctuation }
    }
}
