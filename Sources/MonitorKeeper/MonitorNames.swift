import Foundation

/// Names the user has given monitors. Keyed by serial, so a name follows the
/// physical monitor rather than its position.
struct MonitorNames {
    private static let key = "monitorNames"

    var defaults = UserDefaults.standard

    subscript(serial: String) -> String? {
        (defaults.dictionary(forKey: Self.key) as? [String: String])?[serial]
    }

    /// A blank name goes back to the default one.
    func rename(_ serial: String, to name: String) {
        var names = defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:]
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        names[serial] = trimmed.isEmpty ? nil : trimmed
        defaults.set(names, forKey: Self.key)
    }

    func label(for serial: String?) -> String {
        guard let serial else { return "no serial" }
        return self[serial] ?? Self.defaultLabel(for: serial)
    }

    static func defaultLabel(for serial: String) -> String {
        serial == Display.builtInSerial ? "Built-in" : serial
    }
}
