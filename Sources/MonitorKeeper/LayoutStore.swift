import Foundation

/// Display serial -> position.
typealias Layout = [String: Origin]

/// Saved arrangements, one per set of connected displays (lid open, closed...).
struct LayoutStore {
    static let defaultURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/MonitorKeeper/layouts.json")

    var url = defaultURL

    /// Nil unless every display has a distinct serial, so we never guess.
    static func currentLayout(_ displays: [Display]) -> Layout? {
        var layout: Layout = [:]
        for display in displays {
            guard let serial = display.serial, layout[serial] == nil else { return nil }
            layout[serial] = display.origin
        }
        return layout.isEmpty ? nil : layout
    }

    /// The arrangement saved for the same set of displays as `layout`.
    func saved(for layout: Layout) throws -> Layout? {
        try load()[Self.key(layout)]
    }

    func save(_ layout: Layout) throws {
        var all = try load()
        all[Self.key(layout)] = layout
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(all).write(to: url, options: .atomic)
    }

    private static func key(_ layout: Layout) -> String {
        layout.keys.sorted().joined(separator: "+")
    }

    private func load() throws -> [String: Layout] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [:] }
        return try JSONDecoder().decode([String: Layout].self, from: Data(contentsOf: url))
    }
}
