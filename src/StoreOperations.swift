import Foundation

private enum StoreOperationError: LocalizedError {
    case targetChanged
    case itemUnavailable
    case updateFailed(String)

    var errorDescription: String? {
        switch self {
        case .targetChanged:
            return "管理目标已切换，请在当前主机重新发起操作"
        case .itemUnavailable:
            return "配置已刷新，请重新打开后再保存"
        case .updateFailed(let message):
            return message
        }
    }
}

@MainActor
extension Store {
    func savePrompt(promptId: String, newContent: String) async throws {
        guard let index = prompts.firstIndex(where: { $0.id == promptId }) else {
            throw StoreOperationError.itemUnavailable
        }
        guard prompts[index].hostID == selectedHost.id else {
            throw StoreOperationError.targetChanged
        }

        let host = selectedHost
        if host.isRemote {
            let prompt = prompts[index]
            let repository = try remoteAgentRepository(for: host)
            do {
                let revision = try await Task.detached(priority: .userInitiated) {
                    return try repository.savePrompt(prompt, content: newContent)
                }.value
                guard selectedHost.id == host.id else { return }
                guard let currentIndex = prompts.firstIndex(where: { $0.id == promptId }) else {
                    return
                }
                prompts[currentIndex].content = newContent
                prompts[currentIndex].isEnabled = true
                prompts[currentIndex].revision = revision
                prompts[currentIndex].originalFileExists = true
                persistPromptsSnapshot()
            } catch {
                diagLog("remote prompt save failed: \(error.localizedDescription)")
                throw error
            }
            return
        }

        let filePath = prompts[index].filePath
        let fileURL = URL(fileURLWithPath: filePath)
        try await Task.detached(priority: .userInitiated) {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true,
                attributes: nil
            )
            try newContent.write(
                to: fileURL,
                atomically: true,
                encoding: .utf8
            )
        }.value

