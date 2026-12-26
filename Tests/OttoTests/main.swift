import Darwin
import Foundation
import OttoCore

struct TestFailure: Error, CustomStringConvertible {
    let description: String
}

@MainActor
final class TestRunner {
    var passed = 0
    var failed = 0

    func expect(_ name: String, _ body: () throws -> Void) {
        do {
            try body()
            passed += 1
            print("PASS: \(name)")
        } catch {
            failed += 1
            print("FAIL: \(name) -> \(error)")
        }
    }

    func expectAsync(_ name: String, _ body: () async throws -> Void) async {
        do {
            try await body()
            passed += 1
            print("PASS: \(name)")
        } catch {
            failed += 1
            print("FAIL: \(name) -> \(error)")
        }
    }
}

func assertEqual<T: Equatable>(_ actual: T, _ expected: T, file: String = #fileID, line: Int = #line) throws {
    if actual != expected {
        throw TestFailure(description: "Expected \(expected), got \(actual) at \(file):\(line)")
    }
}

func assertApproxEqual(_ actual: Double, _ expected: Double, tolerance: Double = 0.05, file: String = #fileID, line: Int = #line) throws {
    if abs(actual - expected) > tolerance {
        throw TestFailure(description: "Expected ~\(expected) (±\(tolerance)), got \(actual) at \(file):\(line)")
    }
}

func assertTrue(_ condition: Bool, _ msg: String = "Expected true", file: String = #fileID, line: Int = #line) throws {
    if !condition {
        throw TestFailure(description: "\(msg) at \(file):\(line)")
    }
}

func assertFalse(_ condition: Bool, _ msg: String = "Expected false", file: String = #fileID, line: Int = #line) throws {
    if condition {
        throw TestFailure(description: "\(msg) at \(file):\(line)")
    }
}

