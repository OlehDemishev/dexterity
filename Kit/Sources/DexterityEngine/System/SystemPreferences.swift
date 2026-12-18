import Foundation
import DexterityCore

/// Reads other apps' preferences, read-only (#7). Behind a protocol so tests never read the real Mac's
/// settings; `EngineDependencies.live` uses `SystemPreferencesReader`. Nothing here ever writes.
protocol SystemPreferencesReading {
    /// The values of `keys` in `domain`. Missing keys are left out; nil if none of them exists.
    func values(domain: String, keys: [String]) -> [String: PreferenceValue]?
}

extension SystemPreferencesReading {
    /// What `SystemGestureMap` needs: only its own keys, never a whole domain.
    func trackpadPreferences() -> TrackpadPreferences {
        TrackpadPreferences(
            builtIn: values(domain: SystemGestureMap.builtInDomain, keys: SystemGestureMap.trackpadKeys),
            bluetooth: values(domain: SystemGestureMap.bluetoothDomain, keys: SystemGestureMap.trackpadKeys),
            dock: values(domain: SystemGestureMap.dockDomain, keys: SystemGestureMap.dockKeys) ?? [:],
            global: values(domain: SystemGestureMap.globalDomain, keys: SystemGestureMap.globalKeys) ?? [:]
        )
    }
}

/// The current user's preferences through CFPreferences (the app is not sandboxed).
struct SystemPreferencesReader: SystemPreferencesReading {
    func values(domain: String, keys: [String]) -> [String: PreferenceValue]? {
        // NSGlobalDomain is every application's domain to CFPreferences (#56).
        let app = domain == SystemGestureMap.globalDomain ? kCFPreferencesAnyApplication : domain as CFString
        // Drop what this process may have cached, so a change in System Settings shows up. Reading only.
        CFPreferencesAppSynchronize(app)
        var result: [String: PreferenceValue] = [:]
        for key in keys {
            // Not CFPreferencesCopyAppValue: that also looks in the global domain, so one key set there would
            // make a trackpad that was never set up look set up.
            let user = kCFPreferencesCurrentUser
            guard let value = CFPreferencesCopyValue(key as CFString, app, user, kCFPreferencesCurrentHost)
                ?? CFPreferencesCopyValue(key as CFString, app, user, kCFPreferencesAnyHost)
            else { continue }
            result[key] = Self.convert(value)
        }
        return result.isEmpty ? nil : result
    }

    /// Numbers and booleans as numbers, a string holding a whole number too; anything else is unknown.
    static func convert(_ value: CFPropertyList) -> PreferenceValue {
        let type = CFGetTypeID(value)
        if type == CFBooleanGetTypeID(), let flag = value as? Bool {
            return .number(flag ? 1 : 0)
        }
        if type == CFNumberGetTypeID(), let number = value as? NSNumber {
            let double = number.doubleValue
            guard double.isFinite, double == double.rounded(), abs(double) < 1e9 else { return .other }
            return .number(Int(double))
        }
        if type == CFStringGetTypeID(), let string = value as? String,
           let number = Int(string.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return .number(number)
        }
        return .other
    }
}
