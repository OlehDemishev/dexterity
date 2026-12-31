import Foundation

/// The shortcuts of an app's menus (#113, ADR-0057 points 5, 7 and 8), and the walk over the menus that collects them. Pure: the
/// menus are behind `MenuSource`. Titles are asked only for items that have a shortcut and for the menus that lead to them, and
/// live in the value that goes to the panel and nowhere else.

public struct MenuShortcutRow: Equatable, Sendable {
    /// The submenus that lead to the item, outermost first.
    public var path: [String]
    public var title: String
    public var keys: String
    /// Off right now: shown paler.
    public var enabled: Bool

    public init(path: [String] = [], title: String, keys: String, enabled: Bool = true) {
        self.path = path
        self.title = title
        self.keys = keys
        self.enabled = enabled
    }

    /// "Find ▸ Find Next".
    public var text: String { (path + [title]).joined(separator: " ▸ ") }
}

public struct MenuShortcutSection: Equatable, Sendable {
    public var title: String
    public var rows: [MenuShortcutRow]

    public init(title: String, rows: [MenuShortcutRow]) {
        self.title = title
        self.rows = rows
    }
}

public struct MenuShortcutList: Equatable, Sendable {
    public var menus: [MenuShortcutSection]
    /// False: reading stopped before the end.
    public var complete: Bool

    public init(menus: [MenuShortcutSection] = [], complete: Bool = true) {
        self.menus = menus
        self.complete = complete
    }

    public var isEmpty: Bool { menus.allSatisfy { $0.rows.isEmpty } }
}

/// What is known of one item without its title.
public struct MenuItemFacts<Node> {
    public var keys: MenuKeyFacts
    public var enabled: Bool
    /// The menu under it, if it opens one.
    public var submenu: Node?

    public init(keys: MenuKeyFacts = MenuKeyFacts(), enabled: Bool = true, submenu: Node? = nil) {
        self.keys = keys
        self.enabled = enabled
        self.submenu = submenu
    }
}

/// The app did not answer: no further question is put to it.
public struct MenuSourceDead: Error {
    public init() {}
}

/// The menus of one app, a question at a time.
public protocol MenuSource {
    associatedtype Node
    /// The items of the menu bar, the Apple menu first.
    func barItems() throws -> [Node]
    /// The menu under an item of the bar; nil: it has none.
    func menu(ofBarItem node: Node) throws -> Node?
    func items(of menu: Node) throws -> [Node]
    /// Several attributes at once; never the title. nil: this item says nothing.
    func facts(of item: Node) throws -> MenuItemFacts<Node>?
    func title(of node: Node) throws -> String?
}

public enum MenuWalker {
    /// Submenus deeper than this are not looked into.
    static let maxDepth = 5
    /// More items than this and the rest is left: the list is then not complete.
    public static let maxItems = 5000

    private struct Stopped: Error {}

    private struct Walk<Source: MenuSource> {
        let source: Source
        let isCancelled: () -> Bool
        let shouldStop: () -> Bool
        var items = 0

        /// Every question goes through here: no other is asked once the time is over.
        func ask<T>(_ question: () throws -> T) throws -> T {
            guard !isCancelled(), !shouldStop() else { throw Stopped() }
            return try question()
        }

        /// The title of a menu that leads to rows already read: asked also after the time ran out, never of an app that no
        /// longer answers, nor when nobody waits for the list any more.
        func name(of node: Source.Node, after failure: Error?) throws -> String? {
            guard !(failure is MenuSourceDead), !isCancelled() else { return nil }
            return try source.title(of: node)
        }

        /// The rows of `menu` are added to `rows` as they are found, so what came before a stop is kept.
        mutating func collect(_ menu: Source.Node, path: [String], depth: Int, into rows: inout [MenuShortcutRow]) throws {
            let source = self.source
            for item in try ask({ try source.items(of: menu) }) {
                items += 1
                guard items <= MenuWalker.maxItems else { throw Stopped() }
                guard let facts = try ask({ try source.facts(of: item) }) else { continue }
                if let submenu = facts.submenu {
                    guard depth < MenuWalker.maxDepth else { continue }
                    var below: [MenuShortcutRow] = []
                    var failure: Error?
                    do {
                        try collect(submenu, path: [], depth: depth + 1, into: &below)
                    } catch {
                        failure = error
                    }
                    if !below.isEmpty, let name = try name(of: item, after: failure), !name.isEmpty {
                        rows += below.map { row in
                            var row = row
                            row.path.insert(name, at: 0)
                            return row
                        }
                    }
                    if let failure { throw failure }
                } else if let keys = facts.keys.text, let title = try ask({ try source.title(of: item) }), !title.isEmpty {
                    rows.append(MenuShortcutRow(path: path, title: title, keys: keys, enabled: facts.enabled))
                }
            }
        }
    }

    /// Both are asked before every question. `isCancelled`: nobody waits any more, nothing else is asked. `shouldStop`: the time is
    /// over, and only the names that what was read needs are still asked for.
    public static func read<Source: MenuSource>(_ source: Source, appleMenu: Bool, isCancelled: @escaping () -> Bool = { false },
                                                shouldStop: @escaping () -> Bool) -> MenuShortcutList {
        var walk = Walk(source: source, isCancelled: isCancelled, shouldStop: shouldStop)
        var list = MenuShortcutList()
        do {
            let bar = try walk.ask { try source.barItems() }
            for (index, barItem) in bar.enumerated() where appleMenu || index > 0 {
                guard let menu = try walk.ask({ try source.menu(ofBarItem: barItem) }) else { continue }
                var rows: [MenuShortcutRow] = []
                var failure: Error?
                do {
                    try walk.collect(menu, path: [], depth: 1, into: &rows)
                } catch {
                    failure = error
                }
                // Also after the time ran out, if the app still answers: the rows need their menu's name.
                if !rows.isEmpty {
                    if let name = try walk.name(of: barItem, after: failure), !name.isEmpty { list.menus.append(MenuShortcutSection(title: name, rows: rows)) }
                }
                if let failure { throw failure }
            }
        } catch {
            list.complete = false
        }
        return list
    }
}