@main
struct OttoTestsMain {
    static func main() async {
        let runner = TestRunner()
        func expect(_ name: String, _ body: () throws -> Void) { runner.expect(name, body) }
        func expectAsync(_ name: String, _ body: () async throws -> Void) async { await runner.expectAsync(name, body) }

        // 1. Bundle resolution & security
        expect("resolves translocated nested Electron helpers to outer OpenBot.app") {
            let crashpad = BundlePathResolver.resolve(
                executablePath: "/private/var/folders/b_/18xy/T/AppTranslocation/062F/d/OpenBot.app/Contents/Frameworks/Electron Framework.framework/Helpers/chrome_crashpad_handler",
                fallbackName: "chrome_crashpad_handler",
                selfExecutablePath: nil
            )
            let helper = BundlePathResolver.resolve(
                executablePath: "/var/folders/b_/18xy/T/AppTranslocation/062F/d/OpenBot.app/Contents/Frameworks/OpenBot Helper.app/Contents/MacOS/OpenBot Helper",
                fallbackName: "OpenBot Helper",
                selfExecutablePath: nil
            )
            try assertEqual(crashpad.displayName, "OpenBot")
            try assertEqual(crashpad.groupID, "app:openbot")
            try assertEqual(crashpad.isTranslocated, true)
            try assertEqual(helper.groupID, crashpad.groupID)
        }

        expect("resolves nested Antigravity Helper Renderer to outer Antigravity.app") {
            let origin = BundlePathResolver.resolve(
                executablePath: "/Applications/Antigravity.app/Contents/Frameworks/Antigravity Helper (Renderer).app/Contents/MacOS/Antigravity Helper (Renderer)",
                fallbackName: "Antigravity Helper (Renderer)",
                selfExecutablePath: nil
            )
            try assertEqual(origin.displayName, "Antigravity")
            try assertEqual(origin.outerBundlePath, "/Applications/Antigravity.app")
            try assertEqual(origin.isSystemImmutable, false)
        }

        expect("marks Apple system paths and Otto itself as system immutable") {
            let sys = BundlePathResolver.resolve(
                executablePath: "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer",
                fallbackName: "WindowServer",
                selfExecutablePath: nil
            )
            let selfBin = BundlePathResolver.resolve(
                executablePath: "/Applications/Otto.app/Contents/MacOS/Otto",
                fallbackName: "Otto",
                selfExecutablePath: "/Applications/Otto.app/Contents/MacOS/Otto"
            )
            try assertEqual(sys.isSystemImmutable, true)
            try assertEqual(selfBin.isSystemImmutable, true)
        }

        expect("security: BundlePathResolver blocks .. path traversal into /System and /usr") {
            let traversed = BundlePathResolver.resolve(
                executablePath: "/Applications/Fake.app/../../System/Library/CoreServices/Finder.app/Contents/MacOS/Finder",
                fallbackName: "Finder",
                selfExecutablePath: nil
            )
            try assertEqual(traversed.isSystemImmutable, true)
        }

        expect("security: BundlePathResolver blocks case-insensitive APFS system paths and /var/db") {
            let lowerSystem = BundlePathResolver.resolve(
                executablePath: "/system/Library/CoreServices/Finder.app/Contents/MacOS/Finder",
                fallbackName: "Finder",
                selfExecutablePath: nil
            )
            let upperUsr = BundlePathResolver.resolve(
                executablePath: "/USR/bin/env",
                fallbackName: "env",
                selfExecutablePath: nil
            )
            let varDb = BundlePathResolver.resolve(
                executablePath: "/private/var/db/helper",
                fallbackName: "helper",
                selfExecutablePath: nil
            )
            try assertEqual(lowerSystem.isSystemImmutable, true)
            try assertEqual(upperUsr.isSystemImmutable, true)
            try assertEqual(varDb.isSystemImmutable, true)
        }

        expect("security: decodeBoundedCString safely decodes full non-NUL buffer without over-reading") {
            let fullBytes: [UInt8] = Array("ABCDEFGHIJKLMNOP".utf8)
            let decoded = fullBytes.withUnsafeBytes { LibprocSampler.decodeBoundedCString($0) }
            try assertEqual(decoded, "ABCDEFGHIJKLMNOP")
        }

        // 2. Sampler & CPU delta
        expect("first sample reports 0% CPU and second sample computes exact core percentage") {
            var tracker = CPUDeltaTracker()
            let t0: UInt64 = 10_000_000_000
            let r0 = RawTaskReading(pid: 55855, ppid: 1, uid: 501, executablePath: "/tmp/OpenBot.app/Contents/MacOS/OpenBot Helper", processName: "OpenBot Helper", totalCPUNanoseconds: 3_600_000_000_000, residentBytes: 52 * 1_048_576, startTimeSeconds: 1_700_000_000)
            let first = tracker.computeSamples(readings: [r0], timestampNanoseconds: t0)
            try assertEqual(first[0].cpuPercent, 0.0)

            let r1 = RawTaskReading(pid: 55855, ppid: 1, uid: 501, executablePath: r0.executablePath, processName: r0.processName, totalCPUNanoseconds: 3_612_500_000_000, residentBytes: 52 * 1_048_576, startTimeSeconds: 1_700_000_000)
            let second = tracker.computeSamples(readings: [r1], timestampNanoseconds: t0 + 5_000_000_000)
            try assertApproxEqual(second[0].cpuPercent, 250.0, tolerance: 0.1)
        }

        expect("recycled PID with newer startTime clamps to 0% CPU") {
            var tracker = CPUDeltaTracker()
            let r0 = RawTaskReading(pid: 900, ppid: 1, uid: 501, executablePath: "/tmp/A.app/A", processName: "A", totalCPUNanoseconds: 50_000_000_000, residentBytes: 10_000_000, startTimeSeconds: 100)
            _ = tracker.computeSamples(readings: [r0], timestampNanoseconds: 1_000_000_000)
            let recycled = RawTaskReading(pid: 900, ppid: 1, uid: 501, executablePath: "/tmp/B.app/B", processName: "B", totalCPUNanoseconds: 100_000_000, residentBytes: 10_000_000, startTimeSeconds: 105)
            let out = tracker.computeSamples(readings: [recycled], timestampNanoseconds: 6_000_000_000)
            try assertEqual(out[0].cpuPercent, 0.0)
        }

        expect("live LibprocSampler enumerates current user processes including this test binary") {
            let sampler = LibprocSampler()
            let samples = sampler.sampleCurrentUserProcesses()
            try assertTrue(samples.contains(where: { $0.pid == getpid() }))
            try assertTrue(LibprocSampler.logicalCPUCount() >= 2)
        }

        expect("live LibprocSampler.listeningTCPPorts detects real bound TCP LISTEN socket on current process") {
            let sock = Darwin.socket(AF_INET, SOCK_STREAM, 0)
            try assertTrue(sock >= 0, "Failed to create socket")
            defer { Darwin.close(sock) }

            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = 0
            addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

            let bindRes = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            try assertEqual(bindRes, 0)
            try assertEqual(Darwin.listen(sock, 1), 0)

            var boundAddr = sockaddr_in()
            var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let nameRes = withUnsafeMutablePointer(to: &boundAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.getsockname(sock, $0, &boundLen)
                }
            }
            try assertEqual(nameRes, 0)
            let expectedPort = UInt16(bigEndian: boundAddr.sin_port)
            try assertTrue(expectedPort > 0)

            let ports = LibprocSampler.listeningTCPPorts(pid: getpid())
            try assertTrue(ports.contains(expectedPort), "Expected \(ports) to contain \(expectedPort)")
        }

        // 3. Detector & localization (PT-BR / EN)
        expect("OttoLanguage detects Portuguese for pt-* locales and English otherwise") {
            try assertEqual(OttoLanguage.detect(preferredLanguages: ["pt-BR", "en-US"]), .portuguese)
            try assertEqual(OttoLanguage.detect(preferredLanguages: ["pt-PT"]), .portuguese)
            try assertEqual(OttoLanguage.detect(preferredLanguages: ["pt"]), .portuguese)
            try assertEqual(OttoLanguage.detect(preferredLanguages: ["en-US", "pt-BR"]), .english)
            try assertEqual(OttoLanguage.detect(preferredLanguages: ["es-ES"]), .english)
            try assertEqual(OttoLanguage.detect(preferredLanguages: []), .english)
        }

