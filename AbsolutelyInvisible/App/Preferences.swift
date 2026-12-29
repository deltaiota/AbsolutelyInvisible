import Defaults
import Foundation

extension Defaults.Keys {
    static let statusIcon = Key<StatusIcon>("statusIcon", default: .standard)
    static let hasPickedSection = Key<Bool>("hasPickedSection", default: false)
    static let exclusiveSection = Key<Bool>("exclusiveSection", default: false)
    static let managementPaused = Key<Bool>("managementPaused", default: false)
    static let globalSearch = Key<Bool>("globalSearch", default: false)
    static let showSettingsInspector = Key<Bool>("showSettingsInspector", default: true)
    /// Older builds store a JSON blob, not a property-list dictionary.
    static let layout = Key<Data?>("layout")
    static let menuUsage = Key<MenuUsage?>("menuUsage")
    // Older history included apps with only a Control Center preference, not an observed icon.
    static let knownIcons = Key<Set<String>?>("observedMenuIcons")
}

enum StatusIcon: String, CaseIterable, Defaults.Serializable {
    case standard, invisible, collapse

    var symbol: String {
        switch self {
        case .standard: "chevron.backward.chevron.backward.dotted"
        case .invisible: "eye.slash"
        case .collapse: "chevron.compact.down"
        }
    }

    var title: String {
        switch self {
        case .standard: settingsText("Default")
        case .invisible: settingsText("Invisible")
        case .collapse: settingsText("Collapse")
        }
    }
}

extension MenuUsage: Defaults.Serializable {
    static func load() -> Self {
        if let usage = Defaults[.menuUsage] { return usage }
        let legacy = Defaults.Key<[String]>("recentMenus", default: [])
        let recent = Defaults[legacy]
        guard !recent.isEmpty else { return Self() }
        let usage = Self(recent: recent)
        Defaults[.menuUsage] = usage
        Defaults.reset(legacy)
        return usage
    }
}
