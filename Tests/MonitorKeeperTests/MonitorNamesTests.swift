import Foundation
import Testing

@testable import MonitorKeeper

private func withNames(_ body: (MonitorNames) throws -> Void) throws {
    let suite = "MonitorKeeperTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    try body(MonitorNames(defaults: defaults))
}

@Test func unnamedMonitorsUseTheirDefaultLabel() throws {
    try withNames { names in
        #expect(names.label(for: "A") == "A")
        #expect(names.label(for: Display.builtInSerial) == "Built-in")
        #expect(names.label(for: nil) == "no serial")
    }
}

@Test func renamingAffectsOnlyThatMonitor() throws {
    try withNames { names in
        names.rename("A", to: "  Coding \n")
        #expect(names.label(for: "A") == "Coding")
        #expect(names.label(for: "B") == "B")
    }
}

@Test func blankNameRestoresTheDefault() throws {
    try withNames { names in
        names.rename("A", to: "Coding")
        names.rename("A", to: "  ")
        #expect(names["A"] == nil)
        #expect(names.label(for: "A") == "A")
    }
}

@Test func summaryListsMonitorsLeftToRight() throws {
    try withNames { names in
        names.rename("B", to: "Coding")
        var layout: Layout = ["A": Origin(x: 0, y: 0), "B": Origin(x: -2560, y: 0)]
        #expect(names.summary(of: layout) == "Left: Coding, Right: A")
        layout[Display.builtInSerial] = Origin(x: 2560, y: 0)
        #expect(names.summary(of: layout) == "1: Coding, 2: A, 3: Built-in")
    }
}
