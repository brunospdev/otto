import Foundation

public enum OttoLanguage: String, Sendable, Equatable {
    case portuguese
    case english

    public static var current: OttoLanguage {
        detect(preferredLanguages: Locale.preferredLanguages)
    }

    public static func detect(preferredLanguages: [String]) -> OttoLanguage {
        guard let first = preferredLanguages.first?.lowercased() else {
            return .english
        }
        if first == "pt" || first.hasPrefix("pt-") || first.hasPrefix("pt_") {
            return .portuguese
        }
        return .english
    }
}

public struct OttoStrings: Sendable, Equatable {
    public let language: OttoLanguage

    public init(language: OttoLanguage = .current) {
        self.language = language
    }

    public static var current: OttoStrings {
        OttoStrings(language: .current)
    }

    private var isPT: Bool { language == .portuguese }

    // MARK: - Top bar & tooltips
    public var refreshTooltip: String { isPT ? "Atualizar agora (⌘R)" : "Refresh now (⌘R)" }
    public var settingsTooltip: String { isPT ? "Ajustes (⌘,)" : "Settings (⌘,)" }
    public var moreOptionsTooltip: String { isPT ? "Mais opções" : "More options" }

    public func statusTooltip(count: Int) -> String {
        if count == 0 {
            return isPT ? "Otto — Nada pesando em 2º plano" : "Otto — Nothing weighing down your Mac"
        }
        if isPT {
            return count == 1
                ? "Otto — 1 app pesando em 2º plano"
                : "Otto — \(count) apps pesando em 2º plano"
        }
        return count == 1
            ? "Otto — 1 app running heavily in background"
            : "Otto — \(count) apps running heavily in background"
    }

    // MARK: - CPU section
    public var backgroundMetricLabel: String { isPT ? "Em 2º plano:" : "Background:" }
    public var openAppsMetricLabel: String { isPT ? "Apps abertos:" : "Open apps:" }
    public var freeMetricLabel: String { isPT ? "Livre:" : "Free:" }

    // MARK: - Empty state & list header
    public var emptyStateTitle: String { isPT ? "Nada pesando em 2º plano" : "Nothing weighing in background" }
    public var emptyStateSubtitle: String {
        isPT
            ? "Só os seus apps abertos estão usando o Mac."
            : "Only your open apps are using your Mac."
    }
    public var listSectionTitle: String { isPT ? "Pesando sem janela aberta" : "Heavy without an open window" }

    // MARK: - Bottleneck subtitles & explanations
    public var subtitleClosedApp: String { isPT ? "App já fechado" : "App closed" }
    public var subtitleBackground: String { isPT ? "Em 2º plano" : "In background" }
    public var subtitlePaused: String { isPT ? "Pausado" : "Paused" }

    public func subtitlePorts(_ ports: [UInt16]) -> String {
        guard !ports.isEmpty else { return subtitleBackground }
        if ports.count == 1 {
            return isPT ? "Porta :\(ports[0])" : "Port :\(ports[0])"
        }
        let shown = ports.prefix(2).map { ":\($0)" }.joined(separator: ", ")
        let extra = ports.count > 2 ? " +\(ports.count - 2)" : ""
        return isPT ? "Portas \(shown)\(extra)" : "Ports \(shown)\(extra)"
    }

    public func groupSubtitle(kind: BottleneckKind, listeningPorts: [UInt16], isPaused: Bool) -> String {
        if isPaused {
            if !listeningPorts.isEmpty {
                return "\(subtitlePaused) · \(subtitlePorts(listeningPorts))"
            }
            return subtitlePaused
        }
        if !listeningPorts.isEmpty {
            return subtitlePorts(listeningPorts)
        }
        return kind == .closedAppResidual ? subtitleClosedApp : subtitleBackground
    }

