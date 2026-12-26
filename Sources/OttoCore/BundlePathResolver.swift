import Foundation

public enum BundlePathResolver {
    private static let immutableSystemPrefixes: [String] = [
        "/System/",
        "/usr/",
        "/bin/",
        "/sbin/",
        "/Library/Apple/",
        "/var/db/",
        "/private/var/db/"
    ]

    public static func resolve(
        executablePath: String,
        fallbackName: String,
        selfExecutablePath: String?
    ) -> ResolvedOrigin {
        let trimmedPath = executablePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let standardized = trimmedPath.isEmpty ? "" : (trimmedPath as NSString).standardizingPath
        let normalizedPath: String
        if standardized.hasPrefix("/var/folders/") {
            normalizedPath = "/private" + standardized
        } else {
            normalizedPath = standardized
        }

        let normalizedSelf: String? = selfExecutablePath.map { path in
            let std = (path as NSString).standardizingPath
            return std.hasPrefix("/var/folders/") ? "/private" + std : std
        }

        let isTranslocated = normalizedPath.contains("/AppTranslocation/")
        let components = normalizedPath.split(separator: "/", omittingEmptySubsequences: true)
        var outerAppIndex: Int? = nil
        for (idx, comp) in components.enumerated() {
            if comp.lowercased().hasSuffix(".app") {
                outerAppIndex = idx
                break
            }
        }

        let outerBundlePath: String?
        let displayName: String
        let groupID: String

        if let appIdx = outerAppIndex {
            let prefixComponents = components[0...appIdx]
            outerBundlePath = "/" + prefixComponents.joined(separator: "/")
            let appComponent = String(components[appIdx])
            let rawName = String(appComponent.dropLast(4))
            displayName = rawName.isEmpty ? fallbackDisplayName(from: normalizedPath, fallback: fallbackName) : rawName
            groupID = "app:\(displayName.lowercased())"
        } else {
            outerBundlePath = nil
            displayName = fallbackDisplayName(from: normalizedPath, fallback: fallbackName)
            groupID = "bin:\(displayName.lowercased())"
        }

        let isSelf: Bool = {
            if displayName.caseInsensitiveCompare("Otto") == .orderedSame {
                return true
            }
            if let selfPath = normalizedSelf, !selfPath.isEmpty {
                if normalizedPath == selfPath { return true }
                if let outer = outerBundlePath, selfPath.hasPrefix(outer + "/") { return true }
            }
            return false
        }()
        let isSystemPath = immutableSystemPrefixes.contains { prefix in
            normalizedPath.range(of: prefix, options: [.anchored, .caseInsensitive]) != nil
        }

        return ResolvedOrigin(
            groupID: groupID,
            displayName: displayName,
            outerBundlePath: outerBundlePath,
            isTranslocated: isTranslocated,
            isSystemImmutable: isSelf || isSystemPath
        )
    }

    private static func fallbackDisplayName(from path: String, fallback: String) -> String {
        let trimmedFallback = fallback.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedFallback.isEmpty {
            return trimmedFallback
        }
        let last = URL(fileURLWithPath: path).lastPathComponent
        return last.isEmpty ? "Processo desconhecido" : last
    }
}
