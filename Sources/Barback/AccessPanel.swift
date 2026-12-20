import AppKit
import BarbackCore

/// Hides the panel macOS 27.3 shows while apps use Accessibility ("Accessing keyboard and
/// mouse"), through macOS's own list of apps whose panel is hidden.
///
/// With every app hidden, macOS shows a menu bar item instead, which `BarbackController` switches
/// off like any other. See docs/APPROACH.md.
@MainActor
final class AccessPanel {
    /// Owns the panel, and the menu bar item that stands in for it.
    static let iconBundleID = "com.apple.accessibility.AXVisualSupportAgent"

    private static let domain = "com.apple.universalaccess" as CFString
    private static let oursKey = "accessPanelClients"

    private typealias SetHidden = @convention(c) (CFString, Bool) -> Bool
    /// Private, so it can go away in any macOS update.
    private static let setHidden: SetHidden? = {
        guard let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_LAZY),
              let symbol = dlsym(library, "_AXAPIUsageSetLiveActivityHiddenForClient") else { return nil }
        return unsafeBitCast(symbol, to: SetHidden.self)
    }()

    static var isSupported: Bool { setHidden != nil }

    private var timer: Timer?

    /// The apps Barback hid, kept in user defaults so they outlast a crash.
    private var ours: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: Self.oursKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: Self.oursKey) }
    }

    /// Whether the panel is being kept hidden.
    var isActive: Bool { timer != nil }

    /// Hides the panel, and keeps hiding it for apps that show up later.
    func start() {
        guard !isActive, Self.isSupported, FileAccess.hasAccess(.accessPanel) else { return }
        // macOS posts nothing when an app joins the panel.
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.hideAll() }
        }
        hideAll()
    }

    /// Shows the panel again for the apps Barback hid, including those left over from a crash.
    func stop() {
        timer?.invalidate()
        timer = nil
        guard let setHidden = Self.setHidden, FileAccess.hasAccess(.accessPanel), !ours.isEmpty else { return }
        for id in ours { _ = setHidden(id as CFString, false) }
        ours = []
    }

    private func hideAll() {
        // Without access macOS drops the write, yet the setter returns true and this process
        // reads the new value back.
        guard let setHidden = Self.setHidden, FileAccess.hasAccess(.accessPanel) else { return }
        CFPreferencesAppSynchronize(Self.domain)
        let state = CFPreferencesCopyAppValue("DisplayInUseState" as CFString, Self.domain) as? Data
        let hidden = CFPreferencesCopyAppValue("APIUsageLiveActivityHiddenClients" as CFString, Self.domain) as? [String] ?? []
        var present = state.map(AccessClients.ids(inState:)) ?? []
        if let own = Bundle.main.bundleIdentifier { present.insert(own) }
        let change = AccessClients.hiding(present, hidden: Set(hidden), ours: ours)
        guard !change.hide.isEmpty else { return }
        ours = change.ours
        for id in change.hide { _ = setHidden(id as CFString, true) }
        log("access panel hidden for \(change.hide.sorted())")
    }
}
