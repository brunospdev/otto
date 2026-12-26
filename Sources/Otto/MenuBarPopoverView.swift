import AppKit
import OttoCore
import SwiftUI

struct MenuBarPopoverView: View {
    @ObservedObject var viewModel: MonitorViewModel

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Rectangle().fill(StatsTheme.divider).frame(height: 1)

            if viewModel.showingSettings {
                settingsSection
            } else {
                cpuGaugeSection
                Rectangle().fill(StatsTheme.divider).frame(height: 1)
                backgroundProcessesSection
            }
        }
        .frame(width: 320)
        .background(StatsTheme.windowBackground)
        .preferredColorScheme(.dark)
    }

    // MARK: - Top Bar (Stats style: centered title + subtle icons)

    private let strings = OttoStrings.current

    private var topBar: some View {
        HStack {
            Button {
                viewModel.refreshNow()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(StatsTheme.textSecondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("r", modifiers: .command)
            .help(strings.refreshTooltip)

            Spacer()

            Text("Otto")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(StatsTheme.textPrimary)

            Spacer()

            Button {
                withAnimation(.easeInOut(duration: 0.14)) {
                    viewModel.showingSettings.toggle()
                }
            } label: {
                Image(systemName: viewModel.showingSettings ? "xmark" : "gearshape.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(viewModel.showingSettings ? StatsTheme.cyan : StatsTheme.textSecondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(",", modifiers: .command)
            .help(strings.settingsTooltip)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: - CPU Ring Section (Exact Stats layout: Ring left + 3 lines right)

    private var cpuGaugeSection: some View {
        let openPct = Int(viewModel.snapshot.openAppsShareOfMac.rounded())
        let hiddenPct = viewModel.hiddenDisplayPercent
        let freePct = max(0, 100 - hiddenPct - openPct)

        return VStack(alignment: .leading, spacing: 10) {
            Text("CPU")
                .font(.system(size: 12.5, weight: .bold))
                .foregroundStyle(StatsTheme.textPrimary)

            HStack(spacing: 16) {
                StatsRingGauge(
                    hiddenShare: viewModel.snapshot.hiddenWasteShareOfMac,
                    openShare: viewModel.snapshot.openAppsShareOfMac,
                    centerPercent: hiddenPct
                )
                .padding(.leading, 6)

                VStack(spacing: 6) {
                    metricRow(color: StatsTheme.red, label: strings.backgroundMetricLabel, value: "\(hiddenPct)%")
                    metricRow(color: StatsTheme.cyan, label: strings.openAppsMetricLabel, value: "\(openPct)%")
                    metricRow(color: nil, label: strings.freeMetricLabel, value: "\(freePct)%")
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private func metricRow(color: Color?, label: String, value: String) -> some View {
        HStack(spacing: 6) {
            if let color {
                StatsColorSquare(color: color)
            }
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(StatsTheme.textSecondary)
            Spacer()
            Text(value)
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(StatsTheme.textPrimary)
        }
    }

    // MARK: - Background Processes List (Minimalist 1-line boxes + ⋯ menu)

    private var backgroundProcessesSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let ignored = viewModel.recentlyIgnoredApp {
                HStack(spacing: 8) {
                    Text(strings.ignoredToast(name: ignored))
                        .font(.system(size: 11))
                        .foregroundStyle(StatsTheme.textPrimary)
                    Spacer()
                    Button(strings.undoButton) {
                        viewModel.undoRecentIgnore()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(StatsTheme.cyan)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(StatsTheme.insetBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(StatsTheme.cyan.opacity(0.45), lineWidth: 1)
                )
            } else if let feedback = viewModel.lastFeedbackMessage {
                HStack(spacing: 6) {
                    StatsColorSquare(color: StatsTheme.cyan)
                    Text(feedback)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(StatsTheme.textPrimary)
                        .lineLimit(2)
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(StatsTheme.insetBackground)
                )
            }

            if viewModel.snapshot.groups.isEmpty {
                VStack(spacing: 3) {
                    Text(strings.emptyStateTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(StatsTheme.textPrimary)
                    Text(strings.emptyStateSubtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(StatsTheme.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .padding(.horizontal, 10)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(StatsTheme.insetBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(StatsTheme.insetBorder, lineWidth: 1)
                )
            } else {
                Text(strings.listSectionTitle)
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(StatsTheme.textPrimary)

                ScrollView(.vertical, showsIndicators: true) {
                    VStack(spacing: 7) {
                        ForEach(viewModel.snapshot.groups) { group in
                            processRow(for: group)
                        }
                    }
                }
                .frame(maxHeight: 240)

                let totalCount = viewModel.snapshot.groups.count
                Button {
                    viewModel.terminateAll()
                } label: {
                    Text(viewModel.isTerminating
                         ? strings.terminatingButton
                         : strings.terminateAllButton(count: totalCount))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(StatsCompactButtonStyle(primaryCyan: true))
                .disabled(viewModel.isTerminating)
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private func processRow(for group: BottleneckGroup) -> some View {
        let sharePct = viewModel.macSharePercent(for: group)
        let pctColor: Color = group.isPaused
            ? StatsTheme.textMuted
            : (group.kind == .closedAppResidual ? StatsTheme.red : StatsTheme.orange)
        let isExpanded = viewModel.expandedGroupIDs.contains(group.id)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                appIcon(for: group)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(group.displayName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(StatsTheme.textPrimary)
                        .lineLimit(1)

                    Text("\(group.subtitle) · \(viewModel.formatMemory(group.totalMemoryMB))")
                        .font(.system(size: 10.5))
                        .foregroundStyle(StatsTheme.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Text("\(sharePct)%")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(pctColor)

                Button(strings.terminateButton) {
                    viewModel.terminateGroup(group)
                }
                .buttonStyle(StatsCompactButtonStyle())
                .disabled(viewModel.isTerminating)

                Menu {
                    Button(isExpanded ? strings.hideDetailsAction : strings.showProcessesAction(count: group.processes.count)) {
                        withAnimation(.easeInOut(duration: 0.14)) {
                            viewModel.toggleExpanded(group.id)
                        }
                    }
                    Button(group.isPaused ? strings.resumeAction : strings.pauseAction) {
                        viewModel.togglePause(group)
                    }
                    Divider()
                    Button(strings.ignoreAppAction(name: group.displayName)) {
                        viewModel.ignoreApp(group)
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(StatsTheme.textMuted)
                        .frame(width: 18, height: 22)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(strings.moreOptionsTooltip)
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(group.processes, id: \.pid) { proc in
                        HStack {
                            Text(proc.processName)
                                .lineLimit(1)
                            Spacer()
                            let portSuffix = proc.listeningPorts.isEmpty
                                ? ""
                                : " · " + proc.listeningPorts.prefix(2).map { ":\($0)" }.joined(separator: ",")
                            Text("PID \(proc.pid)\(portSuffix) · \(String(format: "%.0f%%", proc.cpuPercent))")
                                .monospacedDigit()
                        }
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(StatsTheme.textMuted)
                    }
                }
                .padding(.top, 4)
                .padding(.leading, 34)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(StatsTheme.insetBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(StatsTheme.insetBorder, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func appIcon(for group: BottleneckGroup) -> some View {
        if let img = viewModel.icon(for: group) {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .frame(width: 26, height: 26)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(StatsTheme.buttonBackground)
                    .frame(width: 26, height: 26)
                Image(systemName: "app.dashed")
                    .font(.system(size: 13))
                    .foregroundStyle(StatsTheme.textSecondary)
            }
        }
    }

    // MARK: - Settings Section (Hidden behind ⚙︎ to keep main panel ultra-clean)

    private var settingsSection: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(strings.alertsToggleLabel)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(StatsTheme.textPrimary)
                Spacer()
                Toggle("", isOn: $viewModel.notificationsEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(StatsTheme.cyan)
            }

            HStack {
                Text(strings.launchAtLoginLabel)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(StatsTheme.textPrimary)
                Spacer()
                Toggle("", isOn: $viewModel.launchAtLoginEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(StatsTheme.cyan)
            }

            Rectangle().fill(StatsTheme.divider).frame(height: 1)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(strings.ignoredAppsHeader(count: viewModel.ignoredApps.count))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(StatsTheme.textPrimary)
                    Spacer()
                    Button(strings.restoreDefaultsButton) {
                        viewModel.restoreDefaultIgnoredApps()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(StatsTheme.cyan)
                }

                if viewModel.ignoredApps.isEmpty {
                    Text(strings.noIgnoredAppsLabel)
                        .font(.system(size: 11))
                        .foregroundStyle(StatsTheme.textSecondary)
                } else {
                    VStack(spacing: 4) {
                        ForEach(viewModel.ignoredApps, id: \.self) { name in
                            HStack {
                                Text(name)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(StatsTheme.textSecondary)
                                Spacer()
                                Button(strings.removeButton) {
                                    viewModel.removeIgnoredApp(name)
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(StatsTheme.red)
                            }
                        }
                    }
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(StatsTheme.insetBackground)
                    )
                }
            }

            Rectangle().fill(StatsTheme.divider).frame(height: 1)

            HStack {
                Button(strings.backButton) {
                    viewModel.showingSettings = false
                }
                .buttonStyle(StatsCompactButtonStyle())
                .keyboardShortcut(.escape, modifiers: [])

                Spacer()

                Button(strings.quitOttoButton) {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(StatsTheme.red)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}
