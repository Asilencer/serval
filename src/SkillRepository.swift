import Foundation
import Darwin

struct SkillRepository: Sendable {
    private enum SkillRepositoryError: LocalizedError {
        case invalidSkillConfig(String)
        case nothingToDelete(String)
        case missingSkillSource(String)
        case globalSkillExists(String)

        var errorDescription: String? {
            switch self {
            case .invalidSkillConfig(let platform):
                return "无法解析 \(platform) 技能配置，操作已中止"
            case .nothingToDelete(let skillName):
                return "未找到 \(skillName) 的本地目录或关联配置"
            case .missingSkillSource(let skillName):
                return "未找到 \(skillName) 的技能目录"
            case .globalSkillExists(let skillName):
                return "全局目录中已存在同名技能 \(skillName)"
            }
        }
    }

    func loadSkills() -> [SkillData] {
        let fileManager = FileManager.default
        let homeDir = NSHomeDirectory()

        let globalSkillsDir = homeDir + "/.agents/skills"
        let claudeSkillsDir = homeDir + "/.claude/skills"
        let codexSkillsDir = homeDir + "/.codex/skills"
        let traexSkillsDir = homeDir + "/.trae/skills"
        let traexSkillsConfig = homeDir + "/.trae/skill-config.json"
        let skillLockFile = homeDir + "/.agents/.skill-lock.json"
        let codexSkillOverrides = loadCodexSkillOverrides(homeDir: homeDir)
        let traexConfig = loadSkillConfigIfPresent(at: traexSkillsConfig)
        let traexDisabledSkills = Set(traexConfig["disabledSkills"] as? [String] ?? [])

        var skillsByName: [String: SkillData] = [:]
        var skillLockInfo: [String: SkillLockInfo] = [:]

        if fileManager.fileExists(atPath: skillLockFile),
           let data = try? Data(contentsOf: URL(fileURLWithPath: skillLockFile)),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let skills = json["skills"] as? [String: Any] {
            for (skillName, value) in skills {
                guard let info = value as? [String: Any] else { continue }
                skillLockInfo[skillName] = SkillLockInfo(
                    source: info["source"] as? String ?? "",
                    sourceType: info["sourceType"] as? String ?? "",
                    sourceUrl: info["sourceUrl"] as? String ?? "",
                    skillPath: info["skillPath"] as? String ?? "",
                    skillFolderHash: info["skillFolderHash"] as? String ?? ""
                )
            }
        }

        func checkIsGitRepo(_ path: String) -> Bool {
            fileManager.fileExists(atPath: path + "/.git")
        }

        func descriptionAndGitInfo(
            for skillName: String,
            path: String
        ) -> (description: String, gitUrl: String?, isGitRepo: Bool, lockInfo: SkillLockInfo?) {
            let lockInfo = skillLockInfo[skillName]
            return (
                description: parseSkillDescription(at: path),
                gitUrl: lockInfo?.sourceUrl ?? getGitUrl(for: path),
                isGitRepo: checkIsGitRepo(path),
                lockInfo: lockInfo
            )
        }

        func upsertSkill(
            name: String,
            path: String,
            location: String,
            installScope: SkillInstallScope,
            configure: (inout SkillData) -> Void
        ) {
            if var existing = skillsByName[name] {
                configure(&existing)
                skillsByName[name] = existing
                return
            }

            let info = descriptionAndGitInfo(for: name, path: path)
            var skill = SkillData(
                name: name,
                description: info.description,
                location: location,
                installScope: installScope,
                isEnabledInClaude: false,
                isEnabledInCodex: false,
                isEnabledInTraeX: false,
                gitUrl: info.gitUrl,
                isGitRepo: info.isGitRepo,
                lockInfo: info.lockInfo,
                installedPlatforms: installScope.platform.map { [$0] } ?? []
            )
            configure(&skill)
            skillsByName[name] = skill
        }

        if let items = try? fileManager.contentsOfDirectory(atPath: globalSkillsDir) {
            for item in items where !item.hasPrefix(".") {
                let skillPath = globalSkillsDir + "/" + item
                var isDirectory: ObjCBool = false
                guard fileManager.fileExists(atPath: skillPath, isDirectory: &isDirectory),
                      isDirectory.boolValue,
                      fileManager.fileExists(atPath: skillPath + "/SKILL.md") else {
                    continue
                }
                upsertSkill(
                    name: item,
                    path: skillPath,
                    location: "~/.agents/skills/\(item)",
                    installScope: .global
                ) {
                    $0.isEnabledInCodex = codexSkillIsEnabled(
                        at: skillPath,
                        overrides: codexSkillOverrides
                    )
                }
            }
        }

        func markInstalled(
            _ skill: inout SkillData,
            platform: AgentPlatform,
            enabled: Bool
        ) {
            if !skill.installedPlatforms.contains(platform) {
                skill.installedPlatforms.append(platform)
            }
            switch platform {
            case .claude:
                skill.isEnabledInClaude = enabled
            case .codex:
                skill.isEnabledInCodex = enabled
            case .traex:
                skill.isEnabledInTraeX = enabled
            }
        }

        func scanLinkedSkills(
            in directory: String,
            locationPrefix: String,
            installScope: SkillInstallScope,
            excludedItems: Set<String> = [],
            configure: @escaping (inout SkillData) -> Void
        ) {
            guard let items = try? fileManager.contentsOfDirectory(atPath: directory) else { return }

            for item in items where !item.hasPrefix(".") && !excludedItems.contains(item) {
                let skillPath = directory + "/" + item
                var isDirectory: ObjCBool = false
                guard fileManager.fileExists(atPath: skillPath, isDirectory: &isDirectory),
                      isDirectory.boolValue,
                      fileManager.fileExists(atPath: skillPath + "/SKILL.md") else {
                    continue
                }

                upsertSkill(
                    name: item,
                    path: skillPath,
                    location: "\(locationPrefix)/\(item)",
                    installScope: installScope,
                    configure: configure
                )
            }
        }

        scanLinkedSkills(
            in: claudeSkillsDir,
            locationPrefix: "~/.claude/skills",
            installScope: .claude
        ) { markInstalled(&$0, platform: .claude, enabled: true) }

        scanLinkedSkills(
            in: codexSkillsDir,
            locationPrefix: "~/.codex/skills",
            installScope: .codex,
            excludedItems: [".system", "codex-primary-runtime"]
        ) {
            markInstalled(
                &$0,
                platform: .codex,
                enabled: $0.isEnabledInCodex || codexSkillIsEnabled(
                    at: codexSkillsDir + "/" + $0.name,
                    overrides: codexSkillOverrides
                )
            )
        }

        scanLinkedSkills(
            in: traexSkillsDir,
            locationPrefix: "~/.trae/skills",
            installScope: .traex
        ) {
            markInstalled(
                &$0,
                platform: .traex,
                enabled: !traexDisabledSkills.contains($0.name)
            )
        }

        return skillsByName.values.sorted { $0.name < $1.name }
    }

