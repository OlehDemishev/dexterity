// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// The matching of a Library entry to an app is adapted and narrowed from Vorssaint
// (https://github.com/vorssaint/vorssaint-utils, commit a01525f, Services/Uninstall/UninstallerSupport.swift), GPL-3.0-or-later.

import Foundation

/// What of the user's Library belongs to an app that is being removed.
public enum AppLeftovers {
    public enum Match: Sendable, Equatable {
        /// Named by the app's identifier: chosen unless the user says otherwise.
        case exact
        /// Only looks like the app's: never chosen by itself.
        case related
    }

    /// Folders of `~/Library` whose direct entries are looked at.
    public static let folders = [
        "Application Support", "Caches", "Preferences", "Preferences/ByHost", "Logs", "Containers", "Application Scripts",
        "Saved Application State", "HTTPStorages", "WebKit", "Cookies", "LaunchAgents"
    ]

    /// Apps that are never offered: Apple's own and Dexterity.
    public static func mayRemove(bundleID: String?) -> Bool {
        guard let id = bundleID?.lowercased(), !id.isEmpty else { return false }
        return !id.hasPrefix("com.apple.") && id != "app.dexterity" && !id.hasPrefix("app.dexterity.")
    }

    static let suffixes = [".plist", ".savedstate", ".binarycookies"]

    public static func match(_ entry: String, bundleID: String, appName: String) -> Match? {
        guard !entry.hasPrefix("."), !entry.contains("/"), !bundleID.isEmpty else { return nil }
        let id = bundleID.lowercased()
        var name = entry.lowercased()
        if let suffix = suffixes.first(where: { name.hasSuffix($0) }) { name.removeLast(suffix.count) }
        if name == id || entry.lowercased() == id { return .exact }
        // A preference of one host: `<id>.<UUID>.plist`.
        if name.hasPrefix(id + "."), UUID(uuidString: String(name.dropFirst(id.count + 1))) != nil { return .exact }
        // Only a whole identifier has helpers: `com.vendor` would claim everything of the vendor.
        if id.split(separator: ".").count >= 3, name.hasPrefix(id + ".") { return .related }
        let wanted = token(appName)
        if wanted.count >= 3, token(name) == wanted { return .related }
        return nil
    }

    private static func token(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains))
    }
}
