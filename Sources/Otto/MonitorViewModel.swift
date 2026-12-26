import AppKit
import Foundation
import OttoCore
import ServiceManagement
@preconcurrency import UserNotifications

@MainActor
final class MonitorViewModel: NSObject, ObservableObject {
    @Published private(set) var snapshot: ScanSnapshot
    @Published var expandedGroupIDs: Set<String> = []
    @Published var showingSettings: Bool = false
    @Published private(set) var ignoredApps: [String] = []
    @Published private(set) var isTerminating: Bool = false
    @Published var lastFeedbackMessage: String? = nil
    @Published var recentlyIgnoredApp: String? = nil

    @Published var notificationsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(notificationsEnabled, forKey: "otto.notificationsEnabled")
            if notificationsEnabled {
                requestNotificationAuthorizationIfAvailable()
            }
        }
    }

    @Published var launchAtLoginEnabled: Bool {
        didSet {
            guard !isSyncingLaunchAtLogin else { return }
            updateLaunchAtLogin(launchAtLoginEnabled)
        }
    }

    var onMenuBarPresentationChanged: ((MenuBarStatusPresentation) -> Void)?

    private let sampler = LibprocSampler()
    private let leaveAloneStore = LeaveAloneStore()
    private let detector: BottleneckDetector
    private let terminator = ProcessTerminator()
    private let strings = OttoStrings.current
    private let logicalCores: Int

    private var pollTimer: Timer?
    private var undoClearTask: Task<Void, Never>?
    private var isPopoverOpen: Bool = false
    private var isSyncingLaunchAtLogin: Bool = false
    private var lastPresentation: MenuBarStatusPresentation?
    private var iconCache: [String: NSImage] = [:]
    private var pollGate = PollCadenceGate()
    private var lastSamples: [ProcessSample] = []

    private static let notificationCategoryID = "OTTO_BOTTLENECK_ALERT"
    private static let terminateActionID = "OTTO_TERMINATE_GROUP"

    override init() {
        let cores = LibprocSampler.logicalCPUCount()
        self.logicalCores = cores
        self.snapshot = .empty(logicalCores: cores)
        self.detector = BottleneckDetector(leaveAloneStore: leaveAloneStore)

        let notifSaved = UserDefaults.standard.object(forKey: "otto.notificationsEnabled") as? Bool ?? true
        self.notificationsEnabled = notifSaved
        self.launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
        self.ignoredApps = leaveAloneStore.allEntries()

        super.init()

        configureNotificationsIfBundled()
        schedulePollingTimer()
        primeInitialReadings()
    }

    func setPopoverOpen(_ isOpen: Bool) {
        guard isPopoverOpen != isOpen else { return }
        isPopoverOpen = isOpen
        schedulePollingTimer()
        if isOpen {
            syncLaunchAtLoginFromSystem()
            if pollGate.shouldResampleOnPopoverOpen(now: Date()) {
                performSinglePoll()
            }
        } else {
            showingSettings = false
        }
    }

    func refreshNow() {
        lastFeedbackMessage = nil
        guard pollGate.shouldResampleOnManualRefresh(now: Date()) else { return }
        performSinglePoll()
    }

    func toggleExpanded(_ id: String) {
        if expandedGroupIDs.contains(id) {
            expandedGroupIDs.remove(id)
        } else {
            expandedGroupIDs.insert(id)
        }
    }

    func terminateGroup(_ group: BottleneckGroup) {
        guard !isTerminating else { return }
        isTerminating = true
        Task {
            let result = await terminator.terminate(groups: [group])
            clearDeliveredNotifications(for: [group.id])
            finishCleanup(result: result)
        }
    }

    func terminateAll() {
        let targets = snapshot.groups
        guard !targets.isEmpty, !isTerminating else { return }
        isTerminating = true
        Task {
            let result = await terminator.terminate(groups: targets)
            clearDeliveredNotifications(for: targets.map(\.id))
            finishCleanup(result: result)
        }
    }

    func togglePause(_ group: BottleneckGroup) {
        guard !isTerminating else { return }
        let result = group.isPaused
            ? terminator.resume(group: group)
            : terminator.pause(group: group)

        if !result.affectedPIDs.isEmpty {
            lastFeedbackMessage = group.isPaused
                ? strings.resumedFeedback(name: group.displayName)
                : strings.pausedFeedback(name: group.displayName)
            if !group.isPaused {
                clearDeliveredNotifications(for: [group.id])
            }
        } else if !result.skippedPIDs.isEmpty {
            lastFeedbackMessage = strings.cleanupFailedFeedback
        }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 150_000_000)
            self.performSinglePoll()
        }
    }

    func ignoreApp(_ group: BottleneckGroup) {
        leaveAloneStore.add(group.displayName)
        ignoredApps = leaveAloneStore.allEntries()
        clearDeliveredNotifications(for: [group.id])

        recentlyIgnoredApp = group.displayName
        undoClearTask?.cancel()
        undoClearTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if !Task.isCancelled {
                self.recentlyIgnoredApp = nil
            }
        }

        reevaluateCachedOrPoll()
    }

    func undoRecentIgnore() {
        guard let appName = recentlyIgnoredApp else { return }
        undoClearTask?.cancel()
        recentlyIgnoredApp = nil
        removeIgnoredApp(appName)
    }

    func removeIgnoredApp(_ name: String) {
        leaveAloneStore.remove(name)
        ignoredApps = leaveAloneStore.allEntries()
        reevaluateCachedOrPoll()
    }

    func restoreDefaultIgnoredApps() {
        leaveAloneStore.resetToDefaults()
        ignoredApps = leaveAloneStore.allEntries()
        reevaluateCachedOrPoll()
    }

    func icon(for group: BottleneckGroup) -> NSImage? {
        if let cached = iconCache[group.id] {
            return cached
        }
        if let validPath = IconPathLookup.validBundlePath(
            outerBundlePath: group.outerBundlePath,
            displayName: group.displayName
        ) {
            let img = NSWorkspace.shared.icon(forFile: validPath)
            img.size = NSSize(width: 26, height: 26)
            iconCache[group.id] = img
            return img
        }
        return nil
    }

    func macSharePercent(for group: BottleneckGroup) -> Int {
        let macCap = Double(max(1, snapshot.logicalCores)) * 100.0
        let raw = (group.totalCPUPercent / macCap) * 100.0
        if group.totalCPUPercent < 0.5 { return 0 }
        return max(1, Int(raw.rounded()))
    }

    var hiddenDisplayPercent: Int {
        let totalHiddenCPU = snapshot.groups.reduce(0.0) { $0 + $1.totalCPUPercent }
        if totalHiddenCPU < 0.5 { return 0 }
        return max(1, Int(snapshot.hiddenWasteShareOfMac.rounded()))
    }

    // MARK: - Polling & Cleanup

    private func primeInitialReadings() {
        performSinglePoll()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            self.performSinglePoll()
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            self.performSinglePoll()
        }
    }

    private func schedulePollingTimer() {
        pollTimer?.invalidate()
        let interval: TimeInterval = isPopoverOpen ? 2.0 : 5.0
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.performSinglePoll()
            }
        }
        timer.tolerance = isPopoverOpen ? 0.25 : 0.8
        pollTimer = timer
    }

    private func performSinglePoll() {
        let now = Date()
        pollGate.recordPoll(at: now)
        let samples = sampler.sampleCurrentUserProcesses()
        lastSamples = samples
        evaluateAndPublish(samples: samples, now: now)
    }

    private func reevaluateCachedOrPoll() {
        let now = Date()
        if !lastSamples.isEmpty, !pollGate.shouldResampleOnManualRefresh(now: now) {
            evaluateAndPublish(samples: lastSamples, now: now)
        } else {
            performSinglePoll()
        }
    }

    private func evaluateAndPublish(samples: [ProcessSample], now: Date) {
        let runningApps: [RunningDockApp] = NSWorkspace.shared.runningApplications
            .filter { !$0.isTerminated }
            .map { app in
                let name = app.localizedName
                    ?? app.bundleURL?.deletingPathExtension().lastPathComponent
                    ?? ""
                return RunningDockApp(
                    displayName: name,
                    bundlePath: app.bundleURL?.path,
                    isRegularDockApp: app.activationPolicy == .regular
                )
            }

        let evaluation = detector.evaluate(
            samples: samples,
            runningApps: runningApps,
            logicalCores: logicalCores,
            now: now
        )

        applySnapshot(evaluation.snapshot)

        if notificationsEnabled {
            for group in evaluation.newlyNotifiableGroups {
                sendBottleneckNotification(for: group)
            }
        }
    }

    private func applySnapshot(_ newSnapshot: ScanSnapshot) {
        let previousIDs = Set(snapshot.groups.map(\.id))
        let activeIDs = Set(newSnapshot.groups.map(\.id))
        let resolvedIDs = Array(previousIDs.subtracting(activeIDs))
        if !resolvedIDs.isEmpty {
            clearDeliveredNotifications(for: resolvedIDs)
        }

        snapshot = newSnapshot
        expandedGroupIDs = expandedGroupIDs.intersection(activeIDs)

        let presentation = MenuBarStatusPresentation(snapshot: newSnapshot)
        if presentation != lastPresentation {
            lastPresentation = presentation
            onMenuBarPresentationChanged?(presentation)
        }
    }

    private func finishCleanup(result: CleanupResult) {
        isTerminating = false
        if !result.terminatedPIDs.isEmpty {
            let mem = formatMemory(result.freedMemoryMB)
            let macCap = Double(max(1, logicalCores)) * 100.0
            let pct = Int(((result.freedCPUPercent / macCap) * 100.0).rounded())
            lastFeedbackMessage = strings.freedFeedback(cpuPercent: pct, memoryText: mem)
        } else if !result.skippedPIDs.isEmpty {
            lastFeedbackMessage = strings.cleanupFailedFeedback
        }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            self.performSinglePoll()
        }
    }

    func formatMemory(_ mb: Double) -> String {
        if mb >= 1024.0 {
            return String(format: "%.1f GB", mb / 1024.0)
        }
        return String(format: "%.0f MB", mb)
    }

    // MARK: - Launch at Login

    private func syncLaunchAtLoginFromSystem() {
        let actual = (SMAppService.mainApp.status == .enabled)
        if launchAtLoginEnabled != actual {
            isSyncingLaunchAtLogin = true
            launchAtLoginEnabled = actual
            isSyncingLaunchAtLogin = false
        }
    }

    private func updateLaunchAtLogin(_ enabled: Bool) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                if SMAppService.mainApp.status == .enabled {
                    try SMAppService.mainApp.unregister()
                }
            }
        } catch {
            // Re-sync below to reflect real OS state
        }
        syncLaunchAtLoginFromSystem()
    }

    // MARK: - Native Notifications

    private var hasValidAppBundleForNotifications: Bool {
        guard let bundleID = Bundle.main.bundleIdentifier, !bundleID.isEmpty else {
            return false
        }
        return Bundle.main.bundlePath.lowercased().hasSuffix(".app")
    }

    private func configureNotificationsIfBundled() {
        guard hasValidAppBundleForNotifications else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let terminateAction = UNNotificationAction(
            identifier: Self.terminateActionID,
            title: strings.notificationTerminateAction,
            options: [.destructive]
        )
        let category = UNNotificationCategory(
            identifier: Self.notificationCategoryID,
            actions: [terminateAction],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])

        if notificationsEnabled {
            requestNotificationAuthorizationIfAvailable()
        }
    }

    private func requestNotificationAuthorizationIfAvailable() {
        guard hasValidAppBundleForNotifications else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func sendBottleneckNotification(for group: BottleneckGroup) {
        guard hasValidAppBundleForNotifications else { return }
        let pct = macSharePercent(for: group)
        let content = UNMutableNotificationContent()
        content.title = strings.notificationTitle(appName: group.displayName)
        content.body = strings.notificationBody(macPercent: pct, subtitle: group.subtitle)
        content.sound = .default
        content.categoryIdentifier = Self.notificationCategoryID
        content.userInfo = ["groupID": group.id]

        let req = UNNotificationRequest(
            identifier: "otto.bottleneck.\(group.id)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req)
    }

    private func clearDeliveredNotifications(for groupIDs: [String]) {
        guard hasValidAppBundleForNotifications, !groupIDs.isEmpty else { return }
        let ids = groupIDs.map { "otto.bottleneck.\($0)" }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
    }
}

extension MonitorViewModel: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let groupID = response.notification.request.content.userInfo["groupID"] as? String
        let actionID = response.actionIdentifier
        Task { @MainActor in
            if actionID == Self.terminateActionID,
               let id = groupID,
               let target = self.snapshot.groups.first(where: { $0.id == id }) {
                self.terminateGroup(target)
            }
        }
        completionHandler()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
