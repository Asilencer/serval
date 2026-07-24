import Foundation

struct MCPRepository: Sendable {
    func loadMCPs() -> [MCPData] {
        var loadedMCPs: [MCPData] = []
        let fileManager = FileManager.default
        let homeDir = NSHomeDirectory()

        if let effectiveMCPs = loadEffectiveMCPs(
            executableName: "codex",
            platform: "Codex",
            sourcePath: "codex mcp list --json"
        ) {
            loadedMCPs.append(contentsOf: effectiveMCPs)
        } else {
            let codexConfigPath = homeDir + "/.codex/config.toml"
            if let content = try? String(
                contentsOf: URL(fileURLWithPath: codexConfigPath),
                encoding: .utf8
            ) {
                loadedMCPs.append(
                    contentsOf: parseTOMLMCPServers(
                        content,
                        platform: "Codex",
                        sourcePath: "~/.codex/config.toml"
                    )
                )
            }
        }

        let claudeConfigPath = homeDir + "/.claude.json"
        if fileManager.fileExists(atPath: claudeConfigPath),
           let data = try? Data(contentsOf: URL(fileURLWithPath: claudeConfigPath)),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let projects = json["projects"] as? [String: Any] {
            for (projectPath, projectValue) in projects {
                guard let project = projectValue as? [String: Any] else { continue }
                let mcpServers = project["mcpServers"] as? [String: Any] ?? [:]
                let enabledList = project["enabledMcpjsonServers"] as? [String] ?? []
                let disabledList = project["disabledMcpjsonServers"] as? [String] ?? []

                for (name, serverConfig) in mcpServers {
                    guard let config = serverConfig as? [String: Any] else { continue }

                    var isEnabled = true
                    if disabledList.contains(name) {
                        isEnabled = false
                    } else if !enabledList.isEmpty {
                        isEnabled = enabledList.contains(name)
                    }

                    if loadedMCPs.contains(
                        where: {
                            $0.platform == "Claude"
                                && $0.name == name
                                && $0.scope == projectPath
                        }
                    ) {
                        continue
                    }

                    loadedMCPs.append(
                        MCPData(
                            name: name,
                            command: config["command"] as? String,
                            args: config["args"] as? [String],
                            url: config["url"] as? String,
                            env: config["env"] as? [String: String],
                            cwd: config["cwd"] as? String,
                            isEnabled: isEnabled,
                            platform: "Claude",
                            sourcePath: "~/.claude.json",
                            scope: projectPath
                        )
                    )
                }
            }
        }

        if let effectiveMCPs = loadEffectiveMCPs(
            executableName: "traecli",
            platform: "TraeX",
            sourcePath: "traecli mcp list --json"
        ) {
            loadedMCPs.append(contentsOf: effectiveMCPs)
        } else {
            let traecliConfigPath = homeDir + "/.trae/traecli.toml"
            if let content = try? String(
                contentsOf: URL(fileURLWithPath: traecliConfigPath),
                encoding: .utf8
            ) {
                loadedMCPs.append(
                    contentsOf: parseTOMLMCPServers(
                        content,
                        platform: "TraeX",
                        sourcePath: "~/.trae/traecli.toml"
                    )
                )
            }
        }

        return loadedMCPs.sorted {
            $0.platform < $1.platform
                || ($0.platform == $1.platform && $0.name < $1.name)
        }
    }