        expect("OttoStrings provides plain PT-BR and EN copy without Unix jargon") {
            let pt = OttoStrings(language: .portuguese)
            let en = OttoStrings(language: .english)

            try assertEqual(pt.subtitleClosedApp, "App já fechado")
            try assertEqual(en.subtitleClosedApp, "App closed")
            try assertEqual(pt.subtitleBackground, "Em 2º plano")
            try assertEqual(en.subtitleBackground, "In background")
            try assertEqual(pt.terminateAllButton(count: 1), "Encerrar")
            try assertEqual(pt.terminateAllButton(count: 3), "Encerrar todos (3)")
            try assertEqual(en.terminateAllButton(count: 1), "Quit")
            try assertEqual(en.terminateAllButton(count: 3), "Quit all (3)")
            try assertEqual(pt.freedFeedback(cpuPercent: 12, memoryText: "240 MB"), "Liberados 12% de CPU · 240 MB")
            try assertEqual(en.freedFeedback(cpuPercent: 12, memoryText: "240 MB"), "Freed 12% CPU · 240 MB")
            try assertFalse(pt.explanation(name: "OpenBot", kind: .closedAppResidual, processCount: 2).lowercased().contains("órfã"))
            try assertFalse(en.explanation(name: "OpenBot", kind: .closedAppResidual, processCount: 2).lowercased().contains("orphan"))
        }

        expect("flags closed OpenBot residual after 2 polls with localized copy and notifies once after 20s") {
            let suiteName = "test.otto.\(UUID().uuidString)"
            let suite = UserDefaults(suiteName: suiteName)!
            defer { suite.removePersistentDomain(forName: suiteName) }

            let detectorPT = BottleneckDetector(leaveAloneStore: LeaveAloneStore(defaults: suite), bundleExists: { _ in false }, language: .portuguese)
            let detectorEN = BottleneckDetector(leaveAloneStore: LeaveAloneStore(defaults: suite), bundleExists: { _ in false }, language: .english)
            let t0 = Date(timeIntervalSince1970: 1_700_000_000)

            let openBotSamples = [
                ProcessSample(pid: 55855, ppid: 1, uid: 501, executablePath: "/private/var/folders/x/T/AppTranslocation/1/d/OpenBot.app/Contents/Frameworks/OpenBot Helper.app/Contents/MacOS/OpenBot Helper", processName: "OpenBot Helper", cpuPercent: 297.2, memoryMB: 38.0, startTime: t0.addingTimeInterval(-3600)),
                ProcessSample(pid: 54723, ppid: 1, uid: 501, executablePath: "/var/folders/x/T/AppTranslocation/1/d/OpenBot.app/Contents/Frameworks/Electron Framework.framework/Helpers/chrome_crashpad_handler", processName: "chrome_crashpad_handler", cpuPercent: 100.0, memoryMB: 14.0, startTime: t0.addingTimeInterval(-3600))
            ]

            let out1 = detectorPT.evaluate(samples: openBotSamples, runningApps: [], logicalCores: 8, now: t0)
            try assertEqual(out1.snapshot.groups.count, 0)

            let out2 = detectorPT.evaluate(samples: openBotSamples, runningApps: [], logicalCores: 8, now: t0.addingTimeInterval(5))
            try assertEqual(out2.snapshot.groups.count, 1)
            try assertEqual(out2.snapshot.groups[0].displayName, "OpenBot")
            try assertEqual(out2.snapshot.groups[0].kind, .closedAppResidual)
            try assertEqual(out2.snapshot.groups[0].subtitle, "App já fechado")
            try assertFalse(out2.snapshot.groups[0].explanation.lowercased().contains("órfã"))
            try assertEqual(out2.newlyNotifiableGroups.count, 0)

            _ = detectorEN.evaluate(samples: openBotSamples, runningApps: [], logicalCores: 8, now: t0)
            let outEN = detectorEN.evaluate(samples: openBotSamples, runningApps: [], logicalCores: 8, now: t0.addingTimeInterval(5))
            try assertEqual(outEN.snapshot.groups.count, 1)
            try assertEqual(outEN.snapshot.groups[0].subtitle, "App closed")

            let out3 = detectorPT.evaluate(samples: openBotSamples, runningApps: [], logicalCores: 8, now: t0.addingTimeInterval(21))
            try assertEqual(out3.newlyNotifiableGroups.count, 1)
            let out4 = detectorPT.evaluate(samples: openBotSamples, runningApps: [], logicalCores: 8, now: t0.addingTimeInterval(26))
            try assertEqual(out4.newlyNotifiableGroups.count, 0)
        }

