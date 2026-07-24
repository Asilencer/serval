import Foundation

final class RemoteAgentRepository: @unchecked Sendable {
    enum RemoteAgentError: LocalizedError {
        case missingHostAlias
        case unsupportedOperatingSystem(String)
        case invalidConfiguration(String)
        case invalidSkillName
        case unsafeSkillPath(String)
        case unsupportedOperation(String)

        var errorDescription: String? {
            switch self {
            case .missingHostAlias:
                return "远程主机缺少 SSH Config 别名"
            case .unsupportedOperatingSystem(let value):
                return "仅支持 Linux 远程主机，当前为 \(value)"
            case .invalidConfiguration(let path):
                return "无法解析远程配置：\(path)"
            case .invalidSkillName:
                return "技能名称无效"
            case .unsafeSkillPath(let path):
                return "拒绝操作非 Serval 管理目录中的技能：\(path)"
            case .unsupportedOperation(let message):
                return message
            }
        }
    }

    private struct RemoteContext {
        let home: String
        let hostName: String
    }

    private struct RemoteSkillRecord {
        let scope: SkillInstallScope
        let name: String
        let location: String
        let resolvedPath: String
        let manifest: String
        let isGitRepo: Bool
    }

    let host: ManagedHost
    let transport: SSHTransport
    private let contextLock = NSLock()
    private var cachedContext: RemoteContext?

    init(host: ManagedHost) throws {
        guard let alias = host.sshAlias else {
            throw RemoteAgentError.missingHostAlias
        }
        self.host = host
        self.transport = try SSHTransport(alias: alias)
    }

    func validateLinux() throws {
        _ = try context()
    }

    func loadPrompts() throws -> [PromptData] {
        let context = try context()
        let targets = [
            (
                platform: "Claude",
                name: "Claude 全局规则",
                relativePath: ".claude/CLAUDE.md",
                description: "Claude Code CLI 的全局规则文件。"
            ),
            (
                platform: "Codex",
                name: "Codex 全局规则",
                relativePath: ".codex/AGENTS.md",
                description: "Codex CLI 的全局规则文件。"
            ),
            (
                platform: "TraeX",
                name: "TraeX 全局规则",
                relativePath: ".trae/AGENTS.md",
                description: "TraeX CLI 的全局规则文件。"
            )
        ]

        return targets.map { target in
            let path = context.home + "/" + target.relativePath
            let snapshot = try? transport.readTextFileSnapshot(at: path)
            return PromptData(
                name: target.name,
                subtitle: "远程路径: \(abbreviate(path, home: context.home))",
                description: target.description,
                iconName: "text.quote",
                color: platformAccentColor(for: target.platform),
                filePath: path,
                content: snapshot?.content ?? missingPromptPlaceholder,
                isEnabled: snapshot != nil,
                revision: snapshot?.revision,
                originalFileExists: snapshot != nil,
                hostID: host.id
            )
        }
    }

    func loadMCPs() throws -> [MCPData] {
        let context = try context()
        var result: [MCPData] = []

        if let output = try? transport.runExecutable(
            "codex",
            arguments: ["mcp", "list", "--json"]
        ) {
            result += parseEffectiveMCPs(
                output,
                platform: "Codex",
                sourcePath: "codex mcp list --json"
            )
        } else if let config = readOptional(context.home + "/.codex/config.toml") {
            result += parseTOMLMCPs(
                config,
                platform: "Codex",
                sourcePath: "~/.codex/config.toml"
            )
        }

        if let content = readOptional(context.home + "/.claude.json"),
           let data = content.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let projects = json["projects"] as? [String: Any] {
            for (projectPath, value) in projects {
                guard let project = value as? [String: Any] else { continue }
                let servers = project["mcpServers"] as? [String: Any] ?? [:]
                let enabled = project["enabledMcpjsonServers"] as? [String] ?? []
                let disabled = project["disabledMcpjsonServers"] as? [String] ?? []
                for (name, raw) in servers {
                    guard let config = raw as? [String: Any] else { continue }
                    let isEnabled = !disabled.contains(name)
                        && (enabled.isEmpty || enabled.contains(name))
                    result.append(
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
                            scope: projectPath,
                            hostID: host.id
                        )
                    )
                }
            }
        }

        if let output = try? transport.runExecutable(
            "traecli",
            arguments: ["mcp", "list", "--json"]
        ) {
            result += parseEffectiveMCPs(
                output,
                platform: "TraeX",
                sourcePath: "traecli mcp list --json"
            )
        } else if let config = readOptional(context.home + "/.trae/traecli.toml") {
            result += parseTOMLMCPs(
                config,
                platform: "TraeX",
                sourcePath: "~/.trae/traecli.toml"
            )
        }

