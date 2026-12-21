import Foundation

enum SettingsLayout {
    static let panelSize = CGSize(width: 472, height: 744)
    static let margin: CGFloat = 22
    static let groupInset: CGFloat = 16
    static let groupRadius: CGFloat = 16

    // The available height excludes the title bar and top padding.
    // Shrink the preview first, leaving room for attribution and the wallpaper action.
    static func previewHeight(in height: CGFloat, compact: Bool) -> CGFloat {
        // First launch also shows the location choices and disclosure.
        if compact { return 76 }
        let minimum: CGFloat = 96
        let maximum: CGFloat = 176
        let shortfall = max(0, panelSize.height - height)
        return max(minimum, maximum - shortfall)
    }
}
