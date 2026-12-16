import AppKit

/// Arcy's own set; Arc's picker shows its own art and names, which Arcy doesn't copy.
enum AppIcon: String, CaseIterable, Identifiable {
    case ember, sorbet, midnight, sketchbook, reeded, opal, afterglow, sunbeam, graphite

    static let key = "appIcon"
    static let standard = AppIcon.ember

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ember: "Ember"
        case .reeded: "Reeded Glass"
        default: rawValue.capitalized
        }
    }

    var image: NSImage? {
        Bundle.module.url(forResource: rawValue, withExtension: "png", subdirectory: "AppIcons")
            .flatMap(NSImage.init(contentsOf:))
    }

    static var current: AppIcon {
        UserDefaults.standard.string(forKey: key).flatMap(AppIcon.init(rawValue:)) ?? standard
    }

    /// As Arc's `AppIconApplier`: the Dock tile now, and the bundle's own icon so Finder and the Dock keep it once
    /// Arcy quits. The standard icon clears both back to the bundle's `app.icns`.
    @MainActor static func apply(_ icon: AppIcon) {
        UserDefaults.standard.set(icon.rawValue, forKey: key)
        let image = icon == standard ? nil : icon.image
        NSApp.applicationIconImage = image
        NSWorkspace.shared.setIcon(image, forFile: Bundle.main.bundlePath, options: [])
    }

    /// A reinstall replaces the bundle and its custom icon, so the choice is put back at each launch.
    @MainActor static func restore() {
        guard current != standard else { return }
        apply(current)
    }
}
