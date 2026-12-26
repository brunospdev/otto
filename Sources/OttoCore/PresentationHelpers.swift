import Foundation

public enum MenuBarSeverity: String, Sendable, Equatable {
    case clean
    case warning
    case critical
}

public struct MenuBarStatusPresentation: Sendable, Equatable {
    public let count: Int
    public let wastePercent: Int
    public let severity: MenuBarSeverity

    public init(snapshot: ScanSnapshot) {
        self.count = snapshot.groups.count
        if snapshot.groups.isEmpty {
            self.wastePercent = 0
            self.severity = .clean
        } else {
            let totalHiddenCPU = snapshot.groups.reduce(0.0) { $0 + $1.totalCPUPercent }
            let roundedShare = Int(snapshot.hiddenWasteShareOfMac.rounded())
            self.wastePercent = totalHiddenCPU >= 0.5 ? max(1, roundedShare) : 0
            let hasClosedOrHeavy = snapshot.groups.contains {
                $0.kind == .closedAppResidual || $0.totalCPUPercent >= 50.0
            }
            self.severity = hasClosedOrHeavy ? .critical : .warning
        }
    }
}

public enum IconPathLookup {
    public static func validBundlePath(
        outerBundlePath: String?,
        displayName: String,
        searchRoots: [String] = [
            "/Applications",
            NSHomeDirectory() + "/Applications",
            "/System/Applications",
            "/System/Applications/Utilities"
        ],
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> String? {
        if let outer = outerBundlePath, !outer.isEmpty, fileExists(outer) {
            return outer
        }
        let cleanName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, !cleanName.contains("/"), !cleanName.contains("..") else {
            return nil
        }
        for root in searchRoots {
            let candidate = (root as NSString).appendingPathComponent("\(cleanName).app")
            if fileExists(candidate) {
                return candidate
            }
        }
        return nil
    }
}

public struct PollCadenceGate: Sendable {
    public let popoverOpenMinInterval: TimeInterval
    public let manualRefreshMinInterval: TimeInterval
    private var lastPollDate: Date? = nil

    public init(popoverOpenMinInterval: TimeInterval = 0.8, manualRefreshMinInterval: TimeInterval = 0.5) {
        self.popoverOpenMinInterval = popoverOpenMinInterval
        self.manualRefreshMinInterval = manualRefreshMinInterval
    }

    public mutating func recordPoll(at date: Date) {
        self.lastPollDate = date
    }

    public func shouldResampleOnPopoverOpen(now: Date) -> Bool {
        guard let last = lastPollDate else { return true }
        return now.timeIntervalSince(last) >= popoverOpenMinInterval
    }

    public func shouldResampleOnManualRefresh(now: Date) -> Bool {
        guard let last = lastPollDate else { return true }
        return now.timeIntervalSince(last) >= manualRefreshMinInterval
    }
}