        guard selectedHost.id == host.id else { return }
        guard let currentIndex = prompts.firstIndex(where: {
            $0.id == promptId
        }) else {
            throw StoreOperationError.itemUnavailable
        }
        prompts[currentIndex].content = newContent
        prompts[currentIndex].isEnabled = true
        persistPromptsSnapshot()
    }

    func setMCPEnabled(_ mcp: MCPData, enabled: Bool) async throws {
        guard mcp.hostID == selectedHost.id else {
            throw StoreOperationError.targetChanged
        }

        let host = selectedHost
        if host.isRemote {
            let repository = try remoteAgentRepository(for: host)
            try await Task.detached(priority: .userInitiated) {
                try repository.setMCPEnabled(mcp, enabled: enabled)
            }.value
        } else {
            let repository = mcpRepository
            let didUpdate = await Task.detached(priority: .userInitiated) {
                repository.setEnabled(mcp, enabled: enabled)
            }.value
            guard didUpdate else {
                throw StoreOperationError.updateFailed("未能更新 MCP 配置")
            }
        }

        guard selectedHost.id == host.id else { return }
        if let index = realMCPs.firstIndex(where: { $0.id == mcp.id }) {
            realMCPs[index].isEnabled = enabled
            persistMCPsSnapshot()
        }
        loadMCPs(force: true)
    }

    func toggleSkill(
        _ skill: SkillData,
        for platform: AgentPlatform
    ) async throws {
        guard skill.hostID == selectedHost.id else {
            throw StoreOperationError.targetChanged
        }

        let host = selectedHost
        if host.isRemote {
            let repository = try remoteAgentRepository(for: host)
            try await Task.detached(priority: .userInitiated) {
                try repository.toggleSkill(skill, platform: platform)
            }.value
        } else {
            let repository = skillRepository
            try await Task.detached(priority: .userInitiated) {
                try repository.toggleSkill(skill, for: platform)
            }.value
        }

        guard selectedHost.id == host.id else { return }
        let enabled = !skill.isEnabled(for: platform)
        if let index = realSkills.firstIndex(where: { $0.id == skill.id }) {
            switch platform {
            case .claude:
                realSkills[index].isEnabledInClaude = enabled
            case .codex:
                realSkills[index].isEnabledInCodex = enabled
            case .traex:
                realSkills[index].isEnabledInTraeX = enabled
            }
            persistSkillsSnapshot()
        }
        loadSkills(force: true)
    }

    func migrateSkill(_ skill: SkillData) async throws {
        guard skill.hostID == selectedHost.id else {
            throw StoreOperationError.targetChanged
        }
        let host = selectedHost
        if selectedHost.isRemote {
            let repository = try remoteAgentRepository(for: host)
            try await Task.detached(priority: .userInitiated) {
                try repository.migrateSkill(skill)
            }.value
            guard selectedHost.id == host.id else { return }
            loadSkills(force: true)
            return
        }

        let repository = skillRepository
        try await Task.detached(priority: .userInitiated) {
            try repository.migrateSkill(skill)
        }.value
        guard selectedHost.id == host.id else { return }
        loadSkills(force: true)
    }

    func deleteSkill(_ skill: SkillData) async throws {
        guard skill.hostID == selectedHost.id else {
            throw StoreOperationError.targetChanged
        }
        let host = selectedHost
        if selectedHost.isRemote {
            let repository = try remoteAgentRepository(for: host)
            try await Task.detached(priority: .userInitiated) {
                try repository.deleteSkill(skill)
            }.value
            guard selectedHost.id == host.id else { return }
            realSkills.removeAll { $0.id == skill.id }
            persistSkillsSnapshot()
            loadSkills(force: true)
            return
        }

        let repository = skillRepository
        try await Task.detached(priority: .userInitiated) {
            try repository.deleteSkill(skill)
        }.value
        guard selectedHost.id == host.id else { return }
        realSkills.removeAll { $0.id == skill.id }
        persistSkillsSnapshot()
        loadSkills(force: true)
    }

    func updateSkillGitRepo(
        _ skill: SkillData,
        completion: @escaping @MainActor (Result<Void, Error>) -> Void
    ) {
        guard skill.hostID == selectedHost.id else {
            completion(.failure(StoreOperationError.targetChanged))
            return
        }
        if selectedHost.isRemote {
            let host = selectedHost
            let repository: RemoteAgentRepository
            do {
                repository = try remoteAgentRepository(for: host)
            } catch {
                completion(.failure(error))
                return
            }
            Task {
                do {
                    try await Task.detached(priority: .userInitiated) {
                        try repository.updateSkill(skill)
                    }.value
                    if selectedHost.id == host.id {
                        loadSkills(force: true)
                    }
                    completion(.success(()))
                } catch {
                    completion(.failure(error))
                }
            }
            return
        }

        skillRepository.updateGitRepo(skill) { [weak self] result in
            Task { @MainActor [weak self] in
                if case .success = result {
                    self?.loadSkills(force: true)
                }
                completion(result)
            }
        }
    }

    func probeMCPTools(_ mcp: MCPData) async -> Result<[MCPTool], MCPClientError> {
        guard mcp.hostID == selectedHost.id else {
            return .failure(
                .message(StoreOperationError.targetChanged.localizedDescription)
            )
        }
        diagLog("tools/list start name=\(mcp.name) target=\(mcp.command ?? mcp.url ?? "")")

        let result: Result<[MCPTool], MCPClientError>
        if selectedHost.isRemote {
            do {
                let repository = try remoteAgentRepository(
                    for: selectedHost
                )
                if mcp.url != nil {
                    result = await repository.probeHTTPMCP(mcp)
                } else {
                    result = await repository.probeStdioMCP(mcp)
                }
            } catch {
                result = .failure(.message(error.localizedDescription))
            }
        } else if let url = mcp.url {
            result = await MCPClient.listToolsHTTP(url: url)
        } else if let command = mcp.command {
            result = await MCPClient.listToolsStdio(
                command: command,
                args: mcp.args,
                env: mcp.env,
                cwd: mcp.cwd
            )
        } else {
            result = .failure(.message("缺少 command/url"))
        }

        let toolsCount: Int
        switch result {
        case .success(let tools):
            setCachedTools(for: mcp, tools: tools)
            toolsCount = tools.count
        case .failure:
            toolsCount = -1
        }

        diagLog(
            "tools/list done name=\(mcp.name) ok=\(toolsCount >= 0) "
                + "toolsCount=\(toolsCount)"
        )
        return result
    }
}
