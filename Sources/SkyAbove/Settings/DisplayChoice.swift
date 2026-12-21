import Foundation

/// The diagram and menu use the same numbers, including for displays with identical names.
struct DisplayChoice: Identifiable {
    let id: String
    let number: Int
    let name: String
    private let frame: CGRect
    private let desktop: CGRect

    static func choices(for displays: [DisplayInfo], layout: SpanLayout? = nil) -> [Self] {
        let frames = displays.map { layout?.frame(for: $0) ?? $0.frame }
        let desktop = frames.reduce(CGRect.null) { $0.union($1) }
        return displays.enumerated().map { index, display in
            Self(id: display.id, number: index + 1, name: display.name, frame: frames[index], desktop: desktop)
        }
    }

    func thumbnail(in size: CGSize) -> CGRect {
        guard !desktop.isEmpty, size.width > 0, size.height > 0 else { return .zero }
        let ratio = min(size.width / desktop.width, size.height / desktop.height)
        // AppKit desktop points increase upward. The SwiftUI diagram starts at the top left.
        return CGRect(x: size.width / 2 + (frame.minX - desktop.midX) * ratio,
                      y: size.height / 2 + (desktop.midY - frame.maxY) * ratio,
                      width: frame.width * ratio,
                      height: frame.height * ratio)
    }
}
