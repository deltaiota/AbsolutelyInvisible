import Defaults
import Foundation

extension Defaults.Keys {
    static let managementPaused = Key<Bool>("managementPaused", default: false)
    static let globalSearch = Key<Bool>("globalSearch", default: false)
    static let showSettingsInspector = Key<Bool>("showSettingsInspector", default: true)
    /// Older builds store a JSON blob, not a property-list dictionary.
    static let layout = Key<Data?>("layout")
    static let menuUsage = Key<MenuUsage?>("menuUsage")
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
