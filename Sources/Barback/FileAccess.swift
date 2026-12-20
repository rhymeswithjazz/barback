import AppKit

/// The protected files Barback changes. Two are in other apps' containers: Control Center's
/// "Allow in the Menu Bar" list, which hides items, and MenuBarAgent's positions, which place
/// them and keep the dot at the left end. The third holds the apps whose access panel is hidden,
/// and is asked for only when the user turns that on.
///
/// Full Disk Access opens both, but a file the user picks in an Open panel is enough: macOS
/// then lets Barback read and write that one file, through CFPreferences as well, and nothing
/// else in its container. The grant outlives a relaunch; a security-scoped bookmark of the
/// file is kept so it can be renewed at launch if macOS forgets it (measured on macOS 27.0.1).
enum ProtectedFile: CaseIterable {
    case allowList
    case positions
    case accessPanel

    /// The files Barback can't work without.
    static let required: [ProtectedFile] = [.allowList, .positions]

    var url: URL {
        switch self {
        case .allowList:
            URL(fileURLWithPath: NSHomeDirectory() + "/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist")
        case .positions:
            URL(fileURLWithPath: NSHomeDirectory() + "/Library/Group Containers/com.apple.MenuBar/Library/Preferences/com.apple.MenuBar.plist")
        case .accessPanel:
            URL(fileURLWithPath: NSHomeDirectory() + "/Library/Preferences/com.apple.universalaccess.plist")
        }
    }

    /// How the setup window and notices name it.
    var title: String {
        switch self {
        case .allowList: "Allow in the Menu Bar"
        case .positions: "Menu bar layout"
        case .accessPanel: "App access panel"
        }
    }

    var detail: String {
        switch self {
        case .allowList:
            "To hide items, Barback uses macOS’s own “Allow in the Menu Bar” switches. Choose the file that holds them; Barback can open no other file there. Focus and the camera and microphone indicators stay visible."
        case .positions:
            "To keep the Barback icon at the left end and put items back where you drop them. Choose the file where macOS keeps the order of the menu bar."
        case .accessPanel:
            "To hide the app access panel. Choose the file where macOS keeps the apps it is hidden for."
        }
    }

    fileprivate var bookmarkKey: String {
        switch self {
        case .allowList: "allowListBookmark"
        case .positions: "positionsBookmark"
        case .accessPanel: "accessPanelBookmark"
        }
    }

    /// Any app can read the access panel's file; only writing it takes the grant.
    fileprivate var openMode: Int32 { self == .accessPanel ? O_WRONLY : O_RDONLY }
}

extension Notification.Name {
    /// Posted when the user has picked one of the protected files.
    static let protectedFileGranted = Notification.Name("BarbackProtectedFileGranted")
}

@MainActor
enum FileAccess {
    /// Whether Barback can use the file now: picked, or under Full Disk Access.
    nonisolated static func hasAccess(_ file: ProtectedFile) -> Bool {
        let descriptor = Darwin.open(file.url.path, file.openMode)
        guard descriptor >= 0 else { return false }
        close(descriptor)
        return true
    }

    /// Renews access to the files picked before, from their bookmarks. Call at launch,
    /// before reading either file.
    static func restore() {
        for file in ProtectedFile.allCases where !hasAccess(file) {
            guard let data = UserDefaults.standard.data(forKey: file.bookmarkKey) else { continue }
            var isStale = false
            guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &isStale) else {
                log("bookmark of \(file.title) no longer resolves")
                continue
            }
            // Held for as long as Barback runs.
            _ = url.startAccessingSecurityScopedResource()
            if isStale { save(url, for: file) }
            log("\(file.title): access renewed from its bookmark (\(hasAccess(file) ? "usable" : "still not usable"))")
        }
    }

    /// Asks the user to pick the file in an Open panel that shows its folder and enables no
    /// other file. Calls `completion` with whether Barback can use it afterwards.
    static func choose(_ file: ProtectedFile, completion: ((Bool) -> Void)? = nil) {
        let panel = NSOpenPanel()
        let delegate = OnlyThisFile(file.url)
        panel.delegate = delegate
        panel.directoryURL = file.url
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = false
        panel.message = "Choose \(file.url.lastPathComponent) to let Barback use it. The panel opens on its folder; select the file and click Allow."
        panel.prompt = "Allow"
        NSApp.activate()
        panel.begin { response in
            // The delegate is held until the panel is done with it.
            withExtendedLifetime(delegate) {}
            guard response == .OK, let url = panel.url else {
                completion?(hasAccess(file))
                return
            }
            save(url, for: file)
            log("\(file.title): picked, \(hasAccess(file) ? "usable" : "still not usable")")
            // Unlike Full Disk Access, this takes effect at once, without reopening Barback.
            if hasAccess(file) { NotificationCenter.default.post(name: .protectedFileGranted, object: file) }
            completion?(hasAccess(file))
        }
    }

    private static func save(_ url: URL, for file: ProtectedFile) {
        guard let data = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) else { return }
        UserDefaults.standard.set(data, forKey: file.bookmarkKey)
    }
}

/// Enables only the one file in an Open panel, and the folders on the way to it.
private final class OnlyThisFile: NSObject, NSOpenSavePanelDelegate {
    private let path: String

    init(_ url: URL) {
        path = url.standardizedFileURL.path
    }

    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        let candidate = url.standardizedFileURL.path
        return candidate == path || path.hasPrefix(candidate + "/")
    }
}