    func toggleSkill(_ skill: SkillData, for platform: AgentPlatform) throws {
        let homeDir = NSHomeDirectory()
        let enabled = !skill.isEnabled(for: platform)

        switch platform {
        case .claude:
            try setSymlinkedSkillEnabled(
                skillName: skill.name,
                sourcePath: resolvedSkillPath(for: skill, homeDir: homeDir),
                enabled: enabled,
                homeDir: homeDir,
                relativeDirectory: ".claude/skills"
            )
        case .codex:
            try setCodexSkillEnabled(skill: skill, enabled: enabled, homeDir: homeDir)
        case .traex:
            try setTraeXSkillEnabled(skill: skill, enabled: enabled, homeDir: homeDir)
        }
    }

    func migrateSkill(_ skill: SkillData) throws {
        let fileManager = FileManager.default
        let homeDir = NSHomeDirectory()
        let globalSkillsDir = homeDir + "/.agents/skills"
        let sourceLocation = expandedSkillLocation(skill.location, homeDir: homeDir)
        let sourcePath = try resolvedSkillPath(for: skill, homeDir: homeDir)
        let destinationPath = globalSkillsDir + "/" + skill.name

        if !fileManager.fileExists(atPath: globalSkillsDir) {
            try fileManager.createDirectory(
                atPath: globalSkillsDir,
                withIntermediateDirectories: true,
                attributes: nil
            )
        }

        if fileManager.fileExists(atPath: destinationPath) {
            throw SkillRepositoryError.globalSkillExists(skill.name)
        }

        try fileManager.moveItem(atPath: sourcePath, toPath: destinationPath)

        if sourceLocation != destinationPath,
           pathExistsIncludingBrokenSymlink(sourceLocation) {
            try? fileManager.removeItem(atPath: sourceLocation)
        }

        if skill.isEnabledInClaude {
            try setSymlinkedSkillEnabled(
                skillName: skill.name,
                sourcePath: destinationPath,
                enabled: true,
                homeDir: homeDir,
                relativeDirectory: ".claude/skills"
            )
        }

        try setCodexSkillEnabled(
            skillName: skill.name,
            sourcePath: destinationPath,
            enabled: skill.isEnabledInCodex,
            homeDir: homeDir
        )

        if skill.isEnabledInTraeX {
            try setTraeXSkillEnabled(
                skillName: skill.name,
                sourcePath: destinationPath,
                enabled: true,
                homeDir: homeDir
            )
        }
    }

