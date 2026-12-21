import AppKit
import ColorSync

/// Screen numbers identify a live connection. Keep map choices under the
/// display UUID so rearranging screens or changing the primary is harmless.
struct DisplayInfo: Identifiable, Equatable {
    let id: String
    let name: String
    let frame: CGRect
    let scale: CGFloat
    /// Millimeters of visible image in the current orientation.
    var physicalSize: CGSize?
    var isRotated = false

    static func orientedSize(_ millimeters: CGSize, for frame: CGRect) -> CGSize? {
        guard DisplayPreferences.isValidSize(millimeters) else { return nil }
        // Drivers may return either the native panel dimensions or dimensions
        // already rotated. Match the axes to the current desktop just once.
        if (frame.width < frame.height) != (millimeters.width < millimeters.height) {
            return CGSize(width: millimeters.height, height: millimeters.width)
        }
        return millimeters
    }

    @MainActor static var current: [Self] {
        let screens = NSScreen.screens
        var result = [Self]()
        for screen in screens {
            // Mirrors share a single drawable desktop.
            guard !result.contains(where: { $0.frame == screen.frame }) else { continue }
            let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            let displayID = number?.uint32Value ?? kCGNullDirectDisplay
            let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue()
            var key = uuid.map { CFUUIDCreateString(nil, $0) as String } ?? "display-\(displayID)"
            // Some adapters report the same hardware identity on multiple ports.
            if result.contains(where: { $0.id == key }) { key += "-\(displayID)" }
            let size = orientedSize(CGDisplayScreenSize(displayID), for: screen.frame)
            let quarterTurns = Int((CGDisplayRotation(displayID) / 90).rounded())
            result.append(Self(id: key, name: screen.localizedName, frame: screen.frame,
                               scale: screen.backingScaleFactor, physicalSize: size,
                               isRotated: !quarterTurns.isMultiple(of: 2)))
        }
        return result
    }
}
