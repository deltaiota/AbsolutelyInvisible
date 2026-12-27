import Foundation
import Fuse

final class SearchIndex {
    static func refreshedSelection(_ id: String?, from previous: [Entry], to current: [Entry]) -> String? {
        guard !previous.isEmpty else { return current.first?.id }
        guard let id, let old = previous.first(where: { $0.id == id }) else { return nil }
        return current.first { $0.id == id && $0.item.processIdentifier == old.item.processIdentifier }?.id
    }

    struct Entry: Identifiable {
        let item: BarItem
        let section: String?
        var id: String { item.id }

        fileprivate let score: Double
        fileprivate let name: Terms
        fileprivate let group: Terms?
        fileprivate let bundle: String
        fileprivate let fuzzyFields: [FuzzyField]

        fileprivate init(
            item: BarItem,
            section: String?,
            name: Terms,
            group: Terms?,
            bundle: String,
            score: Double
        ) {
            self.score = score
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

        init(_ text: String, indexing: Bool = true) {
            self.literal = text.searchKey
            let words = text.utf8.allSatisfy { $0 < 128 }
                ? text
                : text.applyingTransform(.toLatin, reverse: false) ?? text
            self.latin = words == text ? literal : words.searchKey
            self.initials = indexing ? words.searchInitials : ""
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

    func releaseResults() {
        entries.removeAll()
    }

    func update(items: [BarItem], sections: [BarSection], scores: [String: Double] = [:]) {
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
                bundle: cached.bundle,
                score: group?.searchOnly == true ? 0 : scores[item.id, default: 0]
            ))
        }

        groupCache = nextGroups
        itemCache = nextItems
        entries = nextEntries
    }

    func matches(_ query: String) -> [Entry] {
        if query.isEmpty { return emptyQueryEntries() }
        let terms = Terms(query, indexing: false)
        guard !terms.literal.isEmpty else { return emptyQueryEntries() }

        let patterns = terms.keys.compactMap { key -> Fuse.Pattern? in
            guard key.count <= Self.maxFuzzyPatternLength else { return nil }
            return fuse.createPattern(from: key)
        }

        var ranked: [Ranked] = []
        ranked.reserveCapacity(entries.count)
        for entry in entries {
            let direct = entry.directRank(for: terms)
            let fuzzy = direct == nil ? fuzzyScore(entry, patterns: patterns) : nil
            if direct != nil || fuzzy != nil {
                ranked.append(Ranked(entry: entry, direct: direct, fuzzy: fuzzy))
            }
        }

        ranked.sort { lhs, rhs in
            switch (lhs.direct, rhs.direct) {
            case let (left?, right?):
                return left == right ? lhs.entry.score > rhs.entry.score : left < right
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            case (nil, nil):
                let left = lhs.fuzzy ?? 1
                let right = rhs.fuzzy ?? 1
                return left == right ? lhs.entry.score > rhs.entry.score : left < right
            }
        }
        return ranked.map(\.entry)
    }

    private func emptyQueryEntries() -> [Entry] {
        entries.lazy.filter { entry in
            guard let group = entry.item.sectionID else { return true }
            return self.groupCache[group]?.searchOnly != true
        }.sorted { lhs, rhs in
            if lhs.item.visible != rhs.item.visible { return !lhs.item.visible }
            return lhs.score > rhs.score
        }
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
    var searchInitials: String {
        var result = ""
        var previous: Character?
        for index in indices {
            let character = self[index]
            guard character.isLetter || character.isNumber else {
                previous = nil
                continue
            }
            // Split both MenuBar and PDFReader without splitting the acronym itself.
            if previous == nil || (character.isUppercase &&
                (previous?.isUppercase != true || self[self.index(after: index)...].first?.isLowercase == true)) {
                result.append(character)
            }
            previous = character
        }
        return result.searchKey
    }

    var searchKey: String {
        folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        ).filter { !$0.isWhitespace && !$0.isPunctuation }
    }
}
