import Foundation

struct HostRepository {
    private struct Selection: Codable {
        let aliases: [String]
    }

    private var fileManager: FileManager {
        .default
    }

    var isInitialized: Bool {
        fileManager.fileExists(atPath: selectionURL.path)
    }

    func loadManagedHosts(
        using entries: [SSHConfigEntry]? = nil
    ) -> [ManagedHost] {
        guard let data = try? Data(contentsOf: selectionURL),
              let selection = try? JSONDecoder().decode(Selection.self, from: data) else {
            return [.local]
        }

        let entriesByAlias = Dictionary(
            uniqueKeysWithValues: (entries ?? SSHConfigRepository.loadEntries())
                .map { ($0.alias, $0) }
        )
        let remotes = selection.aliases.compactMap {
            entriesByAlias[$0]?.managedHost
        }
        return [.local] + remotes
    }

    func saveManagedAliases(_ aliases: [String]) throws {
        try fileManager.createDirectory(
            at: selectionURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let selection = Selection(aliases: Array(Set(aliases)).sorted())
        let data = try JSONEncoder().encode(selection)
        try data.write(to: selectionURL, options: .atomic)
    }

    private var selectionURL: URL {
        selectionURL(in: AppBrand.applicationSupportDirectory)
    }

    private func selectionURL(in directory: String) -> URL {
        let base = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? fileManager.homeDirectoryForCurrentUser
        return base
            .appendingPathComponent(directory, isDirectory: true)
            .appendingPathComponent("managed-hosts.json")
    }
}

enum SSHConfigRepository {
    static func loadEntries() -> [SSHConfigEntry] {
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".ssh/config")
        var visited = Set<String>()
        var sources: [String: String] = [:]
        collectAliases(from: root, visited: &visited, sources: &sources)

        return sources.keys.sorted().map { alias in
            let resolved = SSHTransport.resolvedConfiguration(for: alias)
            return SSHConfigEntry(
                alias: alias,
                hostName: resolved["hostname"] ?? alias,
                user: resolved["user"],
                port: resolved["port"].flatMap(Int.init),
                sourcePath: sources[alias] ?? root.path
            )
        }
    }

    private static func collectAliases(
        from url: URL,
        visited: inout Set<String>,
        sources: inout [String: String]
    ) {
        let standardizedPath = url.standardizedFileURL.path
        guard visited.insert(standardizedPath).inserted,
              let content = try? String(contentsOf: url, encoding: .utf8) else {
            return
        }

        for rawLine in content.components(separatedBy: .newlines) {
            let line = stripComment(rawLine)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            let fields = line.split(whereSeparator: \.isWhitespace).map(String.init)
            guard let keyword = fields.first?.lowercased() else { continue }

            if keyword == "include" {
                for pattern in fields.dropFirst() {
                    for includedURL in expandInclude(pattern, relativeTo: url) {
                        collectAliases(
                            from: includedURL,
                            visited: &visited,
                            sources: &sources
                        )
                    }
                }
                continue
            }

            guard keyword == "host" else { continue }
            for alias in fields.dropFirst() where isConcreteAlias(alias) {
                sources[alias] = sources[alias] ?? url.path
            }
        }
    }

    private static func stripComment(_ line: String) -> String {
        guard let index = line.firstIndex(of: "#") else { return line }
        return String(line[..<index])
    }

    private static func isConcreteAlias(_ alias: String) -> Bool {
        !alias.isEmpty
            && !alias.hasPrefix("!")
            && alias.rangeOfCharacter(from: CharacterSet(charactersIn: "*?")) == nil
    }

    private static func expandInclude(_ rawPattern: String, relativeTo configURL: URL) -> [URL] {
        let expanded = NSString(string: rawPattern).expandingTildeInPath
        let absolutePattern: String
        if expanded.hasPrefix("/") {
            absolutePattern = expanded
        } else {
            absolutePattern = configURL.deletingLastPathComponent()
                .appendingPathComponent(expanded)
                .path
        }

        let patternURL = URL(fileURLWithPath: absolutePattern)
        let directory = patternURL.deletingLastPathComponent()
        let filePattern = patternURL.lastPathComponent
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else {
            return []
        }

        return names
            .filter { wildcardMatch($0, pattern: filePattern) }
            .sorted()
            .map { directory.appendingPathComponent($0) }
    }

    private static func wildcardMatch(_ value: String, pattern: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: pattern)
            .replacingOccurrences(of: "\\*", with: ".*")
            .replacingOccurrences(of: "\\?", with: ".")
        return value.range(of: "^\(escaped)$", options: .regularExpression) != nil
    }
}
