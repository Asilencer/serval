import SwiftUI
import Foundation

struct ConfigRepository: Sendable {
    func loadPrompts() -> [PromptData] {
        let fileManager = FileManager.default
        let homeDirectory = fileManager.homeDirectoryForCurrentUser
        let basicFiles = [
            (
                name: "Claude 全局规则",
                path: ".claude/CLAUDE.md",
                desc: "Claude Code CLI 的全局 CLAUDE.md 文件，对当前用户的所有项目生效。",
                color: platformAccentColor(for: "Claude")
            ),
            (
                name: "Codex 全局规则",
                path: ".codex/AGENTS.md",
                desc: "Codex AI 代理引擎在本地读取的默认全局系统提示词及规则文件。",
                color: platformAccentColor(for: "Codex")
            ),
            (
                name: "TraeX 全局规则",
                path: ".trae/AGENTS.md",
                desc: "TraeX CLI 对当前用户所有项目生效的全局规则文件。",
                color: platformAccentColor(for: "TraeX")
            )
        ]

        var loadedPrompts: [PromptData] = []

        for target in basicFiles {
            let fileURL = homeDirectory.appendingPathComponent(target.path)
            let isEnabled = fileManager.fileExists(atPath: fileURL.path)
            let content: String

            if isEnabled {
                do {
                    content = try String(contentsOf: fileURL, encoding: .utf8)
                } catch {
                    content = "Error reading file: \(error.localizedDescription)"
                }
            } else {
                content = """
                // ⚠️ 当前设备未找到该全局配置文件，保存后将自动创建。
                //
                // 此处写入你希望应用于所有项目的最高级别提示词...
                """
            }

            loadedPrompts.append(
                PromptData(
                    name: target.name,
                    subtitle: "路径: ~/\(target.path)",
                    description: target.desc,
                    iconName: "text.quote",
                    color: target.color,
                    filePath: fileURL.path,
                    content: content,
                    isEnabled: isEnabled
                )
            )
        }

        return loadedPrompts
    }

    func loadHooks() -> [HookData] {
        let fileManager = FileManager.default
        let homeDirectory = fileManager.homeDirectoryForCurrentUser
        var loadedHooks: [HookData] = []

        let claudeSettingsPath = homeDirectory.appendingPathComponent(".claude/settings.json").path
        if let data = fileManager.contents(atPath: claudeSettingsPath),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let hooksObj = json["hooks"] as? [String: Any] {
            for (eventName, eventsList) in hooksObj {
                if let events = eventsList as? [[String: Any]], !events.isEmpty {
                    for event in events {
                        let matcher = event["matcher"] as? String
                        if let hookActions = event["hooks"] as? [[String: Any]], !hookActions.isEmpty {
                            for action in hookActions {
                                if let command = action["command"] as? String {
                                    loadedHooks.append(
                                        HookData(
                                            platform: "Claude",
                                            eventName: eventName,
                                            command: command,
                                            filePath: claudeSettingsPath,
                                            matcher: matcher?.isEmpty == false ? matcher : nil,
                                            isEnabled: true
                                        )
                                    )
                                }
                            }
                        } else {
                            loadedHooks.append(
                                HookData(
                                    platform: "Claude",
                                    eventName: eventName,
                                    command: nil,
                                    filePath: claudeSettingsPath,
                                    matcher: matcher?.isEmpty == false ? matcher : nil,
                                    isEnabled: false
                                )
                            )
                        }
                    }
                } else {
                    loadedHooks.append(
                        HookData(
                            platform: "Claude",
                            eventName: eventName,
                            command: nil,
                            filePath: claudeSettingsPath,
                            matcher: nil,
                            isEnabled: false
                        )
                    )
                }
            }
        }

        let codexHooksPath = homeDirectory.appendingPathComponent(".codex/hooks.json").path
        if let data = fileManager.contents(atPath: codexHooksPath),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let hooksObj = json["hooks"] as? [String: Any] {
            for (eventName, eventsList) in hooksObj {
                if let events = eventsList as? [[String: Any]], !events.isEmpty {
                    for event in events {
                        let matcher = event["matcher"] as? String
                        if let hookActions = event["hooks"] as? [[String: Any]], !hookActions.isEmpty {
                            for action in hookActions {
                                if let command = action["command"] as? String {
                                    loadedHooks.append(
                                        HookData(
                                            platform: "Codex",
                                            eventName: eventName,
                                            command: command,
                                            filePath: codexHooksPath,
                                            matcher: matcher?.isEmpty == false ? matcher : nil,
                                            isEnabled: true
                                        )
                                    )
                                }
                            }
                        } else {
                            loadedHooks.append(
                                HookData(
                                    platform: "Codex",
                                    eventName: eventName,
                                    command: nil,
                                    filePath: codexHooksPath,
                                    matcher: matcher?.isEmpty == false ? matcher : nil,
                                    isEnabled: false
                                )
                            )
                        }
                    }
                } else {
                    loadedHooks.append(
                        HookData(
                            platform: "Codex",
                            eventName: eventName,
                            command: nil,
                            filePath: codexHooksPath,
                            matcher: nil,
                            isEnabled: false
                        )
                    )
                }
            }
        }

        loadedHooks.append(contentsOf: loadTraeXHooks())
        return loadedHooks.sorted {
            $0.platform < $1.platform
                || ($0.platform == $1.platform && $0.eventName < $1.eventName)
        }
    }

