import Foundation
import BarbackCore

/// Follows the system log for the menu bar item that stands in for the app access panel.
/// Accessibility only shows the item once it is drawn, which is too late to keep it from
/// being seen. Reading the log takes an administrator account.
@MainActor
final class AccessIconWatcher {
    var onEvent: ((AccessIconLog.Event) -> Void)?

    private var task: Task<Void, Never>?
    private var process: Process?
    private var activity: (any NSObjectProtocol)?

    func start() {
        guard task == nil else { return }
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "Hiding the app access icon before it is drawn"
        )
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let attached = await self?.follow() else { return }
                try? await Task.sleep(for: .seconds(attached ? 1 : 60))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        process?.terminate()
        process = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    /// Reads one stream until it ends. Returns whether it ever attached.
    private func follow() async -> Bool {
        let stream = Process()
        let output = Pipe()
        stream.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        stream.arguments = ["stream", "--style", "compact", "--level", "default", "--predicate", AccessIconLog.predicate]
        stream.standardOutput = output
        stream.standardError = FileHandle.nullDevice
        stream.qualityOfService = .userInteractive
        guard (try? stream.run()) != nil else { return false }
        process = stream
        var log = AccessIconLog()
        var attached = false
        do {
            for try await line in output.fileHandleForReading.bytes.lines {
                guard !Task.isCancelled, let event = log.event(in: line) else { continue }
                if event == .attached { attached = true }
                onEvent?(event)
            }
        } catch {}
        if stream.isRunning { stream.terminate() }
        return attached
    }
}