        expect("flags detached dev server holding TCP port (:3000) with localized port subtitle") {
            let suiteName = "test.otto.devport.\(UUID().uuidString)"
            let suite = UserDefaults(suiteName: suiteName)!
            defer { suite.removePersistentDomain(forName: suiteName) }

            let detectorPT = BottleneckDetector(leaveAloneStore: LeaveAloneStore(defaults: suite), language: .portuguese)
            let detectorEN = BottleneckDetector(leaveAloneStore: LeaveAloneStore(defaults: suite), language: .english)
            let t0 = Date(timeIntervalSince1970: 1_700_000_000)

            let nodeServer = [
                ProcessSample(pid: 8801, ppid: 1, uid: 501, executablePath: "/opt/homebrew/bin/node", processName: "node", cpuPercent: 0.4, memoryMB: 140.0, startTime: t0, listeningPorts: [3000])
            ]

            _ = detectorPT.evaluate(samples: nodeServer, runningApps: [], logicalCores: 8, now: t0)
            let outPT = detectorPT.evaluate(samples: nodeServer, runningApps: [], logicalCores: 8, now: t0.addingTimeInterval(5))
            try assertEqual(outPT.snapshot.groups.count, 1)
            try assertEqual(outPT.snapshot.groups[0].listeningPorts, [3000])
            try assertEqual(outPT.snapshot.groups[0].subtitle, "Porta :3000")

            _ = detectorEN.evaluate(samples: nodeServer, runningApps: [], logicalCores: 8, now: t0)
            let outEN = detectorEN.evaluate(samples: nodeServer, runningApps: [], logicalCores: 8, now: t0.addingTimeInterval(5))
            try assertEqual(outEN.snapshot.groups.count, 1)
            try assertEqual(outEN.snapshot.groups[0].subtitle, "Port :3000")
        }

        expect("keeps paused group visible even at 0% CPU so user can resume or quit") {
            let suiteName = "test.otto.paused.\(UUID().uuidString)"
            let suite = UserDefaults(suiteName: suiteName)!
            defer { suite.removePersistentDomain(forName: suiteName) }

            let detectorPT = BottleneckDetector(leaveAloneStore: LeaveAloneStore(defaults: suite), language: .portuguese)
            let t0 = Date(timeIntervalSince1970: 1_700_000_000)
            let pausedProc = [
                ProcessSample(pid: 8802, ppid: 1, uid: 501, executablePath: "/Applications/Heavy.app/Contents/MacOS/Heavy", processName: "Heavy", cpuPercent: 0.0, memoryMB: 45.0, startTime: t0, isPaused: true)
            ]

            let out = detectorPT.evaluate(samples: pausedProc, runningApps: [], logicalCores: 8, now: t0)
            try assertEqual(out.snapshot.groups.count, 1)
            try assertEqual(out.snapshot.groups[0].isPaused, true)
            try assertEqual(out.snapshot.groups[0].subtitle, "Pausado")
        }

        expect("nested helpers of an open Dock app count toward openAppsShareOfMac and never flag") {
            let suiteName = "test.otto.\(UUID().uuidString)"
            let suite = UserDefaults(suiteName: suiteName)!
            defer { suite.removePersistentDomain(forName: suiteName) }

            let store = LeaveAloneStore(defaults: suite)
            store.remove("Antigravity")
            let detector = BottleneckDetector(leaveAloneStore: store, bundleExists: { _ in true })
            let t0 = Date()
            let helper = ProcessSample(pid: 61566, ppid: 61520, uid: 501, executablePath: "/Applications/Antigravity.app/Contents/Frameworks/Antigravity Helper (Renderer).app/Contents/MacOS/Antigravity Helper (Renderer)", processName: "Antigravity Helper (Renderer)", cpuPercent: 80.0, memoryMB: 450.0, startTime: t0)
            let dock = [RunningDockApp(displayName: "Antigravity", bundlePath: "/Applications/Antigravity.app", isRegularDockApp: true)]

            _ = detector.evaluate(samples: [helper], runningApps: dock, logicalCores: 8, now: t0)
            let out = detector.evaluate(samples: [helper], runningApps: dock, logicalCores: 8, now: t0.addingTimeInterval(5))
            try assertEqual(out.snapshot.groups.count, 0)
            try assertApproxEqual(out.snapshot.openAppsShareOfMac, 10.0, tolerance: 0.1)
        }

        expect("transient 1-poll CPU spike resets consecutive strikes when next poll drops idle") {
            let suiteName = "test.otto.\(UUID().uuidString)"
            let suite = UserDefaults(suiteName: suiteName)!
            defer { suite.removePersistentDomain(forName: suiteName) }

            let detector = BottleneckDetector(leaveAloneStore: LeaveAloneStore(defaults: suite), bundleExists: { _ in false })
            let t0 = Date()
            let spike = [ProcessSample(pid: 777, ppid: 1, uid: 501, executablePath: "/Applications/Rogue.app/Contents/MacOS/Helper", processName: "Helper", cpuPercent: 90.0, memoryMB: 40.0, startTime: t0)]
            let idle = [ProcessSample(pid: 777, ppid: 1, uid: 501, executablePath: "/Applications/Rogue.app/Contents/MacOS/Helper", processName: "Helper", cpuPercent: 0.3, memoryMB: 40.0, startTime: t0)]

            _ = detector.evaluate(samples: spike, runningApps: [], logicalCores: 8, now: t0)
            _ = detector.evaluate(samples: idle, runningApps: [], logicalCores: 8, now: t0.addingTimeInterval(5))
            let out = detector.evaluate(samples: spike, runningApps: [], logicalCores: 8, now: t0.addingTimeInterval(10))
            try assertEqual(out.snapshot.groups.count, 0)
        }