    private func loadTraeXHooks() -> [HookData] {
        let trustedEventsByPlugin = trustedTraeXHookEvents()
        guard !trustedEventsByPlugin.isEmpty,
              let plugins = loadTraeXPluginsFromCLI() else {
            return []
        }

        return plugins.filter(\.isEnabled).flatMap { plugin -> [HookData] in
            let pluginID = "\(plugin.name)@\(plugin.author)"
            guard let trustedEvents = trustedEventsByPlugin[pluginID] else { return [] }
            let manifestPaths = [
                plugin.installPath + "/.codex-plugin/plugin.json",
                plugin.installPath + "/.claude-plugin/plugin.json"
            ]
            guard let manifestPath = manifestPaths.first(where: {
                FileManager.default.fileExists(atPath: $0)
            }),
            let manifestData = FileManager.default.contents(atPath: manifestPath),
            let manifest = try? JSONSerialization.jsonObject(with: manifestData) as? [String: Any],
            let hooksReference = manifest["hooks"] as? String else {
                return []
            }

            let hooksPath = URL(fileURLWithPath: plugin.installPath)
                .appendingPathComponent(
                    hooksReference.replacingOccurrences(of: "./", with: "")
                )
                .path
            guard let hooksData = FileManager.default.contents(atPath: hooksPath),
                  let hooksJSON = try? JSONSerialization.jsonObject(with: hooksData) as? [String: Any],
                  let hooks = hooksJSON["hooks"] as? [String: Any] else {
                return []
            }

            return hooks.flatMap { eventName, value -> [HookData] in
                guard trustedEvents.contains(normalizedHookEvent(eventName)),
                      let groups = value as? [[String: Any]] else {
                    return []
                }

                return groups.flatMap { group -> [HookData] in
                    let matcher = group["matcher"] as? String
                    let actions = group["hooks"] as? [[String: Any]] ?? []
                    return actions.compactMap { action in
                        guard let command = action["command"] as? String else { return nil }
                        return HookData(
                            platform: "TraeX",
                            eventName: eventName,
                            command: command,
                            filePath: hooksPath,
                            matcher: matcher?.isEmpty == false ? matcher : nil,
                            isEnabled: true
                        )
                    }
                }
            }
        }
    }

