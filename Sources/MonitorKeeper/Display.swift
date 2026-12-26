import CoreGraphics
import Foundation
import IOKit

struct AppError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct Origin: Codable, Equatable {
    var x: Int32
    var y: Int32
}

/// A connected display, identified by its physical serial. macOS identifies
/// identical monitors by connection path, which can change on every dock
/// connection.
struct Display {
    static let builtInSerial = "builtin"

    let id: CGDirectDisplayID
    /// Nil when macOS doesn't expose one.
    let serial: String?
    let bounds: CGRect

    var origin: Origin { Origin(x: Int32(bounds.minX), y: Int32(bounds.minY)) }
    var isMain: Bool { CGDisplayIsMain(id) != 0 }

    /// Active displays, ordered left to right.
    static func active() -> [Display] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(16, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count))
            .map { Display(id: $0, serial: readSerial($0), bounds: CGDisplayBounds($0)) }
            .sorted { ($0.bounds.minX, $0.bounds.minY) < ($1.bounds.minX, $1.bounds.minY) }
    }

    /// Moves all the given displays in a single change.
    static func move(_ moves: [(CGDirectDisplayID, Origin)]) throws {
        var config: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&config) == .success else {
            throw AppError("macOS refused to start a display change.")
        }
        for (id, target) in moves {
            guard CGConfigureDisplayOrigin(config, id, target.x, target.y) == .success else {
                CGCancelDisplayConfiguration(config)
                throw AppError("macOS refused to move a display.")
            }
        }
        let result = CGCompleteDisplayConfiguration(config, .permanently)
        guard result == .success else {
            throw AppError("The display change failed (error \(result.rawValue)).")
        }
    }

    // MARK: Serial lookup

    private typealias InfoFunction =
        @convention(c) (CGDirectDisplayID) -> Unmanaged<CFDictionary>?

    /// Private CoreDisplay call; the only link from a CGDirectDisplayID to its
    /// IORegistry entry on Apple silicon.
    private static let displayInfo: InfoFunction? = {
        let path = "/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay"
        guard let handle = dlopen(path, RTLD_NOW),
              let symbol = dlsym(handle, "CoreDisplay_DisplayCreateInfoDictionary")
        else { return nil }
        return unsafeBitCast(symbol, to: InfoFunction.self)
    }()

    private static func readSerial(_ id: CGDirectDisplayID) -> String? {
        if CGDisplayIsBuiltin(id) != 0 { return builtInSerial }
        guard let info = displayInfo?(id)?.takeRetainedValue() as? [String: Any],
              let location = info["IODisplayLocation"] as? String
        else { return nil }

        let entry = IORegistryEntryCopyFromPath(kIOMainPortDefault, location as CFString)
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }

        let attributes = IORegistryEntryCreateCFProperty(
            entry, "DisplayAttributes" as CFString, kCFAllocatorDefault, 0
        )?.takeRetainedValue() as? [String: Any]
        let product = attributes?["ProductAttributes"] as? [String: Any]
        // The numeric SerialNumber is 0 on some monitors, so use the text one.
        guard let serial = product?["AlphanumericSerialNumber"] as? String, !serial.isEmpty
        else { return nil }
        return serial
    }
}
