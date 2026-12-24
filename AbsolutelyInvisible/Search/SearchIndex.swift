import Foundation

struct SearchIndex {
    struct Entry: Identifiable {
        let item: BarItem
        let section: String?
        var id: String { item.id }
        private let name: Terms
        private let group: Terms?
        private let bundle: String

        init(item: BarItem, section: String?) {
            self.item = item
            self.section = section
            self.name = Terms(item.name)
            self.group = section.map(Terms.init)
            self.bundle = item.id.searchKey
        }

        fileprivate func rank(_ key: String) -> Int? {
            if name.literal == key { return 0 }
            if name.literal.hasPrefix(key) { return 1 }
            if name.literal.contains(key) { return 2 }
            if name.matchesLatin(key) { return 3 }
            if group?.literal.contains(key) == true || group?.matchesLatin(key) == true { return 4 }
            return bundle.contains(key) ? 5 : nil
        }
    }

    private struct Terms {
        let literal: String
        let latin: String
        let initials: String

        init(_ text: String) {
            self.literal = text.searchKey
            let words = text.utf8.allSatisfy { $0 < 128 } ? text : text.applyingTransform(
                .toLatin,
                reverse: false
            ) ?? text
            self.latin = words.searchKey
            self.initials = String(words.split { !$0.isLetter && !$0.isNumber }.compactMap(\.first)).searchKey
        }

        func matchesLatin(_ key: String) -> Bool {
            latin.contains(key) || initials.hasPrefix(key)
        }
    }

    private let entries: [Entry]

    init(items: [BarItem], sections: [BarSection]) {
        self.entries = items.map { item in
            Entry(item: item, section: sections.first { $0.id == item.sectionID }?.name)
        }
    }

    func matches(_ query: String) -> [Entry] {
        let key = query.searchKey
        guard !key.isEmpty else { return entries }
        // Swift's stable sort keeps the user's arranged order for equal matches.
        return entries.compactMap { entry in
            entry.rank(key).map { (rank: $0, entry: entry) }
        }.sorted { $0.rank < $1.rank }.map(\.entry)
    }
}

private extension String {
    var searchKey: String {
        folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .filter { !$0.isWhitespace && !$0.isPunctuation }
    }
}