    private func trustedTraeXHookEvents() -> [String: Set<String>] {
        let configPath = NSHomeDirectory() + "/.trae/traecli.toml"
        guard let content = try? String(
            contentsOf: URL(fileURLWithPath: configPath),
            encoding: .utf8
        ) else {
            return [:]
        }

        var result: [String: Set<String>] = [:]
        for line in content.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("[hooks.state.\""), trimmed.hasSuffix("\"]") else {
                continue
            }
            let key = String(trimmed.dropFirst(14).dropLast(2))
            let components = key.components(separatedBy: ":")
            guard components.count >= 3 else { continue }
            result[components[0], default: []].insert(components[2])
        }
        return result
    }

    private func normalizedHookEvent(_ eventName: String) -> String {
        eventName.replacingOccurrences(
            of: "([a-z0-9])([A-Z])",
            with: "$1_$2",
            options: .regularExpression
        ).lowercased()
    }

    func loadPlugins() -> [PluginData] {
        var loadedPlugins: [PluginData] = []
        let fileManager = FileManager.default

        let claudePluginsPath = NSHomeDirectory() + "/.claude/plugins/installed_plugins.json"
        if fileManager.fileExists(atPath: claudePluginsPath),
           let data = try? Data(contentsOf: URL(fileURLWithPath: claudePluginsPath)),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let pluginsDict = json["plugins"] as? [String: Any] {
            for (pluginKey, pluginArray) in pluginsDict {
                var name = pluginKey
                var author = "Unknown"
                let parts = pluginKey.components(separatedBy: "@")
                if parts.count == 2 {
                    name = parts[0]
                    author = parts[1]
                }

                guard let pluginsList = pluginArray as? [[String: Any]] else {
                    continue
                }

                for plugin in pluginsList {
                    let version = plugin["version"] as? String ?? "1.0.0"
                    let scope = plugin["scope"] as? String ?? "user"
                    let path = plugin["installPath"] as? String ?? ""
                    let expandedPath = NSString(string: path).expandingTildeInPath
                    let hasGitSha = plugin["gitCommitSha"] != nil
                    let hasGitDir = fileManager.fileExists(atPath: expandedPath + "/.git")

                    loadedPlugins.append(
                        PluginData(
                            name: name,
                            author: author,
                            version: version,
                            scope: scope,
                            installPath: expandedPath,
                            platform: "Claude",
                            isGitRepo: hasGitSha || hasGitDir
                        )
                    )
                }
            }
        }

        if let codexPlugins = loadCodexPluginsFromCLI() {
            loadedPlugins.append(contentsOf: codexPlugins)
        } else {
            let codexConfigPath = NSHomeDirectory() + "/.codex/config.toml"
            if fileManager.fileExists(atPath: codexConfigPath),
               let content = try? String(
                   contentsOf: URL(fileURLWithPath: codexConfigPath),
                   encoding: .utf8
               ) {
                let lines = content.components(separatedBy: .newlines)
                var currentPluginKey: String?
                var currentEnabled = true

                func flushCodexPluginIfNeeded() {
                    guard let key = currentPluginKey else { return }
                    let parts = key.components(separatedBy: "@")
                    let name = parts.first ?? key
                    let author = parts.count > 1 ? parts[1] : "Unknown"
                    loadedPlugins.append(
                        PluginData(
                            name: name,
                            author: author,
                            version: "1.0.0",
                            scope: "user",
                            installPath: "~/.codex/config.toml",
                            platform: "Codex",
                            isGitRepo: true,
                            isEnabled: currentEnabled
                        )
                    )
                }

                for line in lines {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix("[plugins.\"") && trimmed.hasSuffix("\"]") {
                        flushCodexPluginIfNeeded()
                        currentPluginKey = String(trimmed.dropFirst(10).dropLast(2))
                        currentEnabled = true
                        continue
                    }

                    guard currentPluginKey != nil else { continue }

                    if trimmed.hasPrefix("[") {
                        flushCodexPluginIfNeeded()
                        currentPluginKey = nil
                        currentEnabled = true
                        continue
                    }

                    guard trimmed.hasPrefix("enabled"),
                          let eq = trimmed.firstIndex(of: "=") else {
                        continue
                    }

                    let value = trimmed[trimmed.index(after: eq)...]
                        .trimmingCharacters(in: .whitespaces)
                    if value.lowercased().hasPrefix("false") {
                        currentEnabled = false
                    } else if value.lowercased().hasPrefix("true") {
                        currentEnabled = true
                    }
                }

                flushCodexPluginIfNeeded()
            }
        }

        if let traexPlugins = loadTraeXPluginsFromCLI() {
            loadedPlugins.append(contentsOf: traexPlugins)
        } else {
            let traecliConfigPath = NSHomeDirectory() + "/.trae/traecli.toml"
            if fileManager.fileExists(atPath: traecliConfigPath),
               let content = try? String(
                   contentsOf: URL(fileURLWithPath: traecliConfigPath),
                   encoding: .utf8
               ) {
                for (key, enabled) in parseTraeXPluginStates(content) {
                    let parts = key.split(separator: "@", maxSplits: 1).map(String.init)
                    loadedPlugins.append(
                        PluginData(
                            name: parts.first ?? key,
                            author: parts.count > 1 ? parts[1] : "Unknown",
                            version: "",
                            scope: "user",
                            installPath: traecliConfigPath,
                            platform: "TraeX",
                            isGitRepo: false,
                            isEnabled: enabled
                        )
                    )
                }
            }
        }

        return loadedPlugins.sorted(by: {
            $0.platform < $1.platform || ($0.platform == $1.platform && $0.name < $1.name)
        })
    }

    private func loadCodexPluginsFromCLI() -> [PluginData]? {
        guard let output = LocalAgentCLI.run(
            "codex",
            arguments: ["plugin", "list", "--json"]
        ),
        let json = try? JSONSerialization.jsonObject(with: output.data) as? [String: Any],
        let installed = json["installed"] as? [[String: Any]] else {
            return nil
        }

        return installed.compactMap { plugin in
            guard let name = plugin["name"] as? String else { return nil }
            let source = plugin["source"] as? [String: Any]
            let installPath = source?["path"] as? String ?? ""
            return PluginData(
                name: name,
                author: plugin["marketplaceName"] as? String ?? "Unknown",
                version: plugin["version"] as? String ?? "",
                scope: "user",
                installPath: installPath,
                platform: "Codex",
                isGitRepo: FileManager.default.fileExists(atPath: installPath + "/.git"),
                isEnabled: plugin["enabled"] as? Bool ?? true
            )
        }
    }

    private func loadTraeXPluginsFromCLI() -> [PluginData]? {
        guard let output = LocalAgentCLI.run("traecli", arguments: ["plugin", "list"]) else {
            return nil
        }

        var plugins: [PluginData] = []
        var name: String?
        var installPath = ""
        var pluginID = ""
        var isEnabled = true

        func flush() {
            guard let name else { return }
            let author = pluginID.split(separator: "@", maxSplits: 1).last.map(String.init)
                ?? "Unknown"
            plugins.append(
                PluginData(
                    name: name,
                    author: author,
                    version: pluginVersion(at: installPath),
                    scope: "user",
                    installPath: installPath,
                    platform: "TraeX",
                    isGitRepo: FileManager.default.fileExists(atPath: installPath + "/.git"),
                    isEnabled: isEnabled
                )
            )
        }

        for rawLine in output.text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("✓ ") || line.hasPrefix("✗ ") {
                flush()
                isEnabled = line.hasPrefix("✓ ")
                name = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                installPath = ""
                pluginID = ""
            } else if line.hasPrefix("From "),
                      let separator = line.range(of: ": ") {
                installPath = String(line[separator.upperBound...])
            } else if line.hasPrefix("id: ") {
                pluginID = String(line.dropFirst(4))
            }
        }
        flush()
        return plugins
    }

    private func pluginVersion(at installPath: String) -> String {
        let candidates = [
            installPath + "/.codex-plugin/plugin.json",
            installPath + "/.claude-plugin/plugin.json"
        ]
        for path in candidates {
            guard let data = FileManager.default.contents(atPath: path),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let version = json["version"] as? String else {
                continue
            }
            return version
        }
        return ""
    }

    private func parseTraeXPluginStates(_ content: String) -> [(String, Bool)] {
        var results: [(String, Bool)] = []
        var currentKey: String?
        var isEnabled = true

        func flush() {
            guard let currentKey else { return }
            results.append((currentKey, isEnabled))
        }

        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("[plugins."), line.hasSuffix("]") {
                flush()
                var key = String(line.dropFirst(9).dropLast())
                if key.hasPrefix("\"") && key.hasSuffix("\"") {
                    key = String(key.dropFirst().dropLast())
                }
                currentKey = key
                isEnabled = true
                continue
            }
            if line.hasPrefix("[") {
                flush()
                currentKey = nil
                continue
            }
            if currentKey != nil, line.hasPrefix("enabled"),
               let separator = line.firstIndex(of: "=") {
                let value = line[line.index(after: separator)...]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                isEnabled = value.lowercased().hasPrefix("true")
            }
        }

        flush()
        return results
    }
}
