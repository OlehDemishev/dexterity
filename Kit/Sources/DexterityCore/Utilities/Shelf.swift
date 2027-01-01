import Foundation

/// The files put aside on the Shelf (ADR-0075): references only, in memory. Taking one off never touches the file.
public struct Shelf: Equatable, Sendable {
    public static let limit = 100
    public private(set) var files: [URL] = []

    public init() {}

    /// Files of this Mac only; one that is there already stays where it is.
    public mutating func add(_ urls: [URL]) {
        for url in urls where url.isFileURL && files.count < Self.limit {
            let file = url.standardizedFileURL
            if !files.contains(file) { files.append(file) }
        }
    }

    public mutating func remove(_ url: URL) { files.removeAll { $0 == url } }
    public mutating func clear() { files = [] }
}