        expect("framework helper registered as .accessory with parent displayName and translocated ghost alongside installed Dock app both flag") {
            let suiteName = "test.otto.\(UUID().uuidString)"
            let suite = UserDefaults(suiteName: suiteName)!
            defer { suite.removePersistentDomain(forName: suiteName) }

            let detector = BottleneckDetector(leaveAloneStore: LeaveAloneStore(defaults: suite), bundleExists: { $0.hasPrefix("/Applications/") })
            let t0 = Date()
            let diaHelper = ProcessSample(pid: 4001, ppid: 1, uid: 501, executablePath: "/Applications/Dia.app/Contents/Frameworks/Dia Framework.framework/Helpers/Browser Helper.app/Contents/MacOS/Browser Helper", processName: "Browser Helper", cpuPercent: 18.0, memoryMB: 120.0, startTime: t0)
            let translocatedGhost = ProcessSample(pid: 4002, ppid: 1, uid: 501, executablePath: "/private/var/folders/b_/x/T/AppTranslocation/DEAD/d/OpenBot.app/Contents/Frameworks/OpenBot Helper.app/Contents/MacOS/OpenBot Helper", processName: "OpenBot Helper", cpuPercent: 95.0, memoryMB: 40.0, startTime: t0)
            let workspace = [
                RunningDockApp(displayName: "Dia", bundlePath: "/Applications/Dia.app/Contents/Frameworks/Dia Framework.framework/Helpers/Browser Helper.app", isRegularDockApp: false),
                RunningDockApp(displayName: "OpenBot", bundlePath: "/Applications/OpenBot.app", isRegularDockApp: true)
            ]

            _ = detector.evaluate(samples: [diaHelper, translocatedGhost], runningApps: workspace, logicalCores: 8, now: t0)
            let out = detector.evaluate(samples: [diaHelper, translocatedGhost], runningApps: workspace, logicalCores: 8, now: t0.addingTimeInterval(5))
            try assertEqual(out.snapshot.groups.count, 2)
            try assertTrue(out.snapshot.groups.allSatisfy { $0.kind == .closedAppResidual })
        }

        expect("closed app PlugIns .appex extension with PPID 1 classifies as .windowlessBackground instead of closedAppResidual") {
            let suiteName = "test.otto.\(UUID().uuidString)"
            let suite = UserDefaults(suiteName: suiteName)!
            defer { suite.removePersistentDomain(forName: suiteName) }

            let detector = BottleneckDetector(leaveAloneStore: LeaveAloneStore(defaults: suite), bundleExists: { _ in true })
            let t0 = Date()
            let appex = ProcessSample(pid: 4100, ppid: 1, uid: 501, executablePath: "/Applications/WhatsApp.app/Contents/PlugIns/ServiceExtension.appex/Contents/MacOS/ServiceExtension", processName: "ServiceExtension", cpuPercent: 0.2, memoryMB: 180.0, startTime: t0)

            _ = detector.evaluate(samples: [appex], runningApps: [], logicalCores: 8, now: t0)
            let out = detector.evaluate(samples: [appex], runningApps: [], logicalCores: 8, now: t0.addingTimeInterval(5))
            try assertEqual(out.snapshot.groups.count, 0)
        }

        // 4. Presentation & Cadence
        expect("MenuBarStatusPresentation formats clean, active, and 0% CPU RAM-only states cleanly") {
            let clean = MenuBarStatusPresentation(snapshot: .empty(logicalCores: 8))
            try assertEqual(clean.count, 0)
            try assertEqual(clean.wastePercent, 0)
            try assertEqual(clean.severity, .clean)

            let ramSample = ProcessSample(pid: 51, ppid: 1, uid: getuid(), executablePath: "/tmp/IdleMem.app/IdleMem", processName: "IdleMem", cpuPercent: 0.0, memoryMB: 240.0, startTime: Date())
            let ramGroup = BottleneckGroup(id: "app:idlemem", displayName: "IdleMem", outerBundlePath: nil, kind: .closedAppResidual, totalCPUPercent: 0.0, totalMemoryMB: 240.0, processes: [ramSample], oldestStartTime: Date(), subtitle: "App já fechado", explanation: "ok")
            let ramPres = MenuBarStatusPresentation(snapshot: ScanSnapshot(timestamp: Date(), logicalCores: 8, hiddenWasteShareOfMac: 0.0, openAppsShareOfMac: 4.0, groups: [ramGroup]))
            try assertEqual(ramPres.count, 1)
            try assertEqual(ramPres.wastePercent, 0)
        }

