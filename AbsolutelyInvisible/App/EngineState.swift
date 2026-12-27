import Foundation

enum Management {
    case active, pausing, paused, resuming, failed
    var restores: Bool { self != .active && self != .resuming }
    var busy: Bool { self == .pausing || self == .resuming }
    var title: String {
        switch self {
        case .active: String(localized: "Pause Management")
        case .paused: String(localized: "Resume Management")
        case .pausing: String(localized: "Restoring Icons…")
        case .resuming: String(localized: "Resuming Management…")
        case .failed: String(localized: "Retry Restoring Icons")
        }
    }
}

enum EngineState: Equatable {
    case preparing, ready, permissionRequired, incompatibleSystem, recoveryRequired, busy, unavailable, diskFull

    init(_ failure: Error) {
        if (failure as? CocoaError)?.code == .fileWriteOutOfSpace || (failure as? POSIXError)?.code == .ENOSPC {
            self = .diskFull
            return
        }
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
        case .diskFull: String(localized: "Free up disk space, then refresh to retry menu bar changes.")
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
