import Foundation

/// Reads MenuBarAgent's log for the menu bar item macOS shows in place of the app access
/// panel. `log stream --style compact` prints one event per line.
public struct AccessIconLog: Sendable {
    public enum Event: Equatable, Sendable {
        /// The stream is attached; events from now on are seen.
        case attached
        /// MenuBarAgent made the item. It obeys the item's switch from here on, not before.
        case created
        /// The process that owns the item took it away.
        case removed
        /// MenuBarAgent read a change to the allow list.
        case listChanged
    }

    public static let predicate = """
        (process == "MenuBarAgent" AND category == "ProcessWorkspace" \
        AND eventMessage CONTAINS "Registered new scene" \
        AND eventMessage CONTAINS "AXVisualSupportAgent" AND eventMessage CONTAINS "status-items:") \
        OR (process == "MenuBarAgent" AND category == "statusItems" AND eventMessage CONTAINS "Creating status item") \
        OR (process == "MenuBarAgent" AND category == "SystemItemMenuBarPreferences" \
        AND eventMessage CONTAINS "trackedApplications") \
        OR (process == "AXVisualSupportAgent" AND eventMessage CONTAINS "Removed the menu extra")
        """

    /// The item's scene, and the MenuBarAgent process that registered it.
    private var scene: String?
    private var expectsItem = false

    public init() {}

    public mutating func event(in line: String) -> Event? {
        // The header repeats the predicate, so it holds every phrase below.
        if line.hasPrefix("Filtering the log data") { return .attached }
        if line.contains("Registered new scene") {
            // "Creating status item" does not say whose item it is: it is this one's when it
            // follows the item's first scene. Its other scenes share the UUID.
            let registered = Self.scene(in: line)
            if registered != nil, registered != scene {
                scene = registered
                expectsItem = true
            }
            return nil
        }
        if line.contains("Creating status item") {
            defer { expectsItem = false }
            return expectsItem ? .created : nil
        }
        if line.contains("Removed the menu extra") { return .removed }
        if line.contains("changed 'trackedApplications'") { return .listChanged }
        return nil
    }

    private static func scene(in line: String) -> String? {
        guard let agent = line.range(of: "MenuBarAgent["),
              let item = line.range(of: "status-items:") else { return nil }
        return line[agent.upperBound...].prefix { $0 != ":" } + "/" + line[item.upperBound...].prefix(36)
    }
}

/// Decides when to flip the item's switch so that it goes before it is drawn.
///
/// MenuBarAgent draws a new item whatever its switch says, and drops it when it sees the switch
/// go off. So the switch waits on while there is no item, and goes off once there is one.
public struct AccessIconCatcher: Sendable {
    public enum Action: Equatable, Sendable {
        case switchOff
        case switchOn
        /// Not at once: MenuBarAgent still has the old item, which would come back.
        case switchOnSoon
    }

    private var isFlipping = false

    public init() {}

    public mutating func action(for event: AccessIconLog.Event, isOn: Bool) -> Action? {
        switch event {
        case .attached:
            return nil
        case .created:
            isFlipping = !isOn
            return isOn ? .switchOff : .switchOn
        case .listChanged:
            defer { isFlipping = false }
            return isFlipping ? .switchOff : nil
        case .removed:
            isFlipping = false
            return .switchOnSoon
        }
    }
}