    func deleteSkill(_ skill: SkillData) throws {
        let fileManager = FileManager.default
        let homeDir = NSHomeDirectory()
        var didChange = false

        for path in deletionPaths(for: skill, homeDir: homeDir) {
            if try removeItemIfExists(at: path, fileManager: fileManager) {
                didChange = true
            }
        }

        guard didChange else {
            throw SkillRepositoryError.nothingToDelete(skill.name)
        }
    }

    func updateGitRepo(
        _ skill: SkillData,
        completion: @escaping @MainActor (Result<Void, Error>) -> Void
    ) {
        @Sendable func errorResult(_ message: String) -> NSError {
            NSError(
                domain: "Serval.SkillUpdate",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: message]
            )
        }

        @Sendable func finishOnMain(_ result: Result<Void, Error>) {
            Task { @MainActor in
                completion(result)
            }
        }

        guard let lockInfo = skill.lockInfo else {
            finishOnMain(.failure(errorResult("无法获取技能仓库信息")))
            return
        }

        guard lockInfo.supportsRemoteUpdate else {
            finishOnMain(.failure(errorResult("当前只支持 GitHub 来源的技能自动更新")))
            return
        }

        let homeDir = NSHomeDirectory()
        let skillPath = skill.location.replacingOccurrences(of: "~", with: homeDir)

        guard FileManager.default.fileExists(atPath: skillPath) else {
            finishOnMain(.failure(errorResult("目录不存在: \(skillPath)")))
            return
        }

        DispatchQueue.global(qos: .userInitiated).async {
            let fileManager = FileManager.default
            let tempDir = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let stagingPath = skillPath + ".updating-\(UUID().uuidString)"
            let backupPath = skillPath + ".backup"

            func removeItemIfExists(at path: String) {
                guard fileManager.fileExists(atPath: path) else { return }
                try? fileManager.removeItem(atPath: path)
            }

            func rollbackIfNeeded() -> Bool {
                guard !fileManager.fileExists(atPath: skillPath),
                      fileManager.fileExists(atPath: backupPath) else {
                    return false
                }

                do {
                    try fileManager.moveItem(atPath: backupPath, toPath: skillPath)
                    return true
                } catch {
                    diagLog(
                        "skill update rollback failed name=\(skill.name): "
                            + error.localizedDescription
                    )
                    return false
                }
            }

            func finish(_ result: Result<Void, Error>) {
                finishOnMain(result)
            }

            func downloadArchive(to zipFile: URL) throws {
                guard !lockInfo.archiveURLs.isEmpty else {
                    throw NSError(
                        domain: "Serval.SkillUpdate",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "无效的 GitHub 仓库 URL"]
                    )
                }

                for archiveURL in lockInfo.archiveURLs {
                    do {
                        let data = try Data(contentsOf: archiveURL)
                        try data.write(to: zipFile, options: .atomic)
                        return
                    } catch {
                        continue
                    }
                }

                throw NSError(
                    domain: "Serval.SkillUpdate",
                    code: 1,
                    userInfo: [
                        NSLocalizedDescriptionKey:
                            "无法下载技能归档，请确认仓库地址可访问，"
                                + "且默认分支为 main 或 master"
                    ]
                )
            }

