import AppKit
import ApplicationServices

/// What Barback needs.
///
/// - Accessibility: to see where menu bar items are, and to open one from the drawer.
/// - The two protected files it can't work without, picked once by the user (`FileAccess`): Control
///   Center's "Allow in the Menu Bar" list and MenuBarAgent's positions. Full Disk Access
///   opens them too, so a Barback it was granted to before keeps working.
enum Permissions {
    static var hasAccessibility: Bool { AXIsProcessTrusted() }
    static func hasFile(_ file: ProtectedFile) -> Bool { FileAccess.hasAccess(file) }
    static var allGranted: Bool { hasAccessibility && ProtectedFile.required.allSatisfy(hasFile) }

    /// Adds Barback to the Accessibility list and shows the system prompt.
    static func requestAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        open("Privacy_Accessibility")
    }

    private static func open(_ anchor: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") else { return }
        NSWorkspace.shared.open(url)
    }
}
