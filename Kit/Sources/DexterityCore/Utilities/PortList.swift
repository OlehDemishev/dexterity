// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint
// The reading of `lsof` is adapted from Vorssaint (https://github.com/vorssaint/vorssaint-utils, commit a01525f,
// Services/PortManager/PortManagerSupport.swift), GPL-3.0-or-later.

import Foundation

/// A port a program of this Mac waits on.
public struct PortEntry: Identifiable, Equatable, Sendable {
    public let port: Int
    /// TCP or UDP.
    public let protocolName: String
    public let address: String
    public let pid: Int32
    public let processName: String

    public var id: String { "\(protocolName)-\(port)-\(pid)-\(address)" }

    public init(port: Int, protocolName: String, address: String, pid: Int32, processName: String) {
        (self.port, self.protocolName, self.address, self.pid, self.processName) = (port, protocolName, address, pid, processName)
    }

    /// Bound to every interface: other computers of the network can reach it unless a firewall stops them.
    public var listensOnAllInterfaces: Bool {
        guard let separator = address.lastIndex(of: ":") else { return false }
        var host = address[..<separator]
        if host.hasPrefix("["), host.hasSuffix("]") { host = host.dropFirst().dropLast() }
        return host == "*" || host == "0.0.0.0" || host == "::"
    }

    /// Where a browser on this Mac would reach it; nil for UDP.
    public var browserURL: URL? {
        guard protocolName == "TCP", (1...65535).contains(port), let separator = address.lastIndex(of: ":") else { return nil }
        var components = URLComponents()
        components.scheme = "http"
        switch String(address[..<separator]) {
        case "": return nil
        case "*": components.host = "localhost"
        case "0.0.0.0": components.host = "127.0.0.1"
        case "[::]", "::": components.host = "[::1]"
        case let host: components.host = host
        }
        components.port = port
        return components.url
    }
}

public enum PortList {
    /// TCP listeners and bound UDP sockets (UDP has no listening state).
    public static let lsofArguments = ["-nP", "+c0", "-iTCP", "-sTCP:LISTEN", "-iUDP", "-F", "pcnPT"]

    public static func parse(_ text: String) -> [PortEntry] {
        var name = "", pid: Int32 = 0, proto = "TCP"
        var rows: [PortEntry] = []
        var seen = Set<String>()
        for line in text.split(separator: "\n") {
            guard let type = line.first else { continue }
            let value = String(line.dropFirst())
            switch type {
            case "p": pid = Int32(value) ?? 0
            case "c": name = value
            case "P": proto = value
            case "n":
                // A connected socket names its peer after "->": it waits for nobody.
                guard pid > 0, !value.contains("->"), let last = value.split(separator: ":").last, let port = Int(last), port > 0
                else { continue }
                let entry = PortEntry(port: port, protocolName: proto, address: value, pid: pid, processName: name)
                if seen.insert(entry.id).inserted { rows.append(entry) }
            default: continue
            }
        }
        return rows.sorted { ($0.port, $0.processName, $0.id) < ($1.port, $1.processName, $1.id) }
    }

    public static func found(_ entries: [PortEntry], query: String) -> [PortEntry] {
        let wanted = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return entries }
        return entries.filter {
            "\($0.port) \($0.processName) \($0.pid) \($0.address)".localizedCaseInsensitiveContains(wanted)
        }
    }
}