        expect("IconPathLookup skips unmounted AppTranslocation and rejects traversal names") {
            try assertEqual(IconPathLookup.validBundlePath(outerBundlePath: "/private/var/folders/dead/T/AppTranslocation/UUID/d/OpenBot.app", displayName: "OpenBot", searchRoots: ["/nonexistent"], fileExists: { _ in false }), nil)
            try assertEqual(IconPathLookup.validBundlePath(outerBundlePath: nil, displayName: "../System", searchRoots: ["/Applications"], fileExists: { _ in true }), nil)
            try assertEqual(IconPathLookup.validBundlePath(outerBundlePath: nil, displayName: "Stats", searchRoots: ["/Applications"], fileExists: { $0 == "/Applications/Stats.app" }), "/Applications/Stats.app")
        }

        expect("PollCadenceGate prevents sub-second micro-polls on popover open and rapid refresh clicks") {
            var gate = PollCadenceGate(popoverOpenMinInterval: 0.8, manualRefreshMinInterval: 0.5)
            let t0 = Date(timeIntervalSince1970: 1_000)
            gate.recordPoll(at: t0)
            try assertFalse(gate.shouldResampleOnPopoverOpen(now: t0.addingTimeInterval(0.25)))
            try assertTrue(gate.shouldResampleOnPopoverOpen(now: t0.addingTimeInterval(0.85)))
            try assertFalse(gate.shouldResampleOnManualRefresh(now: t0.addingTimeInterval(0.20)))
            try assertTrue(gate.shouldResampleOnManualRefresh(now: t0.addingTimeInterval(0.55)))
        }

        // 5. Terminator & TOCTOU security
        await expectAsync("security: ProcessTerminator refuses to signal recycled PID whose startTimeSeconds changed (TOCTOU)") {
            final class SignalLog: @unchecked Sendable {
                private let lock = NSLock()
                var pids: [Int32] = []
                func record(_ pid: Int32) {
                    lock.lock(); pids.append(pid); lock.unlock()
                }
            }
            let log = SignalLog()
            let sample = ProcessSample(pid: 4242, ppid: 1, uid: getuid(), executablePath: "/Applications/Old.app/Contents/MacOS/Old", processName: "Old", cpuPercent: 80, memoryMB: 100, startTime: Date(timeIntervalSince1970: 1_700_000_000), startTimeSeconds: 1_700_000_000)
            let group = BottleneckGroup(id: "app:old", displayName: "Old", outerBundlePath: "/Applications/Old.app", kind: .closedAppResidual, totalCPUPercent: 80, totalMemoryMB: 100, processes: [sample], oldestStartTime: sample.startTime, subtitle: "App já fechado", explanation: "Fechado")

            let terminator = ProcessTerminator(
                gracePeriodNanoseconds: 10_000_000,
                identityVerifier: { _, _, expectedStart, _ in expectedStart == 9_999_999_999 },
                signalSender: { pid, _ in log.record(pid); return 0 },
                livenessChecker: { _ in true }
            )
            let res = await terminator.terminate(groups: [group])
            try assertEqual(log.pids.count, 0)
            try assertEqual(res.terminatedPIDs.count, 0)
            try assertEqual(res.skippedPIDs, [4242])
        }

        await expectAsync("security: ProcessTerminator aborts Stage 2 SIGKILL if PID identity changes after SIGTERM (Stage 2 TOCTOU)") {
            final class Stage2Recorder: @unchecked Sendable {
                private let lock = NSLock()
                var verifyCalls = 0
                var signals: [Int32] = []
                func nextVerify() -> Bool {
                    lock.lock()
                    defer { lock.unlock() }
                    verifyCalls += 1
                    return verifyCalls == 1 // Passes Stage 1, fails Stage 2 (PID reused)
                }
                func record(signal: Int32) {
                    lock.lock(); signals.append(signal); lock.unlock()
                }
            }
            let rec = Stage2Recorder()
            let sample = ProcessSample(pid: 4244, ppid: 1, uid: getuid(), executablePath: "/Applications/Old.app/Contents/MacOS/Old", processName: "Old", cpuPercent: 60, memoryMB: 90, startTime: Date(timeIntervalSince1970: 1_700_000_000), startTimeSeconds: 1_700_000_000, startTimeMicroseconds: 123_456)
            let group = BottleneckGroup(id: "app:old2", displayName: "Old", outerBundlePath: "/Applications/Old.app", kind: .closedAppResidual, totalCPUPercent: 60, totalMemoryMB: 90, processes: [sample], oldestStartTime: sample.startTime, subtitle: "App closed", explanation: "Closed")

            let terminator = ProcessTerminator(
                gracePeriodNanoseconds: 10_000_000,
                identityVerifier: { _, _, _, expectedUsec in
                    guard expectedUsec == 123_456 else { return false }
                    return rec.nextVerify()
                },
                signalSender: { _, sig in rec.record(signal: sig); return 0 },
                livenessChecker: { _ in true }
            )
            let res = await terminator.terminate(groups: [group])
            try assertEqual(rec.signals, [SIGTERM])
            try assertEqual(res.terminatedPIDs.count, 0)
            try assertEqual(res.skippedPIDs, [4244])
        }

