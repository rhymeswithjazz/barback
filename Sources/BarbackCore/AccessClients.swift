import Foundation

/// The apps in macOS 27.3's app access panel ("Accessing keyboard and mouse"), and which of
/// them Barback hides there.
public enum AccessClients {
    /// The apps in `DisplayInUseState` of `com.apple.universalaccess`, a property list whose
    /// clients are named `bundle:<bundle ID>` or `path:<executable>`. macOS's hidden list names
    /// them without the prefix.
    public static func ids(inState data: Data) -> Set<String> {
        guard let state = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let clients = state["clients"] as? [[String: Any]] else { return [] }
        return Set(clients.compactMap { entry in
            guard let key = (entry["client"] as? [String: Any])?["identityKey"] as? String else { return nil }
            for prefix in ["bundle:", "path:"] where key.hasPrefix(prefix) { return String(key.dropFirst(prefix.count)) }
            return key
        })
    }

    /// The apps to hide before they use Accessibility. macOS's own rarely do.
    public static func thirdParty(_ bundleIDs: [String]) -> Set<String> {
        Set(bundleIDs.filter { !$0.hasPrefix("com.apple.") })
    }

    /// What to hide now, and what to put back later: an app that was hidden before Barback
    /// stays hidden when Barback stops.
    public static func hiding(
        _ present: Set<String>,
        hidden: Set<String>,
        ours: Set<String>
    ) -> (hide: Set<String>, ours: Set<String>) {
        let hide = present.union(ours).subtracting(hidden)
        return (hide, ours.union(hide))
    }
}
