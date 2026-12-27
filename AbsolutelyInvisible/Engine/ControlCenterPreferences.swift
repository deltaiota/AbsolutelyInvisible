import CoreFoundation
import Darwin
import Foundation

struct ControlCenterPreferences {
    private typealias StoreError = SwitchStore.StoreError
    private typealias Read = @convention(c) (CFString, CFString, CFString, CFString, CFString)
        -> Unmanaged<CFPropertyList>?
    private typealias Write = @convention(c) (CFString, CFPropertyList, CFString, CFString, CFString, CFString)
        -> Void
    private typealias Flush = @convention(c) (CFString, CFString, CFString, CFString) -> DarwinBoolean
    let readValue: () throws -> Data
    let replaceValue: (Data, Data) throws -> Void

    static func decodeValue(_ value: Any?) throws -> Data {
        guard let value else { throw StoreError.missingAccess }
        guard let data = value as? Data else { throw StoreError.unsupportedFormat }
        return data
    }

    init() throws {
        guard let library = dlopen(nil, RTLD_NOW),
              let readSymbol = dlsym(library, "_CFPreferencesCopyValueWithContainer"),
              let writeSymbol = dlsym(library, "_CFPreferencesSetValueWithContainer"),
              let synchronizeSymbol = dlsym(library, "_CFPreferencesSynchronizeWithContainer") else {
            throw StoreError.unsupportedFormat
        }
        let copyValue = unsafeBitCast(readSymbol, to: Read.self)
        let setValue = unsafeBitCast(writeSymbol, to: Write.self)
        let flush = unsafeBitCast(synchronizeSymbol, to: Flush.self)
        let domain = "group.com.apple.controlcenter" as CFString
        let key = "trackedApplications" as CFString
        let container =
            (NSHomeDirectory() + "/Library/Group Containers/group.com.apple.controlcenter") as CFString
        let user = kCFPreferencesCurrentUser
        let host = kCFPreferencesAnyHost

        let readValue: () throws -> Data = {
            guard flush(domain, user, host, container).boolValue else { throw StoreError.missingAccess }
            return try Self.decodeValue(copyValue(key, domain, user, host, container)?.takeRetainedValue())
        }
        self.readValue = readValue
        self.replaceValue = { expected, replacement in
            guard try readValue() == expected else { throw StoreError.concurrentChange }
            setValue(key, replacement as CFData, domain, user, host, container)
            guard flush(domain, user, host, container).boolValue else { throw StoreError.rejected }
            guard try readValue() == replacement else { throw StoreError.concurrentChange }
        }
    }
}