        await expectAsync("security: ProcessTerminator.pause and resume enforce TOCTOU identity verification") {
            final class SigRec: @unchecked Sendable {
                private let lock = NSLock()
                var signals: [Int32] = []
                func record(_ sig: Int32) { lock.lock(); signals.append(sig); lock.unlock() }
            }
            let rec = SigRec()
            let sample = ProcessSample(pid: 4245, ppid: 1, uid: getuid(), executablePath: "/Applications/Heavy.app/Contents/MacOS/Heavy", processName: "Heavy", cpuPercent: 75, memoryMB: 200, startTime: Date(timeIntervalSince1970: 1_700_000_000), startTimeSeconds: 1_700_000_000, startTimeMicroseconds: 555)
            let group = BottleneckGroup(id: "app:heavy", displayName: "Heavy", outerBundlePath: "/Applications/Heavy.app", kind: .windowlessBackground, totalCPUPercent: 75, totalMemoryMB: 200, processes: [sample], oldestStartTime: sample.startTime, subtitle: "In background", explanation: "Heavy")

            let rejectingTerminator = ProcessTerminator(
                identityVerifier: { _, _, _, _ in false },
                signalSender: { _, sig in rec.record(sig); return 0 }
            )
            let rejected = rejectingTerminator.pause(group: group)
            try assertEqual(rejected.affectedPIDs.count, 0)
            try assertEqual(rejected.skippedPIDs, [4245])
            try assertEqual(rec.signals.count, 0)

            let acceptingTerminator = ProcessTerminator(
                identityVerifier: { _, _, _, usec in usec == 555 },
                signalSender: { _, sig in rec.record(sig); return 0 }
            )
            let paused = acceptingTerminator.pause(group: group)
            let resumed = acceptingTerminator.resume(group: group)
            try assertEqual(paused.affectedPIDs, [4245])
            try assertEqual(resumed.affectedPIDs, [4245])
            try assertEqual(rec.signals, [SIGSTOP, SIGCONT])
        }

        await expectAsync("ProcessTerminator counts only actually cleaned PIDs when signal fails with EPERM") {
            let sample = ProcessSample(pid: 4243, ppid: 1, uid: getuid(), executablePath: "/Applications/Locked.app/Locked", processName: "Locked", cpuPercent: 40, memoryMB: 120, startTime: Date())
            let group = BottleneckGroup(id: "app:locked", displayName: "Locked", outerBundlePath: nil, kind: .closedAppResidual, totalCPUPercent: 40, totalMemoryMB: 120, processes: [sample], oldestStartTime: Date(), subtitle: "App já fechado", explanation: "ok")
            let terminator = ProcessTerminator(
                gracePeriodNanoseconds: 10_000_000,
                identityVerifier: { _, _, _, _ in true },
                signalSender: { _, _ in errno = EPERM; return -1 },
                livenessChecker: { _ in true }
            )
            let res = await terminator.terminate(groups: [group])
            try assertEqual(res.terminatedPIDs.count, 0)
            try assertEqual(res.freedCPUPercent, 0.0)
            try assertEqual(res.freedMemoryMB, 0.0)
        }

        await expectAsync("terminates SIGTERM-ignoring process via SIGKILL escalation and skips vanished PIDs") {
            let appRoot = "/tmp/TestStuckApp_\(getpid()).app"
            let macOSDir = "\(appRoot)/Contents/MacOS"
            let srcPath = "\(appRoot)/stuck.c"
            let binPath = "\(macOSDir)/StuckHelper"
            try FileManager.default.createDirectory(atPath: macOSDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(atPath: appRoot) }

            try "#include <signal.h>\n#include <unistd.h>\nint main(void) { signal(SIGTERM, SIG_IGN); while (1) { sleep(1); } return 0; }\n"
                .write(toFile: srcPath, atomically: true, encoding: .utf8)

            let compiler = Process()
            compiler.executableURL = URL(fileURLWithPath: "/usr/bin/clang")
            compiler.arguments = [srcPath, "-o", binPath]
            try compiler.run()
            compiler.waitUntilExit()
            try assertEqual(compiler.terminationStatus, 0)

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: binPath)
            try proc.run()
            let stuckPID = proc.processIdentifier
            defer { _ = Darwin.kill(stuckPID, SIGKILL) }
            try await Task.sleep(nanoseconds: 150_000_000)

            let sampler = LibprocSampler()
            let liveSamples = sampler.sampleCurrentUserProcesses()
            guard let liveStuck = liveSamples.first(where: { $0.pid == stuckPID }) else {
                throw TestFailure(description: "Could not sample spawned stuckPID \(stuckPID)")
            }