    private func parseTOMLMCPServers(
        _ content: String,
        platform: String,
        sourcePath: String
    ) -> [MCPData] {
        var result: [MCPData] = []
        var name: String?
        var command: String?
        var args: [String]?
        var url: String?
        var cwd: String?
        var isEnabled = true

        func flush() {
            guard let name else { return }
            result.append(
                MCPData(
                    name: name,
                    command: command,
                    args: args,
                    url: url,
                    env: nil,
                    cwd: cwd,
                    isEnabled: isEnabled,
                    platform: platform,
                    sourcePath: sourcePath,
                    transport: url == nil ? "stdio" : "http"
                )
            )
        }

        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if let serverName = tomlMCPServerName(from: line) {
                flush()
                name = serverName
                command = nil
                args = nil
                url = nil
                cwd = nil
                isEnabled = true
                continue
            }
            if line.hasPrefix("[") {
                flush()
                name = nil
                continue
            }
            guard name != nil, let separator = line.firstIndex(of: "=") else { continue }

            let key = line[..<separator].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: separator)...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let unquotedValue = value.trimmingCharacters(
                in: CharacterSet(charactersIn: "\"'")
            )
            switch key {
            case "command":
                command = unquotedValue
            case "args":
                args = (try? JSONSerialization.jsonObject(
                    with: Data(value.utf8)
                )) as? [String]
            case "url":
                url = unquotedValue
            case "cwd":
                cwd = unquotedValue
            case "enabled":
                isEnabled = value.lowercased().hasPrefix("true")
            case "disabled":
                isEnabled = !value.lowercased().hasPrefix("true")
            default:
                break
            }
        }
        flush()
        return result
    }

    private func loadEffectiveMCPs(
        executableName: String,
        platform: String,
        sourcePath: String
    ) -> [MCPData]? {
        guard let output = LocalAgentCLI.run(
            executableName,
            arguments: ["mcp", "list", "--json"]
        ),
        let json = try? JSONSerialization.jsonObject(with: output.data),
        let servers = json as? [[String: Any]] else {
            return nil
        }

        return servers.compactMap { server in
            guard let name = server["name"] as? String,
                  let transport = server["transport"] as? [String: Any] else {
                return nil
            }

            let environment = (transport["env"] as? [String: Any])?.reduce(
                into: [String: String]()
            ) { result, entry in
                guard let value = entry.value as? String else { return }
                result[entry.key] = value
            }

            return MCPData(
                name: name,
                command: transport["command"] as? String,
                args: transport["args"] as? [String],
                url: transport["url"] as? String,
                env: environment?.isEmpty == false ? environment : nil,
                cwd: transport["cwd"] as? String,
                isEnabled: server["enabled"] as? Bool ?? true,
                platform: platform,
                sourcePath: sourcePath,
                scope: nil,
                transport: transport["type"] as? String
            )
        }
    }

    private func tomlMCPServerName(from header: String) -> String? {
        guard header.hasPrefix("[mcp_servers."), header.hasSuffix("]") else { return nil }
        var name = String(header.dropFirst(13).dropLast())
        if name.hasPrefix("\"") && name.hasSuffix("\"") {
            name = String(name.dropFirst().dropLast())
        } else if name.contains(".") {
            return nil
        }
        return name.isEmpty ? nil : name
    }

    func setEnabled(_ mcp: MCPData, enabled: Bool) -> Bool {
        switch AgentPlatform.resolve(mcp.platform) {
        case .traex?:
            return setTraeXMCPEnabled(serverName: mcp.name, enabled: enabled)
        case .codex?:
            return setCodexMCPEnabled(serverName: mcp.name, enabled: enabled)
        case .claude?:
            return setClaudeMCPEnabled(
                serverName: mcp.name,
                enabled: enabled,
                projectPath: mcp.scope
            )
        default:
            return false
        }
    }

    private func setClaudeMCPEnabled(
        serverName: String,
        enabled: Bool,
        projectPath: String?
    ) -> Bool {
        let homeDir = NSHomeDirectory()
        let filePath = homeDir + "/.claude.json"
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: filePath),
              let data = fileManager.contents(atPath: filePath),
              var json = (try? JSONSerialization.jsonObject(with: data, options: []))
                as? [String: Any],
              var projects = json["projects"] as? [String: Any] else {
            return false
        }

        let targetProjectKeys: [String]
        if let projectPath, projects[projectPath] != nil {
            targetProjectKeys = [projectPath]
        } else {
            targetProjectKeys = projects.keys.sorted()
        }

        var didChange = false
        for key in targetProjectKeys {
            guard var project = projects[key] as? [String: Any] else { continue }
            let mcpServers = project["mcpServers"] as? [String: Any] ?? [:]
            guard mcpServers[serverName] != nil else { continue }

            var enabledList = project["enabledMcpjsonServers"] as? [String] ?? []
            var disabledList = project["disabledMcpjsonServers"] as? [String] ?? []

            if enabled {
                disabledList.removeAll(where: { $0 == serverName })
                if !enabledList.isEmpty && !enabledList.contains(serverName) {
                    enabledList.append(serverName)
                }
            } else {
                if !disabledList.contains(serverName) {
                    disabledList.append(serverName)
                }
                if !enabledList.isEmpty {
                    enabledList.removeAll(where: { $0 == serverName })
                }
            }

            project["enabledMcpjsonServers"] = enabledList
            project["disabledMcpjsonServers"] = disabledList
            projects[key] = project
            didChange = true
        }

        guard didChange else { return false }
        json["projects"] = projects

        do {
            let out = try JSONSerialization.data(
                withJSONObject: json,
                options: [.prettyPrinted, .sortedKeys]
            )
            try out.write(to: URL(fileURLWithPath: filePath), options: .atomic)
            return true
        } catch {
            diagLog(
                "local Claude MCP update failed: "
                    + error.localizedDescription
            )
            return false
        }
    }

    private func setCodexMCPEnabled(serverName: String, enabled: Bool) -> Bool {
        setTOMLMCPEnabled(
            serverName: serverName,
            enabled: enabled,
            filePath: NSHomeDirectory() + "/.codex/config.toml"
        )
    }

    private func setTraeXMCPEnabled(serverName: String, enabled: Bool) -> Bool {
        if LocalAgentCLI.run(
            "traecli",
            arguments: ["mcp", enabled ? "enable" : "disable", serverName]
        ) != nil {
            return true
        }

        return setTOMLMCPEnabled(
            serverName: serverName,
            enabled: enabled,
            filePath: NSHomeDirectory() + "/.trae/traecli.toml"
        )
    }

    private func setTOMLMCPEnabled(
        serverName: String,
        enabled: Bool,
        filePath: String
    ) -> Bool {
        guard let content = try? String(
            contentsOf: URL(fileURLWithPath: filePath),
            encoding: .utf8
        ) else {
            return false
        }

        var lines = content.components(separatedBy: .newlines)
        guard let start = lines.firstIndex(where: {
            tomlMCPServerName(
                from: $0.trimmingCharacters(in: .whitespacesAndNewlines)
            ) == serverName
        }) else {
            return false
        }

        let end = lines[(start + 1)...].firstIndex(where: {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("[")
        }) ?? lines.endIndex
        let stateLine = lines[(start + 1)..<end].firstIndex(where: {
            let line = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return line.hasPrefix("enabled =") || line.hasPrefix("disabled =")
        })

        if let stateLine {
            let usesDisabled = lines[stateLine]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .hasPrefix("disabled =")
            lines[stateLine] = usesDisabled
                ? "disabled = \(!enabled)"
                : "enabled = \(enabled)"
        } else {
            lines.insert("enabled = \(enabled)", at: start + 1)
        }

        do {
            try lines.joined(separator: "\n").write(
                to: URL(fileURLWithPath: filePath),
                atomically: true,
                encoding: .utf8
            )
            return true
        } catch {
            return false
        }
    }
}
