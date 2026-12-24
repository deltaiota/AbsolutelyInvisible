import Defaults
import Foundation

extension Defaults.Keys {
    static let globalSearch = Key<Bool>("globalSearch", default: false)
    static let showSettingsInspector = Key<Bool>("showSettingsInspector", default: true)
    /// Older builds store a JSON blob, not a property-list dictionary.
    static let layout = Key<Data?>("layout")
    static let recentMenus = Key<[String]>("recentMenus", default: [])
}
