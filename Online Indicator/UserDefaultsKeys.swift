import Foundation

extension UserDefaults {

    enum Key: String {
        case refreshInterval    = "refreshInterval"
        case pingURL            = "pingURL"
        case showInternalIPv4   = "showInternalIPv4"
        case showInternalIPv6   = "showInternalIPv6"
        case notifyOnStatusChange = "notifyOnStatusChange"
        case fetchExternalInfo  = "fetchExternalInfo"
        case runSpeedTests      = "runSpeedTests"
        case outageHistory      = "outageHistory"         // [[start, end]] as seconds since 1970, newest first
        case globalShortcutEnabled = "globalShortcutEnabled"
        // Icon preferences — composite keys built as "<prefix>.<statusKey>" by IconPreferences.
        // The per-status suffix ("connected", "blocked", "noNetwork") is appended at runtime.
        case iconSymbolPrefix       = "iconSymbol"
        case iconColorPrefix        = "iconColor"
        case iconLabelPrefix        = "iconLabel"
        case iconLabelEnabledPrefix = "iconLabelEnabled"
    }

    func string(for key: Key) -> String? { string(forKey: key.rawValue) }
    func double(for key: Key) -> Double  { double(forKey: key.rawValue) }
    func bool(for key: Key) -> Bool      { bool(forKey: key.rawValue) }
    func bool(for key: Key, default defaultValue: Bool) -> Bool {
        object(for: key) == nil ? defaultValue : bool(for: key)
    }
    func data(for key: Key) -> Data?     { data(forKey: key.rawValue) }
    func object(for key: Key) -> Any?    { object(forKey: key.rawValue) }

    func set(_ value: Any?, for key: Key)  { set(value, forKey: key.rawValue) }
    func removeObject(for key: Key)        { removeObject(forKey: key.rawValue) }
}