            do {
                try fileManager.createDirectory(
                    at: tempDir,
                    withIntermediateDirectories: true,
                    attributes: nil
                )

                let zipFile = tempDir.appendingPathComponent("repo.zip")
                try downloadArchive(to: zipFile)

                let unzipProcess = Process()
                unzipProcess.currentDirectoryURL = tempDir
                unzipProcess.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
                unzipProcess.arguments = ["-q", "repo.zip"]
                try unzipProcess.run()
                unzipProcess.waitUntilExit()
                guard unzipProcess.terminationStatus == 0 else {
                    throw NSError(
                        domain: "Serval.SkillUpdate",
                        code: Int(unzipProcess.terminationStatus),
                        userInfo: [NSLocalizedDescriptionKey: "解压失败"]
                    )
                }

                let extractedItems = try fileManager.contentsOfDirectory(
                    at: tempDir,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                )
                guard let extractedDir = extractedItems.first(where: {
                    (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                }) else {
                    finish(.failure(errorResult("无法找到解压后的目录")))
                    return
                }

                let skillPathInRepo = extractedDir.appendingPathComponent(lockInfo.skillPath)
                var isDirectory: ObjCBool = false
                let replacementSourcePath: String
                if fileManager.fileExists(atPath: skillPathInRepo.path, isDirectory: &isDirectory),
                   isDirectory.boolValue {
                    replacementSourcePath = skillPathInRepo.path
                } else {
                    let parentPath = skillPathInRepo.deletingLastPathComponent().path
                    guard fileManager.fileExists(atPath: parentPath, isDirectory: &isDirectory),
                          isDirectory.boolValue else {
                        finish(.failure(errorResult("无法在仓库中找到技能目录: \(lockInfo.skillPath)")))
                        return
                    }
                    replacementSourcePath = parentPath
                }

                removeItemIfExists(at: stagingPath)
                try fileManager.copyItem(atPath: replacementSourcePath, toPath: stagingPath)

                removeItemIfExists(at: backupPath)
                try fileManager.moveItem(atPath: skillPath, toPath: backupPath)

                do {
                    try fileManager.moveItem(atPath: stagingPath, toPath: skillPath)
                } catch {
                    let rolledBack = rollbackIfNeeded()
                    throw NSError(
                        domain: "Serval.SkillUpdate",
                        code: 2,
                        userInfo: [
                            NSLocalizedDescriptionKey: rolledBack
                                ? "替换技能目录失败，已自动回滚"
                                : "替换技能目录失败，且回滚未完成"
                        ]
                    )
                }

                removeItemIfExists(at: backupPath)
                try? fileManager.removeItem(at: tempDir)
                finish(.success(()))
            } catch {
                let rolledBack = rollbackIfNeeded()
                removeItemIfExists(at: stagingPath)
                try? fileManager.removeItem(at: tempDir)
                let message = rolledBack
                    ? "更新失败: \(error.localizedDescription)，已自动回滚本地目录"
                    : "更新失败: \(error.localizedDescription)"
                finish(.failure(errorResult(message)))
            }
        }
    }

    private func loadSkillConfigIfPresent(at path: String) -> [String: Any] {
        guard let data = FileManager.default.contents(atPath: path),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return json
    }

    private func loadCodexSkillOverrides(homeDir: String) -> [String: Bool] {
        let configPath = homeDir + "/.codex/config.toml"
        guard let content = try? String(
            contentsOf: URL(fileURLWithPath: configPath),
            encoding: .utf8
        ) else {
            return [:]
        }

        var overrides: [String: Bool] = [:]
        var inSkillConfig = false
        var currentPath: String?
        var currentEnabled: Bool?

        func flush() {
            guard let currentPath, let currentEnabled else { return }
            for key in skillOverrideLookupKeys(for: currentPath, homeDir: homeDir) {
                overrides[key] = currentEnabled
            }
        }

        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line == "[[skills.config]]" {
                flush()
                inSkillConfig = true
                currentPath = nil
                currentEnabled = nil
                continue
            }
            if line.hasPrefix("[") {
                flush()
                inSkillConfig = false
                currentPath = nil
                currentEnabled = nil
                continue
            }
            guard inSkillConfig, let separator = line.firstIndex(of: "=") else { continue }

            let key = line[..<separator].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: separator)...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if key == "path" {
                currentPath = value.trimmingCharacters(
                    in: CharacterSet(charactersIn: "\"'")
                )
            } else if key == "enabled" {
                currentEnabled = value.lowercased().hasPrefix("true")
            }
        }
        flush()
        return overrides
    }

    private func codexSkillIsEnabled(
        at skillDirectory: String,
        overrides: [String: Bool]
    ) -> Bool {
        let homeDir = NSHomeDirectory()
        return skillOverrideLookupKeys(for: skillDirectory, homeDir: homeDir)
            .compactMap { overrides[$0] }
            .last ?? true
    }

    private func skillOverrideLookupKeys(
        for path: String,
        homeDir: String
    ) -> [String] {
        let manifestPath = standardizedSkillManifestPath(path, homeDir: homeDir)
        let resolvedPath = URL(fileURLWithPath: manifestPath)
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .path
        return manifestPath == resolvedPath ? [manifestPath] : [manifestPath, resolvedPath]
    }

    private func standardizedSkillManifestPath(_ path: String, homeDir: String) -> String {
        var expandedPath = expandedSkillLocation(path, homeDir: homeDir)
        if URL(fileURLWithPath: expandedPath).lastPathComponent != "SKILL.md" {
            expandedPath += "/SKILL.md"
        }
        return URL(fileURLWithPath: expandedPath).standardizedFileURL.path
    }

    private func setCodexSkillEnabled(
        skill: SkillData,
        enabled: Bool,
        homeDir: String
    ) throws {
        try setCodexSkillEnabled(
            skillName: skill.name,
            sourcePath: resolvedSkillPath(for: skill, homeDir: homeDir),
            enabled: enabled,
            homeDir: homeDir
        )
    }

    private func setCodexSkillEnabled(
        skillName: String,
        sourcePath: String,
        enabled: Bool,
        homeDir: String
    ) throws {
        let fileManager = FileManager.default
        let globalPath = homeDir + "/.agents/skills/" + skillName
        let codexPath = homeDir + "/.codex/skills/" + skillName

        if enabled,
           !fileManager.fileExists(atPath: globalPath),
           !pathExistsIncludingBrokenSymlink(codexPath) {
            try setSymlinkedSkillEnabled(
                skillName: skillName,
                sourcePath: sourcePath,
                enabled: true,
                homeDir: homeDir,
                relativeDirectory: ".codex/skills"
            )
        }

        var paths = [sourcePath]
        if fileManager.fileExists(atPath: globalPath) {
            paths.append(globalPath)
        }
        if pathExistsIncludingBrokenSymlink(codexPath) {
            paths.append(codexPath)
        }
        try writeCodexSkillOverrides(paths: paths, enabled: enabled, homeDir: homeDir)
    }

    private func writeCodexSkillOverrides(
        paths: [String],
        enabled: Bool,
        homeDir: String
    ) throws {
        let configURL = URL(fileURLWithPath: homeDir + "/.codex/config.toml")
        var lines: [String]
        if FileManager.default.fileExists(atPath: configURL.path) {
            guard let content = try? String(contentsOf: configURL, encoding: .utf8) else {
                throw SkillRepositoryError.invalidSkillConfig("Codex")
            }
            lines = content.components(separatedBy: .newlines)
        } else {
            lines = []
        }

        let manifestPaths = Array(Set(paths.map {
            standardizedSkillManifestPath($0, homeDir: homeDir)
        })).sorted()

        for manifestPath in manifestPaths {
            var blockStart: Int?
            var matchingBlock: Range<Int>?
            var index = 0
            while index <= lines.count {
                let isBoundary = index == lines.count
                    || lines[index].trimmingCharacters(in: .whitespacesAndNewlines)
                        .hasPrefix("[")
                if isBoundary {
                    if let start = blockStart {
                        let block = start..<index
                        let configuredPath = block.compactMap { lineIndex -> String? in
                            let line = lines[lineIndex]
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                            guard line.hasPrefix("path"),
                                  let separator = line.firstIndex(of: "=") else {
                                return nil
                            }
                            return line[line.index(after: separator)...]
                                .trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
                        }.first
                        if configuredPath.map({
                            standardizedSkillManifestPath($0, homeDir: homeDir)
                        }) == manifestPath {
                            matchingBlock = block
                            break
                        }
                    }

                    if index < lines.count,
                       lines[index].trimmingCharacters(in: .whitespacesAndNewlines)
                        == "[[skills.config]]" {
                        blockStart = index
                    } else {
                        blockStart = nil
                    }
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

        try FileManager.default.createDirectory(
            at: configURL.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: nil
        )
        try lines.joined(separator: "\n").write(to: configURL, atomically: true, encoding: .utf8)
    }

    private func setTraeXSkillEnabled(
        skill: SkillData,
        enabled: Bool,
        homeDir: String
    ) throws {
        try setTraeXSkillEnabled(
            skillName: skill.name,
            sourcePath: resolvedSkillPath(for: skill, homeDir: homeDir),
            enabled: enabled,
            homeDir: homeDir
        )
    }

    private func setTraeXSkillEnabled(
        skillName: String,
        sourcePath: String,
        enabled: Bool,
        homeDir: String
    ) throws {
        let linkPath = homeDir + "/.trae/skills/" + skillName
        if enabled, !pathExistsIncludingBrokenSymlink(linkPath) {
            try setSymlinkedSkillEnabled(
                skillName: skillName,
                sourcePath: sourcePath,
                enabled: true,
                homeDir: homeDir,
                relativeDirectory: ".trae/skills"
            )
        }
        try updateDisabledSkillConfig(
            at: homeDir + "/.trae/skill-config.json",
            skillName: skillName,
            enabled: enabled,
            platform: "TraeX"
        )
    }

    private func updateDisabledSkillConfig(
        at path: String,
        skillName: String,
        enabled: Bool,
        platform: String
    ) throws {
        let fileManager = FileManager.default
        let configURL = URL(fileURLWithPath: path)
        var json: [String: Any]
        if fileManager.fileExists(atPath: path) {
            guard let data = fileManager.contents(atPath: path),
                  let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw SkillRepositoryError.invalidSkillConfig(platform)
            }
            json = value
        } else {
            json = [:]
        }

        var disabledSkills = json["disabledSkills"] as? [String] ?? []
        disabledSkills.removeAll { $0 == skillName }
        if !enabled {
            disabledSkills.append(skillName)
        }
        json["disabledSkills"] = disabledSkills.sorted()

        try fileManager.createDirectory(
            at: configURL.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: nil
        )
        let data = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted])
        try data.write(to: configURL, options: .atomic)
    }

    private func setSymlinkedSkillEnabled(
        skillName: String,
        sourcePath: String,
        enabled: Bool,
        homeDir: String,
        relativeDirectory: String
    ) throws {
        let fileManager = FileManager.default
        let skillsDir = homeDir + "/" + relativeDirectory
        let skillLinkPath = skillsDir + "/" + skillName

        if enabled {
            guard fileManager.fileExists(atPath: sourcePath) else {
                throw SkillRepositoryError.missingSkillSource(skillName)
            }

            if !fileManager.fileExists(atPath: skillsDir) {
                try fileManager.createDirectory(
                    atPath: skillsDir,
                    withIntermediateDirectories: true,
                    attributes: nil
                )
            }

            if pathExistsIncludingBrokenSymlink(skillLinkPath) {
                try fileManager.removeItem(atPath: skillLinkPath)
            }

            try fileManager.createSymbolicLink(
                atPath: skillLinkPath,
                withDestinationPath: sourcePath
            )
        } else if pathExistsIncludingBrokenSymlink(skillLinkPath) {
            try fileManager.removeItem(atPath: skillLinkPath)
        }
    }

    private func deletionPaths(for skill: SkillData, homeDir: String) -> [String] {
        let candidates = [
            expandedSkillLocation(skill.location, homeDir: homeDir),
            homeDir + "/.agents/skills/" + skill.name,
            homeDir + "/.claude/skills/" + skill.name,
            homeDir + "/.codex/skills/" + skill.name,
            homeDir + "/.trae/skills/" + skill.name
        ]

        var seen = Set<String>()
        return candidates.filter { seen.insert($0).inserted }
    }

    private func pathExistsIncludingBrokenSymlink(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    private func removeItemIfExists(
        at path: String,
        fileManager: FileManager
    ) throws -> Bool {
        guard pathExistsIncludingBrokenSymlink(path) else { return false }
        try fileManager.removeItem(atPath: path)
        return true
    }

    private func expandedSkillLocation(_ location: String, homeDir: String) -> String {
        location.replacingOccurrences(of: "~", with: homeDir)
    }

    private func resolvedSkillPath(
        for skill: SkillData,
        homeDir: String
    ) throws -> String {
        let sourcePath = expandedSkillLocation(skill.location, homeDir: homeDir)
        let resolvedPath = URL(fileURLWithPath: sourcePath).resolvingSymlinksInPath().path
        let fileManager = FileManager.default

        if fileManager.fileExists(atPath: resolvedPath) {
            return resolvedPath
        }
        if fileManager.fileExists(atPath: sourcePath) {
            return sourcePath
        }

        throw SkillRepositoryError.missingSkillSource(skill.name)
    }

    private func parseSkillDescription(at path: String) -> String {
        func normalizeDescription(_ raw: String) -> String {
            var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            for _ in 0..<2 {
                guard text.count >= 2 else { break }
                let first = text.first!
                let last = text.last!
                if (first == "\"" && last == "\"") || (first == "'" && last == "'") {
                    text = String(text.dropFirst().dropLast())
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                } else {
                    break
                }
            }
            return text.replacingOccurrences(
                of: "\\s+",
                with: " ",
                options: .regularExpression
            )
        }

        let fileManager = FileManager.default
        let manifestPath = path + "/manifest.json"
        if fileManager.fileExists(atPath: manifestPath),
           let data = try? Data(contentsOf: URL(fileURLWithPath: manifestPath)),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return normalizeDescription(json["description"] as? String ?? "")
        }

        let packagePath = path + "/package.json"
        if fileManager.fileExists(atPath: packagePath),
           let data = try? Data(contentsOf: URL(fileURLWithPath: packagePath)),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return normalizeDescription(json["description"] as? String ?? "")
        }

        let skillMdPath = path + "/SKILL.md"
        guard fileManager.fileExists(atPath: skillMdPath),
              let content = try? String(contentsOfFile: skillMdPath, encoding: .utf8) else {
            return ""
        }

        if let regex = try? NSRegularExpression(
            pattern: "<description>([\\s\\S]*?)</description>",
            options: [.caseInsensitive]
        ) {
            let range = NSRange(content.startIndex..<content.endIndex, in: content)
            if let match = regex.firstMatch(in: content, options: [], range: range),
               let descriptionRange = Range(match.range(at: 1), in: content) {
                let description = normalizeDescription(String(content[descriptionRange]))
                if !description.isEmpty {
                    return description
                }
            }
        }

        if content.hasPrefix("---"),
           let endFrontmatter = content.range(
               of: "---",
               options: [],
               range: content.index(content.startIndex, offsetBy: 3)..<content.endIndex
           ) {
            let frontmatter = String(content[content.startIndex..<endFrontmatter.lowerBound])
            let lines = frontmatter.components(separatedBy: .newlines)
            var inDescription = false
            var descriptionLines: [String] = []

            for line in lines {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.lowercased().hasPrefix("description:") {
                    inDescription = true
                    if !(trimmed.hasSuffix(">") || trimmed.hasSuffix("|")) {
                        let description = normalizeDescription(String(trimmed.dropFirst(12)))
                        if !description.isEmpty {
                            return description
                        }
                    }
                    continue
                }

                guard inDescription else { continue }

                if !line.hasPrefix(" ")
                    && !line.hasPrefix("\t")
                    && trimmed.contains(":")
                    && !trimmed.hasPrefix("-") {
                    break
                }

                if !trimmed.isEmpty {
                    descriptionLines.append(trimmed)
                }
            }

            if !descriptionLines.isEmpty {
                return normalizeDescription(descriptionLines.joined(separator: " "))
            }
        }

        let lines = content.components(separatedBy: .newlines)
        var captureDescription = false
        var descriptionLines: [String] = []

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("##") && trimmed.lowercased().contains("description") {
                captureDescription = true
                continue
            }

            if trimmed.hasPrefix("##") {
                if captureDescription { break }
                continue
            }

            if captureDescription && !trimmed.isEmpty {
                descriptionLines.append(trimmed)
            }
        }

        return descriptionLines.isEmpty
            ? ""
            : normalizeDescription(descriptionLines.joined(separator: " "))
    }

    private func getGitUrl(for path: String) -> String? {
        let fileManager = FileManager.default

        let gitConfigPath = path + "/.git/config"
        if fileManager.fileExists(atPath: gitConfigPath),
           let content = try? String(contentsOfFile: gitConfigPath, encoding: .utf8) {
            let lines = content.components(separatedBy: .newlines)
            var inOrigin = false
            for line in lines {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed == "[remote \"origin\"]" {
                    inOrigin = true
                } else if trimmed.hasPrefix("[") {
                    inOrigin = false
                } else if inOrigin && trimmed.hasPrefix("url = ") {
                    return normalizeGitUrl(String(trimmed.dropFirst(6)))
                }
            }
        }

        let candidateFiles = [path + "/package.json", path + "/manifest.json"]
        for candidate in candidateFiles where fileManager.fileExists(atPath: candidate) {
            if let data = try? Data(contentsOf: URL(fileURLWithPath: candidate)),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let repository = json["repository"] as? String {
                    return normalizeGitUrl(repository)
                }
                if let repository = json["repository"] as? [String: Any],
                   let url = repository["url"] as? String {
                    return normalizeGitUrl(url)
                }
            }
        }

        let skillMdPath = path + "/SKILL.md"
        if fileManager.fileExists(atPath: skillMdPath),
           let content = try? String(contentsOfFile: skillMdPath, encoding: .utf8),
           content.hasPrefix("---"),
           let endFrontmatter = content.range(
               of: "---",
               options: [],
               range: content.index(content.startIndex, offsetBy: 3)..<content.endIndex
           ) {
            let frontmatter = String(content[content.startIndex..<endFrontmatter.lowerBound])
            for line in frontmatter.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.lowercased().hasPrefix("repository:") {
                    let repository = String(trimmed.dropFirst(11))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    return normalizeGitUrl(repository)
                }
            }
        }

        return nil
    }

    private func normalizeGitUrl(_ url: String) -> String {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.hasPrefix("git@") {
            let parts = trimmed.components(separatedBy: ":")
            if parts.count == 2 {
                let domain = parts[0].replacingOccurrences(of: "git@", with: "")
                let repo = parts[1].replacingOccurrences(of: ".git", with: "")
                return "https://\(domain)/\(repo)"
            }
        }

        if trimmed.hasPrefix("github:") {
            let repo = String(trimmed.dropFirst(7))
            return "https://github.com/\(repo.replacingOccurrences(of: ".git", with: ""))"
        }

        if trimmed.hasPrefix("gitlab:") {
            let repo = String(trimmed.dropFirst(7))
            return "https://gitlab.com/\(repo.replacingOccurrences(of: ".git", with: ""))"
        }

        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            return trimmed.replacingOccurrences(of: ".git", with: "")
        }

        if !trimmed.contains("://") && trimmed.contains("/") {
            return "https://github.com/\(trimmed.replacingOccurrences(of: ".git", with: ""))"
        }

        return trimmed
    }
}