            let fakeDeadPID: Int32 = 999_991
            let deadSample = ProcessSample(pid: fakeDeadPID, ppid: 1, uid: getuid(), executablePath: "/tmp/Stuck.app/Contents/MacOS/Gone", processName: "Gone", cpuPercent: 20.0, memoryMB: 10.0, startTime: Date())
            let stuckSample = ProcessSample(pid: stuckPID, ppid: liveStuck.ppid, uid: liveStuck.uid, executablePath: liveStuck.executablePath, processName: liveStuck.processName, cpuPercent: 100.0, memoryMB: 25.0, startTime: liveStuck.startTime, startTimeSeconds: liveStuck.startTimeSeconds, startTimeMicroseconds: liveStuck.startTimeMicroseconds)
            let group = BottleneckGroup(id: "app:stuck", displayName: "Stuck", outerBundlePath: appRoot, kind: .closedAppResidual, totalCPUPercent: 120.0, totalMemoryMB: 35.0, processes: [stuckSample, deadSample], oldestStartTime: liveStuck.startTime, subtitle: "App já fechado", explanation: "Teste")

            let terminator = ProcessTerminator(gracePeriodNanoseconds: 250_000_000)
            let result = await terminator.terminate(groups: [group])
            proc.waitUntilExit()

            try assertFalse(proc.isRunning)
            try assertTrue(result.terminatedPIDs.contains(stuckPID))
            try assertTrue(result.skippedPIDs.contains(fakeDeadPID))
            try assertApproxEqual(result.freedCPUPercent, 100.0, tolerance: 0.1)
        }

        // 6. Live detached orphan E2E
        await expectAsync("end-to-end live sampler + detector + terminator catches and cleans real detached closed .app spinner") {
            let appRoot = "/tmp/FakeGhostE2E_\(getpid()).app"
            let fakeBundleDir = "\(appRoot)/Contents/MacOS"
            let fakeSource = "\(appRoot)/spinner.c"
            let fakeBinary = "\(fakeBundleDir)/FakeGhostHelper"
            try FileManager.default.createDirectory(atPath: fakeBundleDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(atPath: appRoot) }

            try "int main(void) { volatile unsigned long i = 0; while (1) { i++; } return 0; }\n"
                .write(toFile: fakeSource, atomically: true, encoding: .utf8)

            let compiler = Process()
            compiler.executableURL = URL(fileURLWithPath: "/usr/bin/clang")
            compiler.arguments = ["-O0", fakeSource, "-o", fakeBinary]
            try compiler.run()
            compiler.waitUntilExit()
            try assertEqual(compiler.terminationStatus, 0)

            let launcher = Process()
            launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
            launcher.arguments = ["-c", "\"\(fakeBinary)\" >/dev/null 2>&1 & echo $!"]
            let pipe = Pipe()
            launcher.standardOutput = pipe
            try launcher.run()
            launcher.waitUntilExit()

            let pidString = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard let orphanPID = Int32(pidString), orphanPID > 1 else {
                throw TestFailure(description: "Failed to parse detached PID: \(pidString)")
            }
            defer { _ = Darwin.kill(orphanPID, SIGKILL) }

            let suiteName = "test.otto.e2e.\(UUID().uuidString)"
            let suite = UserDefaults(suiteName: suiteName)!
            defer { suite.removePersistentDomain(forName: suiteName) }

            let sampler = LibprocSampler()
            let detector = BottleneckDetector(leaveAloneStore: LeaveAloneStore(defaults: suite))
            let cores = LibprocSampler.logicalCPUCount()

            _ = sampler.sampleCurrentUserProcesses()
            try await Task.sleep(nanoseconds: 250_000_000)
            let s1 = sampler.sampleCurrentUserProcesses()
            _ = detector.evaluate(samples: s1, runningApps: [], logicalCores: cores, now: Date())

            try await Task.sleep(nanoseconds: 250_000_000)
            let s2 = sampler.sampleCurrentUserProcesses()
            let eval2 = detector.evaluate(samples: s2, runningApps: [], logicalCores: cores, now: Date().addingTimeInterval(5))

            let expectedAppName = "FakeGhostE2E_\(getpid())"
            guard let caught = eval2.snapshot.groups.first(where: { $0.displayName == expectedAppName }) else {
                throw TestFailure(description: "Expected live detector to catch \(expectedAppName), got \(eval2.snapshot.groups.map(\.displayName))")
            }
            try assertEqual(caught.kind, .closedAppResidual)
            try assertEqual(caught.subtitle, OttoStrings.current.subtitleClosedApp)
            try assertTrue(caught.totalCPUPercent >= 5.0)

            let cleanup = await ProcessTerminator(gracePeriodNanoseconds: 200_000_000).terminate(groups: [caught])
            try assertTrue(cleanup.terminatedPIDs.contains(orphanPID))
            try assertTrue(Darwin.kill(orphanPID, 0) != 0)
        }

        print("\nSummary: \(runner.passed)/\(runner.passed + runner.failed) tests passed")
        if runner.failed > 0 {
            Foundation.exit(1)
        }
    }
}
