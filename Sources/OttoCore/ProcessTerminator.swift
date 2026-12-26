import Darwin
import Foundation

public struct ProcessTerminator: Sendable {
    public typealias IdentityVerifier = @Sendable (
        _ pid: Int32,
        _ expectedUID: uid_t,
        _ expectedStartTimeSeconds: Int64,
        _ expectedStartTimeMicroseconds: Int64
    ) -> Bool

    public let gracePeriodNanoseconds: UInt64
    private let identityVerifier: IdentityVerifier
    private let signalSender: @Sendable (Int32, Int32) -> Int32
    private let livenessChecker: @Sendable (Int32) -> Bool

    public init(
        gracePeriodNanoseconds: UInt64 = 1_200_000_000,
        identityVerifier: @escaping IdentityVerifier = {
            ProcessTerminator.verifyLiveProcessIdentity(
                pid: $0,
                expectedUID: $1,
                expectedStartTimeSeconds: $2,
                expectedStartTimeMicroseconds: $3
            )
        },
        signalSender: @escaping @Sendable (Int32, Int32) -> Int32 = { Darwin.kill($0, $1) },
        livenessChecker: @escaping @Sendable (Int32) -> Bool = { ProcessTerminator.isStillAlive(pid: $0) }
    ) {
        self.gracePeriodNanoseconds = gracePeriodNanoseconds
        self.identityVerifier = identityVerifier
        self.signalSender = signalSender
        self.livenessChecker = livenessChecker
    }

    public func terminate(groups: [BottleneckGroup]) async -> CleanupResult {
        let selfPID = getpid()
        let currentUID = getuid()

        var targetSamples: [Int32: ProcessSample] = [:]
        for group in groups {
            for proc in group.processes {
                guard proc.pid > 1, proc.pid != selfPID, proc.uid == currentUID else {
                    continue
                }
                targetSamples[proc.pid] = proc
            }
        }

        guard !targetSamples.isEmpty else {
            return CleanupResult(terminatedPIDs: [], skippedPIDs: [], freedCPUPercent: 0, freedMemoryMB: 0)
        }

        var potentiallyAlive: [Int32] = []
        var cleanedPIDs: Set<Int32> = []
        var skippedPIDs: Set<Int32> = []

        // Stage 1: Verify exact process identity (UID + startTime sec/usec + non-system path) before SIGTERM
        for (pid, sample) in targetSamples {
            guard identityVerifier(pid, sample.uid, sample.startTimeSeconds, sample.startTimeMicroseconds) else {
                skippedPIDs.insert(pid)
                continue
            }
            if sample.isPaused {
                _ = signalSender(pid, SIGCONT)
            }
            if signalSender(pid, SIGTERM) == 0 {
                potentiallyAlive.append(pid)
            } else if errno == ESRCH {
                cleanedPIDs.insert(pid)
            } else {
                skippedPIDs.insert(pid)
            }
        }

        if !potentiallyAlive.isEmpty {
            try? await Task.sleep(nanoseconds: gracePeriodNanoseconds)

            // Stage 2: Re-verify process identity before escalating to SIGKILL (prevents PID-reuse race)
            for pid in potentiallyAlive {
                guard let sample = targetSamples[pid] else { continue }
                if !livenessChecker(pid) {
                    cleanedPIDs.insert(pid)
                    continue
                }
                guard identityVerifier(pid, sample.uid, sample.startTimeSeconds, sample.startTimeMicroseconds) else {
                    skippedPIDs.insert(pid)
                    continue
                }
                if signalSender(pid, SIGKILL) == 0 || errno == ESRCH {
                    cleanedPIDs.insert(pid)
                } else {
                    skippedPIDs.insert(pid)
                }
            }
        }

        let cleanedSamples = cleanedPIDs.compactMap { targetSamples[$0] }
        let freedCPU = cleanedSamples.reduce(0.0) { $0 + $1.cpuPercent }
        let freedMem = cleanedSamples.reduce(0.0) { $0 + $1.memoryMB }

        return CleanupResult(
            terminatedPIDs: cleanedPIDs.sorted(),
            skippedPIDs: skippedPIDs.sorted(),
            freedCPUPercent: freedCPU,
            freedMemoryMB: freedMem
        )
    }

    public func pause(group: BottleneckGroup) -> PauseResumeResult {
        sendVerifiedSignal(SIGSTOP, to: group)
    }

    public func resume(group: BottleneckGroup) -> PauseResumeResult {
        sendVerifiedSignal(SIGCONT, to: group)
    }

    private func sendVerifiedSignal(_ signal: Int32, to group: BottleneckGroup) -> PauseResumeResult {
        let selfPID = getpid()
        let currentUID = getuid()
        var affected: [Int32] = []
        var skipped: [Int32] = []

        for sample in group.processes {
            let pid = sample.pid
            guard pid > 1, pid != selfPID, sample.uid == currentUID else {
                skipped.append(pid)
                continue
            }
            guard identityVerifier(pid, sample.uid, sample.startTimeSeconds, sample.startTimeMicroseconds) else {
                skipped.append(pid)
                continue
            }
            if signalSender(pid, signal) == 0 {
                affected.append(pid)
            } else {
                skipped.append(pid)
            }
        }

        return PauseResumeResult(affectedPIDs: affected.sorted(), skippedPIDs: skipped.sorted())
    }

    public static func verifyLiveProcessIdentity(
        pid: Int32,
        expectedUID: uid_t,
        expectedStartTimeSeconds: Int64,
        expectedStartTimeMicroseconds: Int64 = 0
    ) -> Bool {
        var bsdInfo = proc_bsdinfo()
        let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.stride)
        let got = withUnsafeMutablePointer(to: &bsdInfo) { ptr in
            proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, ptr, bsdSize)
        }
        guard got == bsdSize else { return false }
        guard bsdInfo.pbi_uid == expectedUID else { return false }
        guard Int64(bsdInfo.pbi_start_tvsec) == expectedStartTimeSeconds else { return false }
        guard Int64(bsdInfo.pbi_start_tvusec) == expectedStartTimeMicroseconds else { return false }

        let livePath = LibprocSampler.processExecutablePath(pid: pid)
        if !livePath.isEmpty {
            let origin = BundlePathResolver.resolve(
                executablePath: livePath,
                fallbackName: "",
                selfExecutablePath: Bundle.main.executablePath
            )
            if origin.isSystemImmutable {
                return false
            }
        }
        return true
    }

    public static func isStillAlive(pid: Int32) -> Bool {
        if Darwin.kill(pid, 0) != 0 && errno == ESRCH {
            return false
        }
        var bsdInfo = proc_bsdinfo()
        let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.stride)
        let got = withUnsafeMutablePointer(to: &bsdInfo) { ptr in
            proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, ptr, bsdSize)
        }
        if got != bsdSize { return false }
        if bsdInfo.pbi_status == 5 { return false } // SZOMB
        return true
    }
}
