import Darwin
import Foundation

public struct RawTaskReading: Sendable {
    public let pid: Int32
    public let ppid: Int32
    public let uid: uid_t
    public let executablePath: String
    public let processName: String
    public let totalCPUNanoseconds: UInt64
    public let residentBytes: UInt64
    public let startTimeSeconds: Int64
    public let startTimeMicroseconds: Int64
    public let listeningPorts: [UInt16]
    public let isPaused: Bool

    public init(
        pid: Int32,
        ppid: Int32,
        uid: uid_t,
        executablePath: String,
        processName: String,
        totalCPUNanoseconds: UInt64,
        residentBytes: UInt64,
        startTimeSeconds: Int64,
        startTimeMicroseconds: Int64 = 0,
        listeningPorts: [UInt16] = [],
        isPaused: Bool = false
    ) {
        self.pid = pid
        self.ppid = ppid
        self.uid = uid
        self.executablePath = executablePath
        self.processName = processName
        self.totalCPUNanoseconds = totalCPUNanoseconds
        self.residentBytes = residentBytes
        self.startTimeSeconds = startTimeSeconds
        self.startTimeMicroseconds = startTimeMicroseconds
        self.listeningPorts = listeningPorts
        self.isPaused = isPaused
    }
}

public struct CPUDeltaTracker: Sendable {
    private struct PIDKey: Hashable, Sendable {
        let pid: Int32
        let startTimeSeconds: Int64
        let startTimeMicroseconds: Int64
    }

    private struct PreviousPoint: Sendable {
        let totalCPUNanoseconds: UInt64
        let timestampNanoseconds: UInt64
    }

    private var history: [PIDKey: PreviousPoint] = [:]

    public init() {}

    public mutating func computeSamples(
        readings: [RawTaskReading],
        timestampNanoseconds: UInt64
    ) -> [ProcessSample] {
        var nextHistory: [PIDKey: PreviousPoint] = [:]
        nextHistory.reserveCapacity(readings.count)

        var results: [ProcessSample] = []
        results.reserveCapacity(readings.count)

        for reading in readings {
            let key = PIDKey(
                pid: reading.pid,
                startTimeSeconds: reading.startTimeSeconds,
                startTimeMicroseconds: reading.startTimeMicroseconds
            )
            var cpuPercent: Double = 0.0

            if let prev = history[key],
               timestampNanoseconds > prev.timestampNanoseconds,
               reading.totalCPUNanoseconds >= prev.totalCPUNanoseconds {
                let cpuDelta = reading.totalCPUNanoseconds - prev.totalCPUNanoseconds
                let wallDelta = timestampNanoseconds - prev.timestampNanoseconds
                if wallDelta > 0 {
                    cpuPercent = (Double(cpuDelta) / Double(wallDelta)) * 100.0
                }
            }

            nextHistory[key] = PreviousPoint(
                totalCPUNanoseconds: reading.totalCPUNanoseconds,
                timestampNanoseconds: timestampNanoseconds
            )

            let memMB = Double(reading.residentBytes) / 1_048_576.0
            results.append(
                ProcessSample(
                    pid: reading.pid,
                    ppid: reading.ppid,
                    uid: reading.uid,
                    executablePath: reading.executablePath,
                    processName: reading.processName,
                    cpuPercent: max(0.0, cpuPercent),
                    memoryMB: max(0.0, memMB),
                    startTime: Date(timeIntervalSince1970: TimeInterval(reading.startTimeSeconds)),
                    startTimeSeconds: reading.startTimeSeconds,
                    startTimeMicroseconds: reading.startTimeMicroseconds,
                    listeningPorts: reading.listeningPorts,
                    isPaused: reading.isPaused
                )
            )
        }

        history = nextHistory
        return results
    }
}

public final class LibprocSampler: @unchecked Sendable {
    private let lock = NSLock()
    private var tracker = CPUDeltaTracker()
    private let timebaseNumer: UInt64
    private let timebaseDenom: UInt64

    public init() {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        self.timebaseNumer = UInt64(max(1, info.numer))
        self.timebaseDenom = UInt64(max(1, info.denom))
    }

