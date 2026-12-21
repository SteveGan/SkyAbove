import Foundation

/// Keep incomplete edits out of the live map until every connected display is valid.
struct DisplayCalibrationDraft {
    struct Entry: Identifiable {
        let display: DisplayInfo
        let number: Int
        var id: String { display.id }
        let format: FloatingPointFormatStyle<Double>
        private var originalSize: CGSize?
        private(set) var automatic: Bool
        var width: String { didSet { automatic = false } }
        var height: String { didSet { automatic = false } }

        init(display: DisplayInfo, number: Int, manual: CGSize?, locale: Locale) {
            self.display = display
            self.number = number
            let format = FloatingPointFormatStyle<Double>.number.grouping(.never)
                .precision(.fractionLength(0...2)).locale(locale)
            self.format = format
            let size = manual ?? display.physicalSize
            originalSize = size
            width = size.map { format.format(Double($0.width)) } ?? ""
            height = size.map { format.format(Double($0.height)) } ?? ""
            automatic = manual == nil
        }

        mutating func restoreAutomatic() {
            self = Self(display: display, number: number, manual: nil, locale: format.locale)
        }

        mutating func preserveEdits(from old: Self) {
            let rotated = old.display.isRotated != display.isRotated
            width = rotated ? old.height : old.width
            height = rotated ? old.width : old.height
            originalSize = old.originalSize.map { rotated ? CGSize(width: $0.height, height: $0.width) : $0 }
        }

        var manualSize: CGSize? {
            guard !automatic, let width = millimeters(width, original: originalSize?.width),
                  let height = millimeters(height, original: originalSize?.height) else { return nil }
            let size = CGSize(width: width, height: height)
            return DisplayPreferences.isValidSize(size) ? size : nil
        }

        private func millimeters(_ text: String, original: CGFloat?) -> Double? {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            // Editing one field must not round the other to the two decimals shown.
            if let original, format.format(Double(original)) == trimmed { return Double(original) }
            let parts = trimmed.components(separatedBy: format.locale.decimalSeparator ?? ".")
            guard parts.count <= 2, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else {
                return nil
            }
            return try? Double(trimmed, format: format, lenient: false)
        }
    }

    var entries = [Entry]()

    mutating func refresh(_ displays: [DisplayInfo], locale: Locale,
                          calibratedSize: (DisplayInfo) -> CGSize?) {
        let previous = entries
        entries = displays.enumerated().map { index, display in
            let old = previous.first { $0.id == display.id }
            var entry = Entry(display: display, number: index + 1,
                              manual: old == nil ? calibratedSize(display) : nil, locale: locale)
            // Preserve unsaved edits by display identity, including a pending reset to automatic.
            if let old, !old.automatic { entry.preserveEdits(from: old) }
            return entry
        }
    }

    func sizes(for displays: [DisplayInfo]) -> [String: CGSize]? {
        guard !entries.isEmpty, entries.map(\.display) == displays else { return nil }
        var result = [String: CGSize]()
        for entry in entries where !entry.automatic {
            guard let size = entry.manualSize else { return nil }
            result[entry.id] = size
        }
        return result
    }
}
