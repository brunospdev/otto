import Foundation

public struct ProcessSample: Sendable, Equatable {
    public let pid: Int32
    public let ppid: Int32
    public let uid: uid_t
    public let executablePath: String
    public let processName: String
    public let cpuPercent: Double
    public let memoryMB: Double
    public let startTime: Date
    public let startTimeSeconds: Int64
    public let startTimeMicroseconds: Int64

    public init(
        pid: Int32,
        ppid: Int32,
        uid: uid_t,
        executablePath: String,
        processName: String,
        cpuPercent: Double,
        memoryMB: Double,
        startTime: Date,
        startTimeSeconds: Int64? = nil,
        startTimeMicroseconds: Int64 = 0
    ) {
        self.pid = pid
        self.ppid = ppid
        self.uid = uid
        self.executablePath = executablePath
        self.processName = processName
        self.cpuPercent = cpuPercent
        self.memoryMB = memoryMB
        self.startTime = startTime
        self.startTimeSeconds = startTimeSeconds ?? Int64(startTime.timeIntervalSince1970)
        self.startTimeMicroseconds = startTimeMicroseconds
    }
}

public struct ResolvedOrigin: Sendable, Equatable {
    public let groupID: String
    public let displayName: String
    public let outerBundlePath: String?
    public let isTranslocated: Bool
    public let isSystemImmutable: Bool

    public init(
        groupID: String,
        displayName: String,
        outerBundlePath: String?,
        isTranslocated: Bool,
        isSystemImmutable: Bool
    ) {
        self.groupID = groupID
        self.displayName = displayName
        self.outerBundlePath = outerBundlePath
        self.isTranslocated = isTranslocated
        self.isSystemImmutable = isSystemImmutable
    }
}

public enum BottleneckKind: String, Sendable, Equatable {
    case closedAppResidual
    case windowlessBackground
}

public struct BottleneckGroup: Identifiable, Sendable, Equatable {
    public let id: String
    public let displayName: String
    public let outerBundlePath: String?
    public let kind: BottleneckKind
    public let totalCPUPercent: Double
    public let totalMemoryMB: Double
    public let processes: [ProcessSample]
    public let oldestStartTime: Date
    public let subtitle: String
    public let explanation: String

    public init(
        id: String,
        displayName: String,
        outerBundlePath: String?,
        kind: BottleneckKind,
        totalCPUPercent: Double,
        totalMemoryMB: Double,
        processes: [ProcessSample],
        oldestStartTime: Date,
        subtitle: String,
        explanation: String
    ) {
        self.id = id
        self.displayName = displayName
        self.outerBundlePath = outerBundlePath
        self.kind = kind
        self.totalCPUPercent = totalCPUPercent
        self.totalMemoryMB = totalMemoryMB
        self.processes = processes
        self.oldestStartTime = oldestStartTime
        self.subtitle = subtitle
        self.explanation = explanation
    }
}

public struct ScanSnapshot: Sendable, Equatable {
    public let timestamp: Date
    public let logicalCores: Int
    public let hiddenWasteShareOfMac: Double
    public let openAppsShareOfMac: Double
    public let groups: [BottleneckGroup]

    public init(
        timestamp: Date,
        logicalCores: Int,
        hiddenWasteShareOfMac: Double,
        openAppsShareOfMac: Double,
        groups: [BottleneckGroup]
    ) {
        self.timestamp = timestamp
        self.logicalCores = logicalCores
        self.hiddenWasteShareOfMac = hiddenWasteShareOfMac
        self.openAppsShareOfMac = openAppsShareOfMac
        self.groups = groups
    }

    public static func empty(logicalCores: Int = 8) -> ScanSnapshot {
        ScanSnapshot(
            timestamp: Date(),
            logicalCores: max(1, logicalCores),
            hiddenWasteShareOfMac: 0,
            openAppsShareOfMac: 0,
            groups: []
        )
    }

    public var idleShareOfMac: Double {
        max(0.0, 100.0 - hiddenWasteShareOfMac - openAppsShareOfMac)
    }
}

public struct CleanupResult: Sendable, Equatable {
    public let terminatedPIDs: [Int32]
    public let skippedPIDs: [Int32]
    public let freedCPUPercent: Double
    public let freedMemoryMB: Double

    public init(
        terminatedPIDs: [Int32],
        skippedPIDs: [Int32] = [],
        freedCPUPercent: Double,
        freedMemoryMB: Double
    ) {
        self.terminatedPIDs = terminatedPIDs
        self.skippedPIDs = skippedPIDs
        self.freedCPUPercent = freedCPUPercent
        self.freedMemoryMB = freedMemoryMB
    }
}
