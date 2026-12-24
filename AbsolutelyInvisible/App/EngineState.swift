import Foundation

enum EngineState: Equatable {
    case preparing, ready, permissionRequired, incompatibleSystem, recoveryRequired, busy, unavailable

    init(_ failure: Error) {
        switch failure as? SwitchStore.StoreError {
        case .missingAccess: self = .permissionRequired
        case .unsupportedFormat: self = .incompatibleSystem
        case .corruptJournal: self = .recoveryRequired
        case .writerBusy: self = .busy
        default: self = .unavailable
        }
    }

    var message: String? {
        switch self {
        case .preparing, .ready: nil
        case .permissionRequired: String(localized: "Control Center access is required.")
        case .incompatibleSystem: String(
                localized: "This Control Center format is not supported. No changes were made."
            )
        case .recoveryRequired: String(
                localized: "The recovery file is damaged. Check your menu bar settings before continuing."
            )
        case .busy: String(localized: "Another copy is managing the menu bar. Quit it and refresh.")
        case .unavailable: String(localized: "Menu bar changes paused. Refresh to check access and retry.")
        }
    }
}