        return result.sorted {
            $0.platform < $1.platform
                || ($0.platform == $1.platform && $0.name < $1.name)
        }
    }

    func loadPlugins() throws -> [PluginData] {
        let context = try context()
        var result: [PluginData] = []

        if let content = readOptional(context.home + "/.claude/plugins/installed_plugins.json"),
           let data = content.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let plugins = json["plugins"] as? [String: Any] {
            for (key, raw) in plugins {
                let parts = key.split(separator: "@", maxSplits: 1).map(String.init)
                guard let entries = raw as? [[String: Any]] else { continue }
                for entry in entries {
                    result.append(
                        PluginData(
                            name: parts.first ?? key,
                            author: parts.count > 1 ? parts[1] : "Unknown",
                            version: entry["version"] as? String ?? "",
                            scope: entry["scope"] as? String ?? "user",
                            installPath: expand(
                                entry["installPath"] as? String ?? "",
                                home: context.home
                            ),
                            platform: "Claude",
                            isGitRepo: entry["gitCommitSha"] != nil,
                            hostID: host.id
                        )
                    )
                }
            }
        }

        if let output = try? transport.runExecutable(
            "codex",
            arguments: ["plugin", "list", "--json"]
        ),
        let data = jsonPayload(output)?.data(using: .utf8),
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
        let installed = json["installed"] as? [[String: Any]] {
            result += installed.compactMap { plugin in
                guard let name = plugin["name"] as? String else { return nil }
                let source = plugin["source"] as? [String: Any]
                return PluginData(
                    name: name,
                    author: plugin["marketplaceName"] as? String ?? "Unknown",
                    version: plugin["version"] as? String ?? "",
                    scope: "user",
                    installPath: expand(
                        source?["path"] as? String ?? "",
                        home: context.home
                    ),
                    platform: "Codex",
                    isGitRepo: false,
                    isEnabled: plugin["enabled"] as? Bool ?? true,
                    hostID: host.id
                )
            }
        } else if let content = readOptional(context.home + "/.codex/config.toml") {
            result += parseConfiguredPlugins(
                content,
                platform: "Codex",
                configPath: context.home + "/.codex/config.toml"
            )
        }

        if let output = try? transport.runExecutable(
            "traecli",
            arguments: ["plugin", "list"]
        ) {
            result += parseTraeXPlugins(output, home: context.home)
        } else if let content = readOptional(context.home + "/.trae/traecli.toml") {
            result += parseConfiguredPlugins(
                content,
                platform: "TraeX",
                configPath: context.home + "/.trae/traecli.toml"
            )
        }

        return result.sorted {
            $0.platform < $1.platform
                || ($0.platform == $1.platform && $0.name < $1.name)
        }
    }

    func loadHooks() throws -> [HookData] {
        let context = try context()
        var result: [HookData] = []
        result += parseHooks(
            readOptional(context.home + "/.claude/settings.json"),
            platform: "Claude",
            path: context.home + "/.claude/settings.json"
        )
        result += parseHooks(
            readOptional(context.home + "/.codex/hooks.json"),
            platform: "Codex",
            path: context.home + "/.codex/hooks.json"
        )
        result += loadTraeXHooks(context: context)
        return result.sorted {
            $0.platform < $1.platform
                || ($0.platform == $1.platform && $0.eventName < $1.eventName)
        }
    }

    func loadSkills() throws -> [SkillData] {
        let context = try context()
        let records = try loadSkillRecords(context: context)

        let traexConfig = jsonObject(
            readOptional(context.home + "/.trae/skill-config.json")
        )
        let traexDisabled = Set(traexConfig?["disabledSkills"] as? [String] ?? [])
        let codexConfig = readOptional(context.home + "/.codex/config.toml") ?? ""
        let lockItems = loadSkillLocks(context: context)
        var skills: [String: SkillData] = [:]

        for record in records {
            if var current = skills[record.name] {
                if let platform = record.scope.platform,
                   !current.installedPlatforms.contains(platform) {
                    current.installedPlatforms.append(platform)
                }
                switch record.scope {
                case .global:
                    break
                case .claude:
                    current.isEnabledInClaude = true
                case .codex:
                    current.isEnabledInCodex = codexSkillEnabled(
                        record: record,
                        config: codexConfig
                    )
                case .traex:
                    current.isEnabledInTraeX = !traexDisabled.contains(record.name)
                }
                skills[record.name] = current
                continue
            }

            let lock = lockItems[record.name]
            let installed = record.scope.platform.map { [$0] } ?? []
            skills[record.name] = SkillData(
                name: record.name,
                description: parseSkillDescription(record.manifest),
                location: record.location,
                installScope: record.scope,
                isEnabledInClaude: record.scope == .claude,
                isEnabledInCodex: record.scope == .codex || record.scope == .global
                    ? codexSkillEnabled(record: record, config: codexConfig)
                    : false,
                isEnabledInTraeX: record.scope == .traex
                    && !traexDisabled.contains(record.name),
                gitUrl: lock?.sourceUrl,
                isGitRepo: record.isGitRepo,
                lockInfo: lock,
                installedPlatforms: installed,
                hostID: host.id
            )
        }

        return skills.values.sorted { $0.name < $1.name }
    }

    func savePrompt(_ prompt: PromptData, content: String) throws -> String {
        try transport.writeTextFileAtomically(
            at: prompt.filePath,
            content: content,
            expectedRevision: prompt.revision,
            expectedFileExists: prompt.originalFileExists
        )
    }

    func setMCPEnabled(_ mcp: MCPData, enabled: Bool) throws {
        let context = try context()
        switch AgentPlatform.resolve(mcp.platform) {
        case .traex?:
            if (try? transport.runExecutable(
                "traecli",
                arguments: ["mcp", enabled ? "enable" : "disable", mcp.name]
            )) != nil {
                return
            }
            try updateTOMLMCP(
                path: context.home + "/.trae/traecli.toml",
                serverName: mcp.name,
                enabled: enabled
            )
        case .codex?:
            try updateTOMLMCP(
                path: context.home + "/.codex/config.toml",
                serverName: mcp.name,
                enabled: enabled
            )
        case .claude?:
            try updateClaudeMCP(
                path: context.home + "/.claude.json",
                serverName: mcp.name,
                scope: mcp.scope,
                enabled: enabled
            )
        default:
            throw RemoteAgentError.unsupportedOperation("不支持的平台")
        }
    }

    func toggleSkill(_ skill: SkillData, platform: AgentPlatform) throws {
        try validateSkillName(skill.name)
        let context = try context()
        let source = try resolvedSkillPath(skill, context: context)
        let enabled = !skill.isEnabled(for: platform)
        switch platform {
        case .claude:
            try setRemoteSymlink(
                path: context.home + "/.claude/skills/" + skill.name,
                source: source,
                enabled: enabled
            )
        case .codex:
            try setCodexSkillEnabled(
                name: skill.name,
                source: source,
                enabled: enabled,
                context: context
            )
        case .traex:
            let link = context.home + "/.trae/skills/" + skill.name
            if enabled {
                try setRemoteSymlink(
                    path: link,
                    source: source,
                    enabled: true
                )
            } else {
                try removeRemoteSymlinkIfPresent(path: link)
            }
            try updateDisabledSkillConfig(
                path: context.home + "/.trae/skill-config.json",
                skillName: skill.name,
                enabled: enabled
            )
        }
    }

    func migrateSkill(_ skill: SkillData) throws {
        try validateSkillName(skill.name)
        let context = try context()
        let source = expand(skill.location, home: context.home)
        let destination = context.home + "/.agents/skills/" + skill.name
        guard managedSkillPaths(name: skill.name, context: context).contains(source),
              source != destination else {
            throw RemoteAgentError.unsafeSkillPath(source)
        }
        let script = """
        set -euo pipefail
        source=\(SSHTransport.shellQuote(source))
        destination=\(SSHTransport.shellQuote(destination))
        [[ -e "$source" || -L "$source" ]] || exit 44
        [[ ! -e "$destination" && ! -L "$destination" ]] || exit 17
        source_resolved="$(readlink -f -- "$source")"
        for candidate in \
          \(SSHTransport.shellQuote(context.home + "/.claude/skills/" + skill.name)) \
          \(SSHTransport.shellQuote(context.home + "/.codex/skills/" + skill.name)) \
          \(SSHTransport.shellQuote(context.home + "/.trae/skills/" + skill.name)); do
          if [[ "$candidate" != "$source" && ( -e "$candidate" || -L "$candidate" ) ]]; then
            [[ "$(readlink -f -- "$candidate")" == "$source_resolved" ]] || exit 17
          fi
        done
        mkdir -p -- "$(dirname -- "$destination")"
        mv -- "$source" "$destination"
        """
        _ = try transport.runBash(script, timeout: 30)

        if skill.isEnabledInClaude {
            try setRemoteSymlink(
                path: context.home + "/.claude/skills/" + skill.name,
                source: destination,
                enabled: true
            )
        }
        try setCodexSkillEnabled(
            name: skill.name,
            source: destination,
            enabled: skill.isEnabledInCodex,
            context: context
        )
        if skill.isEnabledInTraeX {
            try setRemoteSymlink(
                path: context.home + "/.trae/skills/" + skill.name,
                source: destination,
                enabled: true
            )
        }
    }

    func deleteSkill(_ skill: SkillData) throws {
        try validateSkillName(skill.name)
        let context = try context()
        let quoted = managedSkillPaths(name: skill.name, context: context)
            .map(SSHTransport.shellQuote)
            .joined(separator: " ")
        _ = try transport.runBash(
            """
            set -euo pipefail
            changed=0
            for target in \(quoted); do
              if [[ -e "$target" || -L "$target" ]]; then
                rm -rf -- "$target"
                changed=1
              fi
            done
            [[ "$changed" == 1 ]] || exit 44
            """,
            timeout: 30
        )
        let traexConfigPath = context.home + "/.trae/skill-config.json"
        if try readOptionalSnapshot(traexConfigPath) != nil {
            try updateDisabledSkillConfig(
                path: traexConfigPath,
                skillName: skill.name,
                enabled: true
            )
        }
    }

    func updateSkill(_ skill: SkillData) throws {
        try validateSkillName(skill.name)
        let context = try context()
        let path = try resolvedSkillPath(skill, context: context)
        guard managedSkillPaths(name: skill.name, context: context).contains(path) else {
            throw RemoteAgentError.unsafeSkillPath(path)
        }
        if skill.isGitRepo {
            _ = try transport.runBash(
                """
                set -euo pipefail
                export PATH="$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin:$PATH"
                export GIT_TERMINAL_PROMPT=0
                export GIT_SSH_COMMAND='ssh -o BatchMode=yes'
                exec git -C \(SSHTransport.shellQuote(path)) pull --ff-only
                """,
                timeout: 90
            )
            return
        }

        guard let lock = skill.lockInfo, lock.supportsRemoteUpdate,
              let mainURL = lock.archiveURLs.first else {
            throw RemoteAgentError.unsupportedOperation("该远程技能没有可用的更新来源")
        }
        let skillPathComponents = lock.skillPath.split(separator: "/", omittingEmptySubsequences: false)
        guard !lock.skillPath.hasPrefix("/"),
              !skillPathComponents.contains(where: { $0 == ".." }) else {
            throw RemoteAgentError.invalidConfiguration(".agents/.skill-lock.json")
        }
        let masterURL = lock.archiveURLs.dropFirst().first?.absoluteString ?? ""
        let script = """
        set -euo pipefail
        command -v curl >/dev/null
        command -v unzip >/dev/null
        destination=\(SSHTransport.shellQuote(path))
        main_url=\(SSHTransport.shellQuote(mainURL.absoluteString))
        master_url=\(SSHTransport.shellQuote(masterURL))
        skill_path=\(SSHTransport.shellQuote(lock.skillPath))
        parent="$(dirname -- "$destination")"
        temporary="$(mktemp -d "$parent/.serval-update.XXXXXX")"
        cleanup() { rm -rf -- "$temporary"; }
        trap cleanup EXIT
        if ! curl -fsSL "$main_url" -o "$temporary/archive.zip"; then
          [[ -n "$master_url" ]]
          curl -fsSL "$master_url" -o "$temporary/archive.zip"
        fi
        unzip -q "$temporary/archive.zip" -d "$temporary/unpacked"
        root="$(find "$temporary/unpacked" -mindepth 1 -maxdepth 1 -type d | head -n1)"
        source="$root"
        [[ -n "$skill_path" ]] && source="$root/$skill_path"
        [[ -f "$source/SKILL.md" ]]
        replacement="$temporary/replacement"
        mkdir -- "$replacement"
        cp -a -- "$source"/. "$replacement"/
        [[ -f "$replacement/SKILL.md" ]]
        backup="${destination}.serval-backup-$(date +%Y%m%d%H%M%S)-$$"
        mv -- "$destination" "$backup"
        if ! mv -- "$replacement" "$destination"; then
          mv -- "$backup" "$destination"
          exit 1
        fi
        """
        _ = try transport.runBash(script, timeout: 120)
    }

    func probeStdioMCP(_ mcp: MCPData) async -> Result<[MCPTool], MCPClientError> {
        guard let alias = host.sshAlias, let command = mcp.command else {
            return .failure(.message("远程 MCP 缺少 SSH Host 或 command"))
        }

        var setup = [
            "export PATH=\"$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin:$PATH\""
        ]
        setup += (mcp.env ?? [:]).keys.sorted().compactMap { key in
            guard key.range(
                of: "^[A-Za-z_][A-Za-z0-9_]*$",
                options: .regularExpression
            ) != nil else {
                return nil
            }
            return "export \(key)=\(SSHTransport.shellQuote(mcp.env?[key] ?? ""))"
        }
        if let cwd = mcp.cwd, !cwd.isEmpty {
            let quoted = SSHTransport.shellQuote(cwd)
            setup.append("cwd=\(quoted)")
            setup.append(
                """
                if [[ "$cwd" == "~" ]]; then
                  cd -- "$HOME"
                elif [[ "$cwd" == "~/"* ]]; then
                  cd -- "$HOME/${cwd:2}"
                else
                  cd -- "$cwd"
                fi
                """
            )
        }
        let invocation = ([command] + (mcp.args ?? []))
            .map(SSHTransport.shellQuote)
            .joined(separator: " ")
        setup.append("exec \(invocation)")
        let remoteCommand = setup.joined(separator: "\n")
        return await MCPClient.listToolsStdio(
            command: "/usr/bin/ssh",
            args: [
                "-o", "BatchMode=yes",
                "-o", "ConnectTimeout=8",
                "--",
                alias,
                remoteCommand
            ],
            env: nil,
            cwd: nil,
            logArguments: false,
            allowMCPSubcommandFallback: false
        )
    }

    func probeHTTPMCP(_ mcp: MCPData) async -> Result<[MCPTool], MCPClientError> {
        guard let rawURL = mcp.url,
              let url = URL(string: rawURL),
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            return .failure(.message("远程 MCP URL 不合法"))
        }

        let request: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "tools/list",
            "params": [:]
        ]
        guard let requestData = try? JSONSerialization.data(withJSONObject: request) else {
            return .failure(.message("tools/list 请求序列化失败"))
        }
        let requestPayload = requestData.base64EncodedString()
        let transport = transport

        return await Task.detached(priority: .userInitiated) {
            do {
                let output = try transport.runBash(
                    """
                    set -euo pipefail
                    command -v curl >/dev/null
                    response="$(mktemp)"
                    cleanup() { rm -f -- "$response"; }
                    trap cleanup EXIT
                    status="$(
                      printf '%s' \(SSHTransport.shellQuote(requestPayload)) |
                        base64 -d |
                        curl \
                          --silent \
                          --show-error \
                          --max-time 15 \
                          --request POST \
                          --header 'Content-Type: application/json' \
                          --header 'Accept: application/json, text/event-stream' \
                          --data-binary @- \
                          --output "$response" \
                          --write-out '%{http_code}' \
                          \(SSHTransport.shellQuote(rawURL))
                    )"
                    printf '%s\\t' "$status"
                    base64 -w0 -- "$response"
                    printf '\\n'
                    """,
                    timeout: 22
                )
                return Self.parseRemoteHTTPResponse(output)
            } catch {
                return .failure(.message(error.localizedDescription))
            }
        }.value
    }

    private func context() throws -> RemoteContext {
        contextLock.lock()
        defer { contextLock.unlock() }

        if let cachedContext {
            return cachedContext
        }

        let lines = try transport.probeLinux()
            .components(separatedBy: .newlines)
            .filter { !$0.isEmpty }
        guard let operatingSystem = lines.first else {
            throw RemoteAgentError.unsupportedOperatingSystem("unknown")
        }
        guard operatingSystem.lowercased() == "linux" else {
            throw RemoteAgentError.unsupportedOperatingSystem(operatingSystem)
        }
        guard lines.count > 1,
              let homeData = Data(base64Encoded: lines[1]),
              let home = String(data: homeData, encoding: .utf8),
              !home.isEmpty else {
            throw RemoteAgentError.invalidConfiguration("$HOME")
        }
        let context = RemoteContext(
            home: home,
            hostName: lines.count > 2 ? lines[2] : host.hostName
        )
        cachedContext = context
        return context
    }

    private func readOptional(_ path: String) -> String? {
        try? transport.readTextFile(at: path)
    }

    private func readOptionalSnapshot(
        _ path: String
    ) throws -> RemoteFileSnapshot? {
        do {
            return try transport.readTextFileSnapshot(at: path)
        } catch let CommandExecutionError.failed(status, _) where status == 44 {
            return nil
        }
    }

    private static func parseRemoteHTTPResponse(
        _ output: String
    ) -> Result<[MCPTool], MCPClientError> {
        let fields = output
            .trimmingCharacters(in: .newlines)
            .split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
        guard fields.count == 2,
              let status = Int(fields[0]),
              let data = Data(base64Encoded: String(fields[1])) else {
            return .failure(.message("远程 HTTP MCP 返回无法解析"))
        }

        guard (200...299).contains(status) else {
            let detail = String(decoding: data.prefix(2_000), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return .failure(
                .message(detail.isEmpty ? "HTTP \(status)" : "HTTP \(status)\n\n\(detail)")
            )
        }

        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return parseToolsResponse(object)
        }

        let text = String(decoding: data, as: UTF8.self)
        var eventData: [String] = []
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                if let result = parseSSEEvent(eventData) {
                    return result
                }
                eventData.removeAll(keepingCapacity: true)
            } else if trimmed.hasPrefix("data:") {
                eventData.append(
                    String(trimmed.dropFirst(5))
                        .trimmingCharacters(in: .whitespaces)
                )
            }
        }
        if let result = parseSSEEvent(eventData) {
            return result
        }
        return .failure(.message("tools/list 返回格式不符合预期"))
    }

    private static func parseSSEEvent(
        _ dataLines: [String]
    ) -> Result<[MCPTool], MCPClientError>? {
        guard !dataLines.isEmpty,
              let data = dataLines.joined(separator: "\n").data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return parseToolsResponse(object)
    }

    private static func parseToolsResponse(
        _ object: [String: Any]
    ) -> Result<[MCPTool], MCPClientError> {
        if let error = object["error"] as? [String: Any] {
            let message = error["message"] as? String ?? "未知错误"
            return .failure(.message("tools/list 失败: \(message)"))
        }
        guard let result = object["result"] as? [String: Any],
              let tools = result["tools"] as? [[String: Any]] else {
            return .failure(.message("tools/list 返回格式不符合预期"))
        }
        return .success(
            tools.compactMap { item in
                guard let name = item["name"] as? String else { return nil }
                var description = item["description"] as? String
                if description?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false,
                   let schema = item["inputSchema"] as? [String: Any] {
                    description = schema["description"] as? String
                        ?? schema["title"] as? String
                }
                return MCPTool(name: name, description: description)
            }
        )
    }

    private func parseEffectiveMCPs(
        _ output: String,
        platform: String,
        sourcePath: String
    ) -> [MCPData] {
        guard let payload = jsonPayload(output),
              let data = payload.data(using: .utf8),
              let servers = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        return servers.compactMap { server in
            guard let name = server["name"] as? String,
                  let transport = server["transport"] as? [String: Any] else {
                return nil
            }
            let environment = (transport["env"] as? [String: Any])?.reduce(
                into: [String: String]()
            ) { result, item in
                if let value = item.value as? String {
                    result[item.key] = value
                }
            }
            return MCPData(
                name: name,
                command: transport["command"] as? String,
                args: transport["args"] as? [String],
                url: transport["url"] as? String,
                env: environment,
                cwd: transport["cwd"] as? String,
                isEnabled: server["enabled"] as? Bool ?? true,
                platform: platform,
                sourcePath: sourcePath,
                transport: transport["type"] as? String,
                hostID: host.id
            )
        }
    }

    private func parseTOMLMCPs(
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
        var enabled = true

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
                    isEnabled: enabled,
                    platform: platform,
                    sourcePath: sourcePath,
                    transport: url == nil ? "stdio" : "http",
                    hostID: host.id
                )
            )
        }

        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if let parsedName = tomlServerName(line) {
                flush()
                name = parsedName
                command = nil
                args = nil
                url = nil
                cwd = nil
                enabled = true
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
                .trimmingCharacters(in: .whitespaces)
            switch key {
            case "command":
                command = unquote(value)
            case "url":
                url = unquote(value)
            case "cwd":
                cwd = unquote(value)
            case "enabled":
                enabled = !value.lowercased().hasPrefix("false")
            case "disabled":
                enabled = value.lowercased().hasPrefix("false")
            case "args":
                args = parseTOMLArray(value)
            default:
                break
            }
        }
        flush()
        return result
    }

    private func parseTraeXPlugins(
        _ output: String,
        home: String
    ) -> [PluginData] {
        var result: [PluginData] = []
        var name: String?
        var installPath = ""
        var pluginID = ""
        var enabled = true

        func flush() {
            guard let name else { return }
            let author = pluginID.split(separator: "@", maxSplits: 1).last.map(String.init)
                ?? "Unknown"
            result.append(
                PluginData(
                    name: name,
                    author: author,
                    version: "",
                    scope: "user",
                    installPath: expand(installPath, home: home),
                    platform: "TraeX",
                    isGitRepo: false,
                    isEnabled: enabled,
                    hostID: host.id
                )
            )
        }

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("✓ ") || line.hasPrefix("✗ ") {
                flush()
                enabled = line.hasPrefix("✓ ")
                name = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                installPath = ""
                pluginID = ""
            } else if line.hasPrefix("From "), let separator = line.range(of: ": ") {
                installPath = String(line[separator.upperBound...])
            } else if line.hasPrefix("id: ") {
                pluginID = String(line.dropFirst(4))
            }
        }
        flush()
        return result
    }

    private func parseConfiguredPlugins(
        _ content: String,
        platform: String,
        configPath: String
    ) -> [PluginData] {
        var result: [PluginData] = []
        var key: String?
        var enabled = true

        func flush() {
            guard let key else { return }
            let parts = key.split(separator: "@", maxSplits: 1).map(String.init)
            result.append(
                PluginData(
                    name: parts.first ?? key,
                    author: parts.count > 1 ? parts[1] : "Unknown",
                    version: "",
                    scope: "user",
                    installPath: configPath,
                    platform: platform,
                    isGitRepo: false,
                    isEnabled: enabled,
                    hostID: host.id
                )
            )
        }

        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("[plugins."), line.hasSuffix("]") {
                flush()
                var value = String(line.dropFirst(9).dropLast())
                if value.hasPrefix("\""), value.hasSuffix("\"") {
                    value = String(value.dropFirst().dropLast())
                }
                key = value
                enabled = true
                continue
            }
            if line.hasPrefix("[") {
                flush()
                key = nil
                continue
            }
            if key != nil, line.hasPrefix("enabled"),
               let separator = line.firstIndex(of: "=") {
                let value = line[line.index(after: separator)...]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                enabled = value.lowercased().hasPrefix("true")
            }
        }
        flush()
        return result
    }

    private func parseHooks(
        _ content: String?,
        platform: String,
        path: String
    ) -> [HookData] {
        guard let json = jsonObject(content),
              let hooks = json["hooks"] as? [String: Any] else {
            return []
        }
        return hooks.flatMap { eventName, raw -> [HookData] in
            guard let groups = raw as? [[String: Any]] else { return [] }
            return groups.flatMap { group -> [HookData] in
                let matcher = group["matcher"] as? String
                let actions = group["hooks"] as? [[String: Any]] ?? []
                return actions.compactMap { action in
                    guard let command = action["command"] as? String else { return nil }
                    return HookData(
                        platform: platform,
                        eventName: eventName,
                        command: command,
                        filePath: path,
                        matcher: matcher,
                        isEnabled: true,
                        hostID: host.id
                    )
                }
            }
        }
    }

    private func loadTraeXHooks(context: RemoteContext) -> [HookData] {
        guard let config = readOptional(context.home + "/.trae/traecli.toml"),
              let pluginOutput = try? transport.runExecutable(
                "traecli",
                arguments: ["plugin", "list"]
              ) else {
            return []
        }
        let trusted = trustedTraeXHookEvents(config)
        return parseTraeXPlugins(
            pluginOutput,
            home: context.home
        ).flatMap { plugin -> [HookData] in
            let pluginID = "\(plugin.name)@\(plugin.author)"
            guard let events = trusted[pluginID] else { return [] }
            let manifests = [
                plugin.installPath + "/.codex-plugin/plugin.json",
                plugin.installPath + "/.claude-plugin/plugin.json"
            ]
            guard let manifestContent = manifests.compactMap(readOptional).first,
                  let manifest = jsonObject(manifestContent),
                  let hooksReference = manifest["hooks"] as? String else {
                return []
            }
            let hooksPath = plugin.installPath + "/"
                + hooksReference.replacingOccurrences(of: "./", with: "")
            return parseHooks(
                readOptional(hooksPath),
                platform: "TraeX",
                path: hooksPath
            ).filter { events.contains(normalizedHookEvent($0.eventName)) }
        }
    }

    private func trustedTraeXHookEvents(_ config: String) -> [String: Set<String>] {
        config.components(separatedBy: .newlines).reduce(into: [:]) { result, rawLine in
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("[hooks.state.\""), line.hasSuffix("\"]") else { return }
            let key = String(line.dropFirst(14).dropLast(2))
            let components = key.components(separatedBy: ":")
            guard components.count >= 3 else { return }
            result[components[0], default: []].insert(components[2])
        }
    }

    private func normalizedHookEvent(_ name: String) -> String {
        name.replacingOccurrences(
            of: "([a-z0-9])([A-Z])",
            with: "$1_$2",
            options: .regularExpression
        ).lowercased()
    }

    private func loadSkillRecords(context: RemoteContext) throws -> [RemoteSkillRecord] {
        let output = try transport.runBash(
            """
            set -euo pipefail
            home="$(readlink -f -- "$HOME")"
            emit_skill() {
              local scope="$1"
              local root="$2"
              [[ -d "$root" ]] || return 0
              find "$root" -mindepth 1 -maxdepth 1 \\( -type d -o -type l \\) -print0 |
                while IFS= read -r -d '' entry; do
                  [[ -f "$entry/SKILL.md" ]] || continue
                  local name resolved manifest git_flag
                  name="$(basename -- "$entry")"
                  resolved="$(readlink -f -- "$entry")"
                  manifest="$(base64 -w0 -- "$entry/SKILL.md")"
                  git_flag=0
                  [[ -d "$resolved/.git" ]] && git_flag=1
                  printf '%s\\t%s\\t%s\\t%s\\t%s\\t%s\\n' \
                    "$scope" \
                    "$(printf '%s' "$name" | base64 -w0)" \
                    "$(printf '%s' "$entry" | base64 -w0)" \
                    "$(printf '%s' "$resolved" | base64 -w0)" \
                    "$manifest" \
                    "$git_flag"
                done
            }
            emit_skill global "$home/.agents/skills"
            emit_skill claude "$home/.claude/skills"
            emit_skill codex "$home/.codex/skills"
            emit_skill traex "$home/.trae/skills"
            """,
            timeout: 35
        )

        return output.components(separatedBy: .newlines).compactMap { line in
            let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
                .map(String.init)
            guard fields.count == 6,
                  let scope = skillScope(fields[0]),
                  let name = decodeBase64(fields[1]),
                  let location = decodeBase64(fields[2]),
                  let resolved = decodeBase64(fields[3]),
                  let manifest = decodeBase64(fields[4]) else {
                return nil
            }
            return RemoteSkillRecord(
                scope: scope,
                name: name,
                location: abbreviate(location, home: context.home),
                resolvedPath: resolved,
                manifest: manifest,
                isGitRepo: fields[5] == "1"
            )
        }
    }

    private func loadSkillLocks(context: RemoteContext) -> [String: SkillLockInfo] {
        guard let json = jsonObject(
            readOptional(context.home + "/.agents/.skill-lock.json")
        ),
        let skills = json["skills"] as? [String: Any] else {
            return [:]
        }
        return skills.reduce(into: [:]) { result, item in
            guard let info = item.value as? [String: Any] else { return }
            result[item.key] = SkillLockInfo(
                source: info["source"] as? String ?? "",
                sourceType: info["sourceType"] as? String ?? "",
                sourceUrl: info["sourceUrl"] as? String ?? "",
                skillPath: info["skillPath"] as? String ?? "",
                skillFolderHash: info["skillFolderHash"] as? String ?? ""
            )
        }
    }

    private func parseSkillDescription(_ manifest: String) -> String {
        let lines = manifest.components(separatedBy: .newlines)
        if lines.first?.trimmingCharacters(in: .whitespacesAndNewlines) == "---",
           let end = lines.dropFirst().firstIndex(where: {
               $0.trimmingCharacters(in: .whitespacesAndNewlines) == "---"
           }) {
            for line in lines[1..<end] {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("description:") {
                    return String(trimmed.dropFirst(12))
                        .trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                }
            }
        }
        return ""
    }

    private func codexSkillEnabled(record: RemoteSkillRecord, config: String) -> Bool {
        let manifestPath = record.resolvedPath + "/SKILL.md"
        let blocks = config.components(separatedBy: "[[skills.config]]")
        for block in blocks.dropFirst() where block.contains(manifestPath) {
            return !block.components(separatedBy: .newlines).contains {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased() == "enabled = false"
            }
        }
        return true
    }

    private func setCodexSkillEnabled(
        name: String,
        source: String,
        enabled: Bool,
        context: RemoteContext
    ) throws {
        let globalPath = context.home + "/.agents/skills/" + name
        let codexPath = context.home + "/.codex/skills/" + name
        if source != globalPath {
            try setRemoteSymlink(
                path: codexPath,
                source: source,
                enabled: true
            )
        }
        let manifestPaths = source == globalPath
            ? [source + "/SKILL.md"]
            : [source + "/SKILL.md", codexPath + "/SKILL.md"]
        try writeCodexSkillOverrides(
            path: context.home + "/.codex/config.toml",
            manifestPaths: manifestPaths,
            enabled: enabled
        )
    }

    private func writeCodexSkillOverrides(
        path: String,
        manifestPaths: [String],
        enabled: Bool
    ) throws {
        let snapshot = try readOptionalSnapshot(path)
        var lines = snapshot?.content.components(separatedBy: .newlines) ?? []

        for manifestPath in Array(Set(manifestPaths)).sorted() {
            var matchingBlock: Range<Int>?
            var blockStart: Int?
            var index = 0
            while index <= lines.count {
                let line = index < lines.count
                    ? lines[index].trimmingCharacters(in: .whitespacesAndNewlines)
                    : ""
                let boundary = index == lines.count || line.hasPrefix("[")
                if boundary {
                    if let start = blockStart {
                        let block = start..<index
                        let configuredPath = block.compactMap { lineIndex -> String? in
                            let candidate = lines[lineIndex]
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                            guard candidate.hasPrefix("path"),
                                  let separator = candidate.firstIndex(of: "=") else {
                                return nil
                            }
                            return String(candidate[candidate.index(after: separator)...])
                                .trimmingCharacters(
                                    in: CharacterSet(charactersIn: " \"'")
                                )
                        }.first
                        if configuredPath == manifestPath {
                            matchingBlock = block
                            break
                        }
                    }
                    blockStart = line == "[[skills.config]]" ? index : nil
                }
                index += 1
            }

            if let block = matchingBlock {
                if let enabledLine = block.first(where: {
                    lines[$0].trimmingCharacters(in: .whitespacesAndNewlines)
                        .hasPrefix("enabled")
                }) {
                    lines[enabledLine] = "enabled = \(enabled)"
                } else {
                    lines.insert("enabled = \(enabled)", at: block.upperBound)
                }
            } else {
                if lines.last?.isEmpty == false {
                    lines.append("")
                }
                let escapedPath = manifestPath
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "\"", with: "\\\"")
                lines.append(contentsOf: [
                    "[[skills.config]]",
                    "path = \"\(escapedPath)\"",
                    "enabled = \(enabled)",
                    ""
                ])
            }
        }

        _ = try transport.writeTextFileAtomically(
            at: path,
            content: lines.joined(separator: "\n"),
            expectedRevision: snapshot?.revision,
            expectedFileExists: snapshot != nil
        )
    }

    private func updateTOMLMCP(
        path: String,
        serverName: String,
        enabled: Bool
    ) throws {
        let snapshot = try transport.readTextFileSnapshot(at: path)
        var lines = snapshot.content.components(separatedBy: .newlines)
        guard let start = lines.firstIndex(where: {
            tomlServerName($0.trimmingCharacters(in: .whitespacesAndNewlines)) == serverName
        }) else {
            throw RemoteAgentError.invalidConfiguration(path)
        }
        let end = lines[(start + 1)...].firstIndex(where: {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("[")
        }) ?? lines.endIndex
        if let index = lines[start..<end].firstIndex(where: {
            let value = $0.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.hasPrefix("enabled") || value.hasPrefix("disabled")
        }) {
            let indentation = String(lines[index].prefix { $0.isWhitespace })
            let usesDisabled = lines[index]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .hasPrefix("disabled")
            lines[index] = usesDisabled
                ? "\(indentation)disabled = \(!enabled)"
                : "\(indentation)enabled = \(enabled)"
        } else {
            lines.insert("enabled = \(enabled)", at: start + 1)
        }
        _ = try transport.writeTextFileAtomically(
            at: path,
            content: lines.joined(separator: "\n"),
            expectedRevision: snapshot.revision,
            expectedFileExists: true
        )
    }

    private func updateClaudeMCP(
        path: String,
        serverName: String,
        scope: String?,
        enabled: Bool
    ) throws {
        let snapshot = try transport.readTextFileSnapshot(at: path)
        guard let data = snapshot.content.data(using: .utf8),
              var json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              var projects = json["projects"] as? [String: Any] else {
            throw RemoteAgentError.invalidConfiguration(path)
        }
        let keys: [String]
        if let scope {
            guard projects[scope] != nil else {
                throw RemoteAgentError.invalidConfiguration(path)
            }
            keys = [scope]
        } else {
            keys = projects.keys.sorted()
        }
        var didChange = false
        for key in keys {
            guard var project = projects[key] as? [String: Any],
                  (project["mcpServers"] as? [String: Any])?[serverName] != nil else {
                continue
            }
            var enabledList = project["enabledMcpjsonServers"] as? [String] ?? []
            var disabledList = project["disabledMcpjsonServers"] as? [String] ?? []
            enabledList.removeAll { $0 == serverName }
            disabledList.removeAll { $0 == serverName }
            if enabled {
                if !(project["enabledMcpjsonServers"] as? [String] ?? []).isEmpty {
                    enabledList.append(serverName)
                }
            } else {
                disabledList.append(serverName)
            }
            project["enabledMcpjsonServers"] = enabledList
            project["disabledMcpjsonServers"] = disabledList
            projects[key] = project
            didChange = true
        }
        guard didChange else {
            throw RemoteAgentError.invalidConfiguration(path)
        }
        json["projects"] = projects
        let output = try JSONSerialization.data(
            withJSONObject: json,
            options: [.prettyPrinted, .sortedKeys]
        )
        _ = try transport.writeTextFileAtomically(
            at: path,
            content: String(decoding: output, as: UTF8.self),
            expectedRevision: snapshot.revision,
            expectedFileExists: true
        )
    }

    private func updateDisabledSkillConfig(
        path: String,
        skillName: String,
        enabled: Bool
    ) throws {
        let snapshot = try readOptionalSnapshot(path)
        var json = jsonObject(snapshot?.content) ?? [:]
        var disabled = json["disabledSkills"] as? [String] ?? []
        disabled.removeAll { $0 == skillName }
        if !enabled {
            disabled.append(skillName)
        }
        json["disabledSkills"] = disabled.sorted()
        let data = try JSONSerialization.data(
            withJSONObject: json,
            options: [.prettyPrinted, .sortedKeys]
        )
        _ = try transport.writeTextFileAtomically(
            at: path,
            content: String(decoding: data, as: UTF8.self),
            expectedRevision: snapshot?.revision,
            expectedFileExists: snapshot != nil
        )
    }

    private func setRemoteSymlink(path: String, source: String, enabled: Bool) throws {
        _ = try transport.runBash(
            """
            set -euo pipefail
            link=\(SSHTransport.shellQuote(path))
            source=\(SSHTransport.shellQuote(source))
            if \(enabled ? "true" : "false"); then
              [[ -e "$source" ]] || exit 44
              mkdir -p -- "$(dirname -- "$link")"
              if [[ -L "$link" && ! -e "$link" ]]; then
                rm -f -- "$link"
                ln -s -- "$source" "$link"
              elif [[ -e "$link" || -L "$link" ]]; then
                [[ "$(readlink -f -- "$link")" == "$source" ]] || exit 17
              else
                ln -s -- "$source" "$link"
              fi
            elif [[ -e "$link" || -L "$link" ]]; then
              rm -f -- "$link"
            fi
            """,
            timeout: 20
        )
    }

    private func removeRemoteSymlinkIfPresent(path: String) throws {
        _ = try transport.runBash(
            """
            set -euo pipefail
            link=\(SSHTransport.shellQuote(path))
            if [[ -L "$link" ]]; then
              rm -f -- "$link"
            fi
            """
        )
    }

    private func resolvedSkillPath(
        _ skill: SkillData,
        context: RemoteContext
    ) throws -> String {
        let location = expand(skill.location, home: context.home)
        let output = try transport.runBash(
            """
            set -euo pipefail
            path=\(SSHTransport.shellQuote(location))
            [[ -e "$path" || -L "$path" ]] || exit 44
            readlink -f -- "$path"
            """
        )
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func validateSkillName(_ name: String) throws {
        guard name.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil,
              name != ".",
              name != ".." else {
            throw RemoteAgentError.invalidSkillName
        }
    }

    private func managedSkillPaths(
        name: String,
        context: RemoteContext
    ) -> [String] {
        [
            context.home + "/.agents/skills/" + name,
            context.home + "/.claude/skills/" + name,
            context.home + "/.codex/skills/" + name,
            context.home + "/.trae/skills/" + name
        ]
    }

    private func jsonObject(_ content: String?) -> [String: Any]? {
        guard let content, let data = content.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private func jsonPayload(_ output: String) -> String? {
        guard let first = output.firstIndex(where: { $0 == "[" || $0 == "{" }),
              let last = output.lastIndex(where: { $0 == "]" || $0 == "}" }),
              first <= last else {
            return nil
        }
        return String(output[first...last])
    }

    private func tomlServerName(_ header: String) -> String? {
        guard header.hasPrefix("[mcp_servers."), header.hasSuffix("]") else { return nil }
        var name = String(header.dropFirst(13).dropLast())
        if name.hasPrefix("\""), name.hasSuffix("\"") {
            name = String(name.dropFirst().dropLast())
        } else if name.contains(".") {
            return nil
        }
        return name.isEmpty ? nil : name
    }

    private func parseTOMLArray(_ value: String) -> [String]? {
        guard value.hasPrefix("["), value.hasSuffix("]") else { return nil }
        return value.dropFirst().dropLast().split(separator: ",").map {
            unquote($0.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private func unquote(_ value: String) -> String {
        guard value.count >= 2,
              (value.hasPrefix("\"") && value.hasSuffix("\"")
                || value.hasPrefix("'") && value.hasSuffix("'")) else {
            return value
        }
        return String(value.dropFirst().dropLast())
    }

    private func decodeBase64(_ value: String) -> String? {
        guard let data = Data(base64Encoded: value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func skillScope(_ value: String) -> SkillInstallScope? {
        switch value {
        case "global": return .global
        case "claude": return .claude
        case "codex": return .codex
        case "traex": return .traex
        default: return nil
        }
    }

    private func expand(_ path: String, home: String) -> String {
        if path == "~" {
            return home
        }
        if path.hasPrefix("~/") {
            return home + String(path.dropFirst())
        }
        return path
    }

    private func abbreviate(_ path: String, home: String) -> String {
        path.replacingOccurrences(of: home, with: "~")
    }

    private var missingPromptPlaceholder: String {
        "// 当前远程主机未找到该规则文件，保存后将自动创建。\n"
    }
}