    public static func logicalCPUCount() -> Int {
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.logicalcpu", &count, &size, nil, 0) == 0, count > 0 {
            return Int(count)
        }
        return max(1, ProcessInfo.processInfo.activeProcessorCount)
    }

    public static func decodeBoundedCString(_ raw: UnsafeRawBufferPointer) -> String {
        let bytes = raw.prefix(while: { $0 != 0 })
        return String(decoding: bytes, as: UTF8.self)
    }

    public static func processExecutablePath(pid: Int32) -> String {
        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        return pathBuffer.withUnsafeMutableBufferPointer { buf in
            guard let base = buf.baseAddress else { return "" }
            let len = proc_pidpath(pid, base, UInt32(buf.count - 1))
            if len > 0 {
                buf[buf.count - 1] = 0
                return String(cString: base)
            }
            return ""
        }
    }

    /// Reads TCP listening ports directly from Darwin's <libproc.h> (zero lsof / shell).
    public static func listeningTCPPorts(pid: Int32) -> [UInt16] {
        guard pid > 1 else { return [] }
        let fdSize = MemoryLayout<proc_fdinfo>.stride
        let estimatedBytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard estimatedBytes > 0 else { return [] }

        // Cap inspected file descriptors to keep memory & latency bounded
        let maxFDs = 4096
        let count = min(maxFDs, Int(estimatedBytes) / fdSize + 16)
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: count)
        let actualBytes = fds.withUnsafeMutableBytes { rawBuf -> Int32 in
            guard let base = rawBuf.baseAddress else { return 0 }
            return proc_pidinfo(pid, PROC_PIDLISTFDS, 0, base, Int32(rawBuf.count))
        }
        guard actualBytes > 0 else { return [] }

        let fdCount = min(count, Int(actualBytes) / fdSize)
        let sockSize = Int32(MemoryLayout<socket_fdinfo>.stride)
        var ports: Set<UInt16> = []

        for i in 0..<fdCount {
            let fd = fds[i]
            guard fd.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) else { continue }

            var sockInfo = socket_fdinfo()
            let got = withUnsafeMutablePointer(to: &sockInfo) { ptr in
                proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, ptr, sockSize)
            }
            guard got == sockSize else { continue }

            let family = sockInfo.psi.soi_family
            guard family == AF_INET || family == AF_INET6 else { continue }
            guard sockInfo.psi.soi_kind == SOCKINFO_TCP else { continue }

            let tcpInfo = sockInfo.psi.soi_proto.pri_tcp
            guard tcpInfo.tcpsi_state == TSI_S_LISTEN else { continue }

            let rawPort = UInt16(truncatingIfNeeded: tcpInfo.tcpsi_ini.insi_lport)
            let hostPort = UInt16(bigEndian: rawPort)
            if hostPort > 0 {
                ports.insert(hostPort)
            }
        }

        return ports.sorted()
    }

    public func sampleCurrentUserProcesses() -> [ProcessSample] {
        let currentUID = getuid()
        let nowTicks = mach_continuous_time()
        let nowNs = ticksToNanoseconds(nowTicks)

        let estimatedBytes = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard estimatedBytes > 0 else { return [] }

        let capacity = Int(estimatedBytes) / MemoryLayout<pid_t>.stride + 64
        var pids = [pid_t](repeating: 0, count: capacity)
        let actualBytes = pids.withUnsafeMutableBytes { rawBuf -> Int32 in
            guard let base = rawBuf.baseAddress else { return 0 }
            return proc_listpids(UInt32(PROC_ALL_PIDS), 0, base, Int32(rawBuf.count))
        }
        guard actualBytes > 0 else { return [] }

        let pidCount = Int(actualBytes) / MemoryLayout<pid_t>.stride
        var readings: [RawTaskReading] = []
        readings.reserveCapacity(min(pidCount, 512))

        let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.stride)
        let taskSize = Int32(MemoryLayout<proc_taskinfo>.stride)

        for i in 0..<pidCount {
            let pid = pids[i]
            if pid <= 0 { continue }

            var bsdInfo = proc_bsdinfo()
            let gotBsd = withUnsafeMutablePointer(to: &bsdInfo) { ptr in
                proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, ptr, bsdSize)
            }
            if gotBsd != bsdSize { continue }
            if bsdInfo.pbi_uid != currentUID { continue }

            var taskInfo = proc_taskinfo()
            let gotTask = withUnsafeMutablePointer(to: &taskInfo) { ptr in
                proc_pidinfo(pid, PROC_PIDTASKINFO, 0, ptr, taskSize)
            }
            if gotTask != taskSize { continue }

            let execPath = Self.processExecutablePath(pid: pid)
            let rawName: String = {
                if !execPath.isEmpty {
                    let fromPath = URL(fileURLWithPath: execPath).lastPathComponent
                    if !fromPath.isEmpty { return fromPath }
                }
                let fromBsdName = withUnsafeBytes(of: bsdInfo.pbi_name) { Self.decodeBoundedCString($0) }
                if !fromBsdName.isEmpty { return fromBsdName }
                return withUnsafeBytes(of: bsdInfo.pbi_comm) { Self.decodeBoundedCString($0) }
            }()

            let (sumTicks, overflow) = taskInfo.pti_total_user.addingReportingOverflow(taskInfo.pti_total_system)
            let totalTicks = overflow ? UInt64.max : sumTicks
            let totalCPUNs = ticksToNanoseconds(totalTicks)
            let isPaused = (bsdInfo.pbi_status == UInt32(SSTOP))

            // Only inspect sockets for non-system user processes to keep idle CPU near 0%
            let origin = BundlePathResolver.resolve(
                executablePath: execPath,
                fallbackName: rawName,
                selfExecutablePath: Bundle.main.executablePath
            )
            let ports = origin.isSystemImmutable ? [] : Self.listeningTCPPorts(pid: pid)

            readings.append(
                RawTaskReading(
                    pid: pid,
                    ppid: Int32(bsdInfo.pbi_ppid),
                    uid: bsdInfo.pbi_uid,
                    executablePath: execPath,
                    processName: rawName,
                    totalCPUNanoseconds: totalCPUNs,
                    residentBytes: taskInfo.pti_resident_size,
                    startTimeSeconds: Int64(bsdInfo.pbi_start_tvsec),
                    startTimeMicroseconds: Int64(bsdInfo.pbi_start_tvusec),
                    listeningPorts: ports,
                    isPaused: isPaused
                )
            )
        }

        lock.lock()
        defer { lock.unlock() }
        return tracker.computeSamples(readings: readings, timestampNanoseconds: nowNs)
    }

    private func ticksToNanoseconds(_ ticks: UInt64) -> UInt64 {
        let q = ticks / timebaseDenom
        let r = ticks % timebaseDenom
        let (high, ov1) = q.multipliedReportingOverflow(by: timebaseNumer)
        if ov1 { return UInt64.max }
        let (lowMul, ov2) = r.multipliedReportingOverflow(by: timebaseNumer)
        let low = ov2 ? UInt64.max : (lowMul / timebaseDenom)
        let (sum, ov3) = high.addingReportingOverflow(low)
        return ov3 ? UInt64.max : sum
    }
}