    public func explanation(name: String, kind: BottleneckKind, processCount: Int) -> String {
        switch kind {
        case .closedAppResidual:
            if isPT {
                let suffix = processCount == 1 ? "1 processo continuou ativo" : "\(processCount) processos continuaram ativos"
                return "O \(name) já foi fechado, mas \(suffix) em segundo plano."
            }
            let suffix = processCount == 1 ? "1 process stayed active" : "\(processCount) processes stayed active"
            return "\(name) is already closed, but \(suffix) in the background."
        case .windowlessBackground:
            if isPT {
                return "O \(name) está rodando em segundo plano sem janela aberta."
            }
            return "\(name) is running in the background without an open window."
        }
    }

    // MARK: - Row actions & buttons
    public var terminateButton: String { isPT ? "Encerrar" : "Quit" }
    public var terminatingButton: String { isPT ? "Encerrando..." : "Quitting..." }

    public func terminateAllButton(count: Int) -> String {
        if count == 1 {
            return terminateButton
        }
        return isPT ? "Encerrar todos (\(count))" : "Quit all (\(count))"
    }

    public var hideDetailsAction: String { isPT ? "Ocultar detalhes" : "Hide details" }
    public func showProcessesAction(count: Int) -> String {
        isPT ? "Ver processos (\(count))" : "Show processes (\(count))"
    }
    public var pauseAction: String { isPT ? "Pausar" : "Pause" }
    public var resumeAction: String { isPT ? "Retomar" : "Resume" }
    public func ignoreAppAction(name: String) -> String {
        isPT ? "Ignorar \(name)" : "Ignore \(name)"
    }
    public func pausedFeedback(name: String) -> String {
        isPT ? "\(name) pausado (0% CPU)" : "Paused \(name) (0% CPU)"
    }
    public func resumedFeedback(name: String) -> String {
        isPT ? "\(name) retomado" : "Resumed \(name)"
    }
    public func ignoredToast(name: String) -> String {
        isPT ? "\(name) ignorado." : "Ignored \(name)."
    }
    public var undoButton: String { isPT ? "Desfazer" : "Undo" }

    // MARK: - Cleanup feedback
    public func freedFeedback(cpuPercent: Int, memoryText: String) -> String {
        if cpuPercent > 0 {
            return isPT
                ? "Liberados \(cpuPercent)% de CPU · \(memoryText)"
                : "Freed \(cpuPercent)% CPU · \(memoryText)"
        }
        return isPT
            ? "Liberados \(memoryText) de memória"
            : "Freed \(memoryText) of memory"
    }

    public var cleanupFailedFeedback: String {
        isPT
            ? "Não foi possível encerrar (permissão ou processo recriado)."
            : "Could not quit (permission denied or process respawned)."
    }

    // MARK: - Settings
    public var alertsToggleLabel: String { isPT ? "Avisar sobre gargalos" : "Alert on bottlenecks" }
    public var launchAtLoginLabel: String { isPT ? "Iniciar com o Mac" : "Launch at login" }
    public func ignoredAppsHeader(count: Int) -> String {
        isPT ? "Apps ignorados (\(count))" : "Ignored apps (\(count))"
    }
    public var restoreDefaultsButton: String { isPT ? "Restaurar" : "Reset" }
    public var noIgnoredAppsLabel: String { isPT ? "Nenhum app ignorado." : "No ignored apps." }
    public var removeButton: String { isPT ? "Remover" : "Remove" }
    public var backButton: String { isPT ? "Voltar" : "Back" }
    public var quitOttoButton: String { isPT ? "Sair do Otto" : "Quit Otto" }

    // MARK: - Notifications
    public var notificationTerminateAction: String { isPT ? "Encerrar agora" : "Quit now" }
    public func notificationTitle(appName: String) -> String {
        isPT
            ? "\(appName) pesando em 2º plano"
            : "\(appName) running heavy in background"
    }
    public func notificationBody(macPercent: Int, subtitle: String) -> String {
        isPT
            ? "\(macPercent)% do Mac · \(subtitle)"
            : "\(macPercent)% of Mac · \(subtitle)"
    }
}
