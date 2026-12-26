import Foundation

public struct RunningDockApp: Sendable, Equatable {
    public let displayName: String
    public let bundlePath: String?
    public let isRegularDockApp: Bool

    public init(displayName: String, bundlePath: String?, isRegularDockApp: Bool) {
        self.displayName = displayName
        self.bundlePath = bundlePath
        self.isRegularDockApp = isRegularDockApp
    }
}

public final class LeaveAloneStore: @unchecked Sendable {
    public static let defaultSeedApps: [String] = [
        "Stats",
        "AppLocker",
        "Antigravity"
    ]

    private let lock = NSLock()
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "otto.ignoredApps") {
        self.defaults = defaults
        self.key = key
        if defaults.object(forKey: key) == nil {
            defaults.set(Self.defaultSeedApps, forKey: key)
        }
    }

    public func allEntries() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return (defaults.stringArray(forKey: key) ?? []).sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }

    public func ignoredNames() -> Set<String> {
        Set(allEntries().map { $0.lowercased() })
    }

    public func add(_ displayName: String) {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        var current = defaults.stringArray(forKey: key) ?? []
        if !current.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            current.append(trimmed)
            defaults.set(current, forKey: key)
        }
    }

    public func remove(_ displayName: String) {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock()
        defer { lock.unlock() }
        var current = defaults.stringArray(forKey: key) ?? []
        current.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        defaults.set(current, forKey: key)
    }

    public func resetToDefaults() {
        lock.lock()
        defer { lock.unlock() }
        defaults.set(Self.defaultSeedApps, forKey: key)
    }
}

public struct EvaluationOutput: Sendable {
    public let snapshot: ScanSnapshot
    public let newlyNotifiableGroups: [BottleneckGroup]

    public init(snapshot: ScanSnapshot, newlyNotifiableGroups: [BottleneckGroup]) {
        self.snapshot = snapshot
        self.newlyNotifiableGroups = newlyNotifiableGroups
    }
}

public final class BottleneckDetector: @unchecked Sendable {
    private struct GroupHistory {
        var consecutiveStrikes: Int = 0
        var highCPUSince: Date? = nil
        var notifiedForIncident: Bool = false
    }

    private let lock = NSLock()
    private let leaveAloneStore: LeaveAloneStore
    private let bundleExists: (String) -> Bool
    private let selfExecutablePath: String?
    private let strings: OttoStrings
    private var historyByGroup: [String: GroupHistory] = [:]

    public var notificationCPUThreshold: Double = 50.0
    public var notificationHoldSeconds: TimeInterval = 20.0

