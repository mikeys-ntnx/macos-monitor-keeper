import CoreGraphics
import Foundation
import Testing

@testable import MonitorKeeper

private func display(_ serial: String?, x: Double) -> Display {
    Display(id: 1, serial: serial, bounds: CGRect(x: x, y: 0, width: 2560, height: 1440))
}

private func withStore(_ body: (LayoutStore) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("MonitorKeeperTests-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(LayoutStore(url: folder.appendingPathComponent("layouts.json")))
}

@Test func nothingSavedInitially() throws {
    try withStore { store in
        let saved = try store.saved(for: ["A": Origin(x: 0, y: 0)])
        #expect(saved == nil)
    }
}

@Test func swappedMonitorsFindTheSavedArrangement() throws {
    let good = try #require(LayoutStore.currentLayout([display("A", x: 0), display("B", x: 2560)]))
    let swapped = try #require(LayoutStore.currentLayout([display("B", x: 0), display("A", x: 2560)]))
    #expect(good != swapped)
    try withStore { store in
        try store.save(good)
        #expect(try store.saved(for: swapped) == good)
    }
}

@Test func savingAgainReplacesTheArrangement() throws {
    let first: Layout = ["A": Origin(x: 0, y: 0), "B": Origin(x: 2560, y: 0)]
    let second: Layout = ["A": Origin(x: 0, y: 0), "B": Origin(x: -2560, y: 0)]
    try withStore { store in
        try store.save(first)
        try store.save(second)
        #expect(try store.saved(for: first) == second)
    }
}

@Test func lidOpenAndClosedAreSeparate() throws {
    let closed: Layout = ["A": Origin(x: 0, y: 0), "B": Origin(x: 2560, y: 0)]
    var open = closed
    open[Display.builtInSerial] = Origin(x: 5120, y: 0)
    try withStore { store in
        try store.save(closed)
        #expect(try store.saved(for: open) == nil)
        try store.save(open)
        #expect(try store.saved(for: closed) == closed)
        #expect(try store.saved(for: open) == open)
    }
}

@Test func ambiguousDisplaysAreRefused() {
    #expect(LayoutStore.currentLayout([]) == nil)
    #expect(LayoutStore.currentLayout([display("A", x: 0), display(nil, x: 2560)]) == nil)
    #expect(LayoutStore.currentLayout([display("A", x: 0), display("A", x: 2560)]) == nil)
}

@Test func corruptFileIsAnErrorAndIsNotOverwritten() throws {
    try withStore { store in
        try FileManager.default.createDirectory(
            at: store.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: store.url)
        #expect(throws: (any Error).self) { try store.save(["A": Origin(x: 0, y: 0)]) }
        #expect(try String(contentsOf: store.url, encoding: .utf8) == "not json")
    }
}