    public init(
        leaveAloneStore: LeaveAloneStore,
        bundleExists: @escaping (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        selfExecutablePath: String? = Bundle.main.executablePath,
        language: OttoLanguage = .current
    ) {
        self.leaveAloneStore = leaveAloneStore
        self.bundleExists = bundleExists
        self.selfExecutablePath = selfExecutablePath
        self.strings = OttoStrings(language: language)
    }

    public func evaluate(
        samples: [ProcessSample],
        runningApps: [RunningDockApp],
        logicalCores: Int,
        now: Date = Date()
    ) -> EvaluationOutput {
        lock.lock()
        defer { lock.unlock() }

        let ignored = leaveAloneStore.ignoredNames()
        let regularDockBundlePaths = Set(
            runningApps
                .filter { $0.isRegularDockApp }
                .compactMap { $0.bundlePath.map(Self.normalizePath) }
        )
        let regularDockNamelessFallback = Set(
            runningApps
                .filter { $0.isRegularDockApp && $0.bundlePath == nil }
                .map { $0.displayName.lowercased() }
        )
        let anyWorkspaceBundlePaths = Set(
            runningApps.compactMap { $0.bundlePath.map(Self.normalizePath) }
        )
        let anyWorkspaceNamelessFallback = Set(
            runningApps
                .filter { $0.bundlePath == nil }
                .map { $0.displayName.lowercased() }
        )

        struct Bucket {
            let origin: ResolvedOrigin
            var processes: [ProcessSample]
        }

        var buckets: [String: Bucket] = [:]
        var openAppsTotalCPU: Double = 0.0

        for sample in samples {
            let origin = BundlePathResolver.resolve(
                executablePath: sample.executablePath,
                fallbackName: sample.processName,
                selfExecutablePath: selfExecutablePath
            )

            let normalizedOuter = origin.outerBundlePath.map(Self.normalizePath)
            let sampleBundleMissing = normalizedOuter.map { !bundleExists($0) } ?? false
            let isOpenInDock: Bool = {
                if sampleBundleMissing { return false }
                if let outer = normalizedOuter {
                    return regularDockBundlePaths.contains(outer)
                        || regularDockNamelessFallback.contains(origin.displayName.lowercased())
                }
                return regularDockNamelessFallback.contains(origin.displayName.lowercased())
            }()

            if isOpenInDock {
                openAppsTotalCPU += sample.cpuPercent
                continue
            }

            if origin.isSystemImmutable {
                continue
            }

            if ignored.contains(origin.displayName.lowercased()) {
                continue
            }

            if var existing = buckets[origin.groupID] {
                existing.processes.append(sample)
                buckets[origin.groupID] = existing
            } else {
                buckets[origin.groupID] = Bucket(origin: origin, processes: [sample])
            }
        }

        let allSamplePIDs = Set(samples.map { $0.pid })
        var nextHistory: [String: GroupHistory] = [:]
        var flaggedGroups: [BottleneckGroup] = []
        var newlyNotifiable: [BottleneckGroup] = []

        for (groupID, bucket) in buckets {
            let origin = bucket.origin
            let sortedProcs = bucket.processes.sorted {
                if abs($0.cpuPercent - $1.cpuPercent) > 0.05 {
                    return $0.cpuPercent > $1.cpuPercent
                }
                return $0.memoryMB > $1.memoryMB
            }

            let totalCPU = sortedProcs.reduce(0.0) { $0 + $1.cpuPercent }
            let totalMem = sortedProcs.reduce(0.0) { $0 + $1.memoryMB }
            let oldestStart = sortedProcs.map(\.startTime).min() ?? now
            let listeningPorts = Array(Set(sortedProcs.flatMap(\.listeningPorts))).sorted()
            let isPaused = !sortedProcs.isEmpty && sortedProcs.allSatisfy(\.isPaused)

            let groupPIDs = Set(sortedProcs.map(\.pid))
            let normalizedOuter = origin.outerBundlePath.map(Self.normalizePath)
            let bundleMissingOnDisk = normalizedOuter != nil && !bundleExists(normalizedOuter!)
            let registeredInWorkspace: Bool = {
                if bundleMissingOnDisk { return false }
                if let outer = normalizedOuter {
                    return anyWorkspaceBundlePaths.contains(outer)
                        || anyWorkspaceNamelessFallback.contains(origin.displayName.lowercased())
                }
                return anyWorkspaceNamelessFallback.contains(origin.displayName.lowercased())
            }()
            let allDetachedFromExternalParent = sortedProcs.allSatisfy { proc in
                proc.ppid == 1 || groupPIDs.contains(proc.ppid) || !allSamplePIDs.contains(proc.ppid)
            }
            let allManagedExtensionsOrLoginItems = !bundleMissingOnDisk && sortedProcs.allSatisfy { proc in
                let p = proc.executablePath
                return p.contains(".app/Contents/PlugIns/")
                    || p.contains(".app/Contents/Library/LoginItems/")
                    || p.contains(".app/Contents/XPCServices/")
            }

            let isClosedResidual = (origin.outerBundlePath != nil)
                && (!registeredInWorkspace || bundleMissingOnDisk)
                && allDetachedFromExternalParent
                && !allManagedExtensionsOrLoginItems

            let isDetachedDevPortHolder = !listeningPorts.isEmpty
                && allDetachedFromExternalParent
                && Self.isKnownDevRuntime(processes: sortedProcs)

            let kind: BottleneckKind = isClosedResidual ? .closedAppResidual : .windowlessBackground
            let exceedsThreshold: Bool
            let requiredStrikes: Int

            if isPaused {
                // Keep paused groups visible at 0% CPU so the user can resume or quit them
                exceedsThreshold = true
                requiredStrikes = 1
            } else if isDetachedDevPortHolder {
                exceedsThreshold = (totalCPU >= 1.0) || (totalMem >= 60.0)
                requiredStrikes = 2
            } else {
                switch kind {
                case .closedAppResidual:
                    exceedsThreshold = (totalCPU >= 5.0) || (totalMem >= 150.0)
                    requiredStrikes = 2
                case .windowlessBackground:
                    exceedsThreshold = (totalCPU >= 35.0) || (totalMem >= 600.0 && totalCPU >= 1.0)
                    requiredStrikes = 3
                }
            }

            var state = historyByGroup[groupID] ?? GroupHistory()

            if exceedsThreshold {
                state.consecutiveStrikes += 1
            } else {
                state.consecutiveStrikes = 0
            }

            if !isPaused && totalCPU >= notificationCPUThreshold {
                if state.highCPUSince == nil {
                    state.highCPUSince = now
                }
            } else {
                state.highCPUSince = nil
                state.notifiedForIncident = false
            }

            nextHistory[groupID] = state

            guard state.consecutiveStrikes >= requiredStrikes else {
                continue
            }

            let count = sortedProcs.count
            let subtitle = strings.groupSubtitle(
                kind: kind,
                listeningPorts: listeningPorts,
                isPaused: isPaused
            )
            let explanation = strings.explanation(
                name: origin.displayName,
                kind: kind,
                processCount: count
            )

            let group = BottleneckGroup(
                id: groupID,
                displayName: origin.displayName,
                outerBundlePath: origin.outerBundlePath,
                kind: kind,
                totalCPUPercent: totalCPU,
                totalMemoryMB: totalMem,
                processes: sortedProcs,
                oldestStartTime: oldestStart,
                subtitle: subtitle,
                explanation: explanation,
                listeningPorts: listeningPorts,
                isPaused: isPaused
            )
            flaggedGroups.append(group)

            if let since = state.highCPUSince,
               now.timeIntervalSince(since) >= notificationHoldSeconds,
               !state.notifiedForIncident {
                state.notifiedForIncident = true
                nextHistory[groupID] = state
                newlyNotifiable.append(group)
            }
        }

        historyByGroup = nextHistory

        flaggedGroups.sort {
            if abs($0.totalCPUPercent - $1.totalCPUPercent) > 0.1 {
                return $0.totalCPUPercent > $1.totalCPUPercent
            }
            return $0.totalMemoryMB > $1.totalMemoryMB
        }

        let macCapacity = Double(max(1, logicalCores)) * 100.0
        let hiddenTotalCPU = flaggedGroups.reduce(0.0) { $0 + $1.totalCPUPercent }
        let hiddenShare = min(100.0, (hiddenTotalCPU / macCapacity) * 100.0)
        let openShare = min(100.0, (openAppsTotalCPU / macCapacity) * 100.0)

        let snapshot = ScanSnapshot(
            timestamp: now,
            logicalCores: max(1, logicalCores),
            hiddenWasteShareOfMac: hiddenShare,
            openAppsShareOfMac: openShare,
            groups: flaggedGroups
        )

        return EvaluationOutput(snapshot: snapshot, newlyNotifiableGroups: newlyNotifiable)
    }

    private static let knownDevRuntimeNames: Set<String> = [
        "node", "bun", "deno", "python", "python3", "ruby", "php", "go", "java",
        "uvicorn", "gunicorn", "vite", "esbuild", "next-server", "tsx", "ts-node",
        "chromium", "chrome-headless-shell", "playwright", "cargo", "beam.smp"
    ]

    private static func isKnownDevRuntime(processes: [ProcessSample]) -> Bool {
        processes.contains { proc in
            let lower = proc.processName.lowercased()
            if knownDevRuntimeNames.contains(lower) { return true }
            if lower.hasPrefix("python3.") { return true }
            return false
        }
    }

    private static func normalizePath(_ path: String) -> String {
        let standardized = (path as NSString).standardizingPath
        if standardized.hasPrefix("/var/folders/") {
            return "/private" + standardized
        }
        return standardized
    }
}
