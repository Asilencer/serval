import SwiftUI
import Foundation
@preconcurrency import Dispatch
import Darwin

enum AppTheme: String, CaseIterable, Identifiable {
    case light = "浅色", dark = "深色"
    var id: Self { self }
    
    var colorScheme: ColorScheme? {
        switch self {
        case .light: return .light
        case .dark: return .dark
        }
    }
}

struct PromptData: Identifiable, @unchecked Sendable {
    // Keep row identity stable across periodic reloads so expanded editors do not collapse.
    var id: String { "\(hostID)|\(filePath)" }
    let name: String
    let subtitle: String
    let description: String
    let iconName: String
    let color: Color
    let filePath: String
    var content: String
    var isEnabled: Bool
    var revision: String? = nil
    var originalFileExists: Bool? = nil
    var hostID: String = "local"
}

extension PromptData: Codable {
    private enum CodingKeys: String, CodingKey {
        case name
        case subtitle
        case description
        case iconName
        case filePath
        case content
        case isEnabled
        case revision
        case originalFileExists
        case hostID
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let decodedName = try values.decode(String.self, forKey: .name)
        name = decodedName
        subtitle = try values.decode(String.self, forKey: .subtitle)
        description = try values.decode(String.self, forKey: .description)
        iconName = try values.decode(String.self, forKey: .iconName)
        let platformName = AgentPlatform.allCases.first {
            decodedName.localizedCaseInsensitiveContains($0.rawValue)
        }?.rawValue ?? decodedName
        color = platformAccentColor(for: platformName)
        filePath = try values.decode(String.self, forKey: .filePath)
        content = try values.decode(String.self, forKey: .content)
        isEnabled = try values.decode(Bool.self, forKey: .isEnabled)
        revision = try values.decodeIfPresent(String.self, forKey: .revision)
        originalFileExists = try values.decodeIfPresent(
            Bool.self,
            forKey: .originalFileExists
        )
        hostID = try values.decode(String.self, forKey: .hostID)
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(name, forKey: .name)
        try values.encode(subtitle, forKey: .subtitle)
        try values.encode(description, forKey: .description)
        try values.encode(iconName, forKey: .iconName)
        try values.encode(filePath, forKey: .filePath)
        try values.encode(content, forKey: .content)
        try values.encode(isEnabled, forKey: .isEnabled)
        try values.encodeIfPresent(revision, forKey: .revision)
        try values.encodeIfPresent(
            originalFileExists,
            forKey: .originalFileExists
        )
        try values.encode(hostID, forKey: .hostID)
    }
}

struct HookData: Identifiable, Codable, @unchecked Sendable {
    var id: String {
        "\(hostID)|\(platform)|\(filePath)|\(eventName)|\(matcher ?? "")|\(command ?? "")"
    }
    let platform: String
    let eventName: String // e.g. "PreToolUse", "PostToolUse"
    var command: String? // The command to execute, nil if no hooks attached
    let filePath: String // Path where the hook is defined
    var matcher: String? // The matcher condition, if any
    var isEnabled: Bool
    var hostID: String = "local"
}

struct PluginData: Identifiable, Codable, @unchecked Sendable {
    var id: String { "\(hostID)|\(platform)|\(scope)|\(installPath)|\(name)" }
    let name: String
    let author: String
    let version: String
    let scope: String
    let installPath: String
    let platform: String
    var isGitRepo: Bool = false
    var isEnabled: Bool = true
    var hostID: String = "local"
}

struct MCPData: Identifiable, Sendable {
    var id: String { "\(hostID)|\(platform)|\(scope ?? "")|\(sourcePath)|\(name)" }
    let name: String
    let command: String?
    let args: [String]?
    let url: String?
    let env: [String: String]?
    let cwd: String?
    var isEnabled: Bool
    let platform: String
    let sourcePath: String
    let scope: String?
    let transport: String?
    let hostID: String

    init(
        name: String,
        command: String?,
        args: [String]?,
        url: String?,
        env: [String: String]?,
        cwd: String? = nil,
        isEnabled: Bool,
        platform: String,
        sourcePath: String,
        scope: String? = nil,
        transport: String? = nil,
        hostID: String = "local"
    ) {
        self.name = name
        self.command = command
        self.args = args
        self.url = url
        self.env = env
        self.cwd = cwd
        self.isEnabled = isEnabled
        self.platform = platform
        self.sourcePath = sourcePath
        self.scope = scope
        self.transport = transport
        self.hostID = hostID
    }
}

extension MCPData: Codable {
    private enum CodingKeys: String, CodingKey {
        case name
        case command
        case args
        case url
        case cwd
        case isEnabled
        case platform
        case sourcePath
        case scope
        case transport
        case hostID
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            name: try values.decode(String.self, forKey: .name),
            command: try values.decodeIfPresent(String.self, forKey: .command),
            args: try values.decodeIfPresent([String].self, forKey: .args),
            url: try values.decodeIfPresent(String.self, forKey: .url),
            env: nil,
            cwd: try values.decodeIfPresent(String.self, forKey: .cwd),
            isEnabled: try values.decode(Bool.self, forKey: .isEnabled),
            platform: try values.decode(String.self, forKey: .platform),
            sourcePath: try values.decode(String.self, forKey: .sourcePath),
            scope: try values.decodeIfPresent(String.self, forKey: .scope),
            transport: try values.decodeIfPresent(
                String.self,
                forKey: .transport
            ),
            hostID: try values.decode(String.self, forKey: .hostID)
        )
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(name, forKey: .name)
        try values.encodeIfPresent(command, forKey: .command)
        try values.encodeIfPresent(args, forKey: .args)
        try values.encodeIfPresent(url, forKey: .url)
        try values.encodeIfPresent(cwd, forKey: .cwd)
        try values.encode(isEnabled, forKey: .isEnabled)
        try values.encode(platform, forKey: .platform)
        try values.encode(sourcePath, forKey: .sourcePath)
        try values.encodeIfPresent(scope, forKey: .scope)
        try values.encodeIfPresent(transport, forKey: .transport)
        try values.encode(hostID, forKey: .hostID)
    }
}

private struct MCPToolCacheItem: Codable {
    let name: String
    let description: String?
}

struct SkillLockInfo: Codable, Sendable {
    let source: String
    let sourceType: String
    let sourceUrl: String
    let skillPath: String
    let skillFolderHash: String

    var supportsRemoteUpdate: Bool {
        sourceType
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() == "github"
    }

    var archiveURLs: [URL] {
        guard supportsRemoteUpdate else { return [] }

        var repoUrl = sourceUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if repoUrl.hasSuffix(".git") {
            repoUrl.removeLast(4)
        }

        return ["main", "master"].compactMap { branch in
            URL(string: "\(repoUrl)/archive/refs/heads/\(branch).zip")
        }
    }
}

enum SkillInstallScope: String, Codable, Sendable {
    case global
    case claude
    case codex
    case traex

    var platform: AgentPlatform? {
        switch self {
        case .global:
            return nil
        case .claude:
            return .claude
        case .codex:
            return .codex
        case .traex:
            return .traex
        }
    }

    var isGlobal: Bool {
        self == .global
    }
}

struct SkillData: Identifiable, Codable, @unchecked Sendable {
    var id: String { "\(hostID)|\(installScope)|\(location)|\(name)" }
    let name: String
    let description: String
    let location: String // e.g., "~/.agents/skills/my-skill", "~/.claude/skills/my-skill"
    let installScope: SkillInstallScope
    var isEnabledInClaude: Bool
    var isEnabledInCodex: Bool
    var isEnabledInTraeX: Bool
    var gitUrl: String? // Optional git URL for external linking
    var isGitRepo: Bool // Whether the skill is a git repository (has .git directory)
    var lockInfo: SkillLockInfo? // Info from .skill-lock.json for updates
    var installedPlatforms: [AgentPlatform]
    var hostID: String = "local"

    var visiblePlatforms: [AgentPlatform] {
        if installScope.isGlobal {
            return AgentPlatform.skillTogglePlatforms
        }
        return AgentPlatform.skillTogglePlatforms.filter { installedPlatforms.contains($0) }
    }

    var canUpdateFromRemote: Bool {
        (hostID != ManagedHost.local.id && isGitRepo)
            || (lockInfo?.supportsRemoteUpdate ?? false)
    }

    func isEnabled(for platform: AgentPlatform) -> Bool {
        switch platform {
        case .claude:
            return isEnabledInClaude
        case .codex:
            return isEnabledInCodex
        case .traex:
            return isEnabledInTraeX
        }
    }
}

@MainActor
class Store: ObservableObject {
    private enum LoadTarget: Hashable {
        case prompts
        case hooks
        case plugins
        case mcps
        case skills
        case environment

        var refreshInterval: TimeInterval? {
            switch self {
            case .prompts, .hooks, .plugins, .mcps, .skills:
                return 60
            case .environment:
                return 120
            }
        }

        var cacheTarget: SnapshotCacheTarget {
            switch self {
            case .prompts: return .prompts
            case .hooks: return .hooks
            case .plugins: return .plugins
            case .mcps: return .mcps
            case .skills: return .skills
            case .environment: return .environment
            }
        }

        static let agentTargets: Set<LoadTarget> = [
            .prompts,
            .hooks,
            .plugins,
            .mcps,
            .skills
        ]
    }

    private struct LoadAssignment<Value: Sendable>: @unchecked Sendable {
        let keyPath: ReferenceWritableKeyPath<Store, Value>

        init(_ keyPath: ReferenceWritableKeyPath<Store, Value>) {
            self.keyPath = keyPath
        }
    }

    @Published var theme: AppTheme {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: "appTheme") }
    }

    @Published private(set) var managedHosts: [ManagedHost]
    @Published private(set) var sshConfigEntries: [SSHConfigEntry]
    @Published private(set) var isInitialized: Bool
    @Published var selectedHostID: String
    @Published var selectedInfrastructureHostID: String?
    @Published var hostStatuses: [String: HostConnectionStatus] = [:]
    @Published var environmentState: EnvironmentSnapshotState = .idle
    @Published private(set) var isAgentSyncing = false
    @Published private(set) var agentSyncError: String?
    @Published private(set) var lastAgentSyncAt: Date?
    @Published private(set) var isEnvironmentRefreshing = false
    @Published private(set) var environmentSyncError: String?

    // Real Hooks data reading from file system
    @Published var realHooks: [HookData] = []
    
    // Real Prompt data reading from file system
    @Published var prompts: [PromptData] = []
    
    // Real Plugin data reading from file system
    @Published var realPlugins: [PluginData] = []
    
    // Real MCP data reading from file system
    @Published var realMCPs: [MCPData] = []
    @Published private(set) var isMCPsLoading = false
    private let configRepository = ConfigRepository()
    let mcpRepository = MCPRepository()
    let skillRepository = SkillRepository()
    private let hostRepository = HostRepository()
    private let environmentRepository = EnvironmentRepository()
    private let snapshotCache = SnapshotCache()
    private var remoteAgentRepositories: [String: RemoteAgentRepository] = [:]
    private var loadedTargets: Set<LoadTarget> = []
    private var lastLoadedAt: [LoadTarget: Date] = [:]
    private var activeLoads: Set<LoadTarget> = []
    private var latestLoadTokens: [LoadTarget: UUID] = [:]
    private var visiblePayloads: [LoadTarget: Data] = [:]
    private var loadErrors: [LoadTarget: String] = [:]
    private var hasStartedMCPConfigWatchers = false

    // MCP tools cache (local)
    private let mcpToolsCacheDefaultsKey = "Serval.mcpToolsCache.v2"
    private var mcpToolsCache: [String: [MCPToolCacheItem]] = [:]

    // MCP config file watchers (to keep enabled/disabled in sync if edited elsewhere)
    nonisolated(unsafe) private var mcpConfigWatchers: [DispatchSourceFileSystemObject] = []
    nonisolated(unsafe) private var mcpReloadTimer: Timer? = nil
    
    // Real Skills data reading from file system
    @Published var realSkills: [SkillData] = []
    @Published private(set) var isSkillsLoading = false
    @Published private(set) var isPluginsLoading = false
    @Published private(set) var isHooksLoading = false
    
    init() {
        let savedTheme = UserDefaults.standard.string(forKey: "appTheme") ?? AppTheme.light.rawValue
        self.theme = AppTheme(rawValue: savedTheme) ?? .light
        let hostRepository = HostRepository()
        let sshConfigEntries = SSHConfigRepository.loadEntries()
        let loadedHosts = hostRepository.loadManagedHosts(
            using: sshConfigEntries
        )
        self.managedHosts = loadedHosts
        self.sshConfigEntries = sshConfigEntries
        self.isInitialized = hostRepository.isInitialized
        let savedHostID = UserDefaults.standard.string(forKey: "Serval.selectedHost.v1")
        self.selectedHostID = savedHostID.flatMap { candidate in
            loadedHosts.contains(where: { $0.id == candidate }) ? candidate : nil
        } ?? ManagedHost.local.id
        let savedInfrastructureHostID = UserDefaults.standard.string(
            forKey: "Serval.selectedInfrastructureHost.v1"
        )
        self.selectedInfrastructureHostID = savedInfrastructureHostID.flatMap { candidate in
            loadedHosts.contains(where: { $0.id == candidate && $0.isRemote })
                ? candidate
                : nil
        } ?? loadedHosts.first(where: \.isRemote)?.id
        self.loadMCPToolsCache()
        self.prepareAgentState(for: self.selectedHost)
        self.prepareEnvironmentState(for: self.selectedInfrastructureHost)
    }

    var selectedHost: ManagedHost {
        managedHosts.first(where: { $0.id == selectedHostID }) ?? .local
    }

    var remoteHosts: [ManagedHost] {
        managedHosts.filter(\.isRemote)
    }

    var selectedInfrastructureHost: ManagedHost? {
        guard let selectedInfrastructureHostID else { return nil }
        return remoteHosts.first { $0.id == selectedInfrastructureHostID }
    }

    func remoteAgentRepository(
        for host: ManagedHost
    ) throws -> RemoteAgentRepository {
        if let repository = remoteAgentRepositories[host.id] {
            return repository
        }
        let repository = try RemoteAgentRepository(host: host)
        remoteAgentRepositories[host.id] = repository
        return repository
    }

    func completeInitialization(selectedAliases: [String]) throws {
        try hostRepository.saveManagedAliases(selectedAliases)
        managedHosts = hostRepository.loadManagedHosts(
            using: sshConfigEntries
        )
        remoteAgentRepositories.removeAll()
        isInitialized = true
        selectHost(ManagedHost.local.id)
        normalizeInfrastructureSelection()
    }

    func updateManagedAliases(_ aliases: [String]) throws {
        try hostRepository.saveManagedAliases(aliases)
        managedHosts = hostRepository.loadManagedHosts(
            using: sshConfigEntries
        )
        remoteAgentRepositories.removeAll()
        if !managedHosts.contains(where: { $0.id == selectedHostID }) {
            selectHost(ManagedHost.local.id)
        }
        normalizeInfrastructureSelection()
    }

    func refreshSSHConfig() {
        let entries = SSHConfigRepository.loadEntries()
        sshConfigEntries = entries
        managedHosts = hostRepository.loadManagedHosts(using: entries)
        remoteAgentRepositories.removeAll()
        hostStatuses.removeAll()
        if !managedHosts.contains(where: { $0.id == selectedHostID }) {
            selectHost(ManagedHost.local.id)
        }
        normalizeInfrastructureSelection()
    }

    func selectHost(_ hostID: String) {
        guard managedHosts.contains(where: { $0.id == hostID }),
              selectedHostID != hostID else {
            return
        }
        selectedHostID = hostID
        UserDefaults.standard.set(hostID, forKey: "Serval.selectedHost.v1")
        prepareAgentState(for: selectedHost)
        syncAgentData()
    }

    func selectInfrastructureHost(_ hostID: String) {
        guard remoteHosts.contains(where: { $0.id == hostID }),
              selectedInfrastructureHostID != hostID else {
            return
        }
        selectedInfrastructureHostID = hostID
        UserDefaults.standard.set(
            hostID,
            forKey: "Serval.selectedInfrastructureHost.v1"
        )
        prepareEnvironmentState(for: selectedInfrastructureHost)
        loadEnvironment()
    }

    func testConnection(to host: ManagedHost) {
        guard host.isRemote else {
            hostStatuses[host.id] = .online
            return
        }
        hostStatuses[host.id] = .checking
        Task {
            let status = await Task.detached(priority: .userInitiated) {
                do {
                    let repository = try RemoteAgentRepository(host: host)
                    try repository.validateLinux()
                    return HostConnectionStatus.online
                } catch let error as RemoteAgentRepository.RemoteAgentError {
                    if case .unsupportedOperatingSystem(let os) = error {
                        return HostConnectionStatus.unsupported(os)
                    }
                    return HostConnectionStatus.offline(error.localizedDescription)
                } catch {
                    return HostConnectionStatus.offline(error.localizedDescription)
                }
            }.value
            hostStatuses[host.id] = status
        }
    }

    private func prepareAgentState(for host: ManagedHost) {
        mcpReloadTimer?.invalidate()
        mcpReloadTimer = nil
        loadedTargets.subtract(LoadTarget.agentTargets)
        lastLoadedAt = lastLoadedAt.filter {
            !LoadTarget.agentTargets.contains($0.key)
        }
        activeLoads.subtract(LoadTarget.agentTargets)
        for target in LoadTarget.agentTargets {
            latestLoadTokens.removeValue(forKey: target)
            visiblePayloads.removeValue(forKey: target)
            loadErrors.removeValue(forKey: target)
        }
        prompts = []
        realHooks = []
        realPlugins = []
        realMCPs = []
        realSkills = []

        for watcher in mcpConfigWatchers {
            watcher.cancel()
        }
        mcpConfigWatchers.removeAll()
        hasStartedMCPConfigWatchers = false
        restoreAgentSnapshots(for: host)
        updateSyncState()
    }

    private func restoreAgentSnapshots(for host: ManagedHost) {
        restoreSnapshot(
            [PromptData].self,
            target: .prompts,
            hostID: host.id
        ) { prompts = $0 }
        restoreSnapshot(
            [HookData].self,
            target: .hooks,
            hostID: host.id
        ) { realHooks = $0 }
        restoreSnapshot(
            [PluginData].self,
            target: .plugins,
            hostID: host.id
        ) { realPlugins = $0 }
        restoreSnapshot(
            [MCPData].self,
            target: .mcps,
            hostID: host.id
        ) { realMCPs = $0 }
        restoreSnapshot(
            [SkillData].self,
            target: .skills,
            hostID: host.id
        ) { realSkills = $0 }
        updateLastAgentSyncAt()
    }

    private func restoreSnapshot<Value: Decodable>(
        _ type: Value.Type,
        target: LoadTarget,
        hostID: String,
        assign: (Value) -> Void
    ) {
        guard let cached = snapshotCache.load(
            type,
            target: target.cacheTarget,
            hostID: hostID
        ) else {
            return
        }

        assign(cached.value)
        visiblePayloads[target] = cached.payload
        loadedTargets.insert(target)
        lastLoadedAt[target] = cached.updatedAt
    }

    private func normalizeInfrastructureSelection() {
        if let selectedInfrastructureHostID,
           remoteHosts.contains(where: { $0.id == selectedInfrastructureHostID }) {
            return
        }

        selectedInfrastructureHostID = remoteHosts.first?.id
        if let selectedInfrastructureHostID {
            UserDefaults.standard.set(
                selectedInfrastructureHostID,
                forKey: "Serval.selectedInfrastructureHost.v1"
            )
        } else {
            UserDefaults.standard.removeObject(
                forKey: "Serval.selectedInfrastructureHost.v1"
            )
        }
        prepareEnvironmentState(for: selectedInfrastructureHost)
        loadEnvironment()
    }

    private func prepareEnvironmentState(for host: ManagedHost?) {
        loadedTargets.remove(.environment)
        lastLoadedAt.removeValue(forKey: .environment)
        activeLoads.remove(.environment)
        latestLoadTokens.removeValue(forKey: .environment)
        visiblePayloads.removeValue(forKey: .environment)
        loadErrors.removeValue(forKey: .environment)
        environmentSyncError = nil

        guard let host,
              let cached = snapshotCache.load(
                  ServerEnvironment.self,
                  target: .environment,
                  hostID: host.id
              ) else {
            environmentState = .idle
            updateSyncState()
            return
        }

        environmentState = .loaded(cached.value)
        visiblePayloads[.environment] = cached.payload
        loadedTargets.insert(.environment)
        lastLoadedAt[.environment] = cached.updatedAt
        updateSyncState()
    }

    func ensurePromptsLoaded() {
        ensureLoaded(.prompts) {
            loadGlobalPrompts()
        }
    }

    func ensureHooksLoaded() {
        ensureLoaded(.hooks) {
            loadHooks()
        }
    }

    func ensurePluginsLoaded() {
        ensureLoaded(.plugins) {
            loadPlugins(force: false)
        }
    }

    func ensureMCPsLoaded() {
        ensureLoaded(.mcps) {
            loadMCPs(force: false)
            if !selectedHost.isRemote {
                startMCPConfigWatchersIfNeeded()
            }
        }
    }

    func ensureSkillsLoaded() {
        ensureLoaded(.skills) {
            loadSkills()
        }
    }

    func ensureEnvironmentLoaded() {
        guard selectedInfrastructureHost != nil else {
            environmentState = .failed("请先在“服务器”中添加一台远程 Linux 主机")
            return
        }
        ensureLoaded(.environment) {
            loadEnvironment()
        }
    }

    func refreshEnvironment() {
        loadEnvironment(force: true)
    }

    func syncStaleData() {
        syncAgentData()
        if selectedInfrastructureHost != nil {
            loadEnvironment()
        }
    }

    func refreshAgentData() {
        syncAgentData(force: true)
    }

    private func syncAgentData(force: Bool = false) {
        loadGlobalPrompts(force: force)
        loadHooks(force: force)
        loadPlugins(force: force)
        loadMCPs(force: force)
        loadSkills(force: force)
        if !selectedHost.isRemote {
            startMCPConfigWatchersIfNeeded()
        }
    }

    private func ensureLoaded(_ target: LoadTarget, load: () -> Void) {
        guard shouldLoad(target) else { return }
        load()
    }

    private func shouldLoad(_ target: LoadTarget, force: Bool = false) -> Bool {
        if activeLoads.contains(target) {
            return false
        }

        if force {
            return true
        }

        if loadedTargets.contains(target) {
            guard let refreshInterval = target.refreshInterval,
                  let lastLoadedAt = lastLoadedAt[target],
                  Date().timeIntervalSince(lastLoadedAt) >= refreshInterval else {
                return false
            }
        }

        return true
    }

    private func scheduleLoad<T: Codable & Sendable>(
        _ target: LoadTarget,
        hostID: String,
        force: Bool = false,
        qos: DispatchQoS.QoSClass = .userInitiated,
        loader: @escaping @Sendable () throws -> T,
        assignTo assignment: LoadAssignment<T>
    ) {
        guard shouldLoad(target, force: force) else { return }

        let token = UUID()
        latestLoadTokens[target] = token
        activeLoads.insert(target)
        loadErrors.removeValue(forKey: target)
        updateSyncState()
        let cache = snapshotCache

        DispatchQueue.global(qos: qos).async {
            let result: Result<T, Error> = Result { try loader() }
            let loadedAt = Date()
            let payload: Data?
            switch result {
            case .success(let value):
                payload = cache.encode(value)
            case .failure:
                payload = nil
            }
            if let payload {
                cache.save(
                    payload: payload,
                    target: target.cacheTarget,
                    hostID: hostID,
                    updatedAt: loadedAt
                )
            }

            DispatchQueue.main.async { [weak self] in
                guard let self,
                      self.latestLoadTokens[target] == token else {
                    return
                }

                self.activeLoads.remove(target)
                switch result {
                case .success(let value):
                    if payload != self.visiblePayloads[target] {
                        self[keyPath: assignment.keyPath] = value
                        self.visiblePayloads[target] = payload
                    }
                    self.lastLoadedAt[target] = loadedAt
                    self.loadedTargets.insert(target)
                    self.loadErrors.removeValue(forKey: target)
                    self.updateLastAgentSyncAt()
                case .failure(let error):
                    self.loadErrors[target] = error.localizedDescription
                }
                self.updateSyncState()
            }
        }
    }

    private func updateSyncState() {
        isMCPsLoading = activeLoads.contains(.mcps)
        isPluginsLoading = activeLoads.contains(.plugins)
        isHooksLoading = activeLoads.contains(.hooks)
        isSkillsLoading = activeLoads.contains(.skills)
        isAgentSyncing = !activeLoads.isDisjoint(
            with: LoadTarget.agentTargets
        )
        isEnvironmentRefreshing = activeLoads.contains(.environment)

        let agentTargetOrder: [LoadTarget] = [
            .skills,
            .mcps,
            .plugins,
            .hooks,
            .prompts
        ]
        agentSyncError = agentTargetOrder.compactMap {
            loadErrors[$0]
        }.first
        environmentSyncError = loadErrors[.environment]
    }

    private func updateLastAgentSyncAt() {
        lastAgentSyncAt = LoadTarget.agentTargets.compactMap {
            lastLoadedAt[$0]
        }.max()
    }

    func persistPromptsSnapshot() {
        persistSnapshot(
            prompts,
            target: .prompts,
            hostID: selectedHost.id
        )
    }

    func persistMCPsSnapshot() {
        persistSnapshot(
            realMCPs,
            target: .mcps,
            hostID: selectedHost.id
        )
    }

    func persistSkillsSnapshot() {
        persistSnapshot(
            realSkills,
            target: .skills,
            hostID: selectedHost.id
        )
    }

    private func persistSnapshot<Value: Codable>(
        _ value: Value,
        target: LoadTarget,
        hostID: String
    ) {
        guard let payload = snapshotCache.encode(value) else { return }
        let updatedAt = Date()
        snapshotCache.save(
            payload: payload,
            target: target.cacheTarget,
            hostID: hostID,
            updatedAt: updatedAt
        )
        visiblePayloads[target] = payload
        loadedTargets.insert(target)
        lastLoadedAt[target] = updatedAt
        if LoadTarget.agentTargets.contains(target) {
            updateLastAgentSyncAt()
        }
    }

    private func startMCPConfigWatchersIfNeeded() {
        guard !hasStartedMCPConfigWatchers else { return }
        setupMCPConfigWatchers()
        hasStartedMCPConfigWatchers = true
    }

    deinit {
        mcpReloadTimer?.invalidate()
        mcpReloadTimer = nil
        for w in mcpConfigWatchers { w.cancel() }
        mcpConfigWatchers.removeAll()
    }

    private func debounceReloadMCPs() {
        mcpReloadTimer?.invalidate()
        mcpReloadTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.loadMCPs(force: true)
                // Rebuild watchers in case the file was atomically replaced (common editor behavior).
                self.setupMCPConfigWatchers()
                self.hasStartedMCPConfigWatchers = true
            }
        }
    }

    private func setupMCPConfigWatchers() {
        // Cancel old watchers if re-initialized
        for w in mcpConfigWatchers { w.cancel() }
        mcpConfigWatchers.removeAll()

        let homeDir = NSHomeDirectory()
        let paths: [String] = [
            homeDir + "/.codex/config.toml",
            homeDir + "/.claude.json",
            homeDir + "/.trae/traecli.toml"
        ]

        for path in paths {
            guard FileManager.default.fileExists(atPath: path) else { continue }
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let src = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .delete, .rename, .attrib],
                queue: .main
            )
            src.setEventHandler { [weak self] in
                self?.debounceReloadMCPs()
            }
            src.setCancelHandler {
                close(fd)
            }
            src.resume()
            mcpConfigWatchers.append(src)
        }
    }

    private func mcpToolsCacheKey(for mcp: MCPData) -> String {
        // Keep key stable and sufficiently unique across platforms/scopes.
        let scope = mcp.scope ?? ""
        let target = mcp.url ?? mcp.command ?? ""
        let args = (mcp.args ?? []).joined(separator: " ")
        return "\(mcp.hostID)|\(mcp.platform)|\(scope)|\(mcp.name)|\(target)|\(args)"
    }

    private func loadMCPToolsCache() {
        guard let data = UserDefaults.standard.data(forKey: mcpToolsCacheDefaultsKey) else {
            mcpToolsCache = [:]
            return
        }
        if let obj = try? JSONDecoder().decode([String: [MCPToolCacheItem]].self, from: data) {
            mcpToolsCache = obj
        } else {
            mcpToolsCache = [:]
        }
    }

    private func persistMCPToolsCache() {
        guard let data = try? JSONEncoder().encode(mcpToolsCache) else { return }
        UserDefaults.standard.set(data, forKey: mcpToolsCacheDefaultsKey)
    }

    func getCachedTools(for mcp: MCPData) -> [MCPTool] {
        let key = mcpToolsCacheKey(for: mcp)
        let items = mcpToolsCache[key] ?? []
        return items.map { MCPTool(name: $0.name, description: $0.description) }
    }

    func setCachedTools(for mcp: MCPData, tools: [MCPTool]) {
        let key = mcpToolsCacheKey(for: mcp)
        mcpToolsCache[key] = tools.map { MCPToolCacheItem(name: $0.name, description: $0.description) }
        persistMCPToolsCache()
    }
    
    private func loadGlobalPrompts(force: Bool = false) {
        let host = selectedHost
        let localRepository = configRepository
        let remoteRepository = host.isRemote
            ? try? remoteAgentRepository(for: host)
            : nil
        scheduleLoad(
            .prompts,
            hostID: host.id,
            force: force,
            loader: {
                if host.isRemote {
                    guard let remoteRepository else {
                        throw RemoteAgentRepository.RemoteAgentError
                            .missingHostAlias
                    }
                    return try remoteRepository.loadPrompts()
                }
                return localRepository.loadPrompts()
            },
            assignTo: .init(\.prompts)
        )
    }

    private func binding<Item: Identifiable>(
        for item: Item,
        in keyPath: ReferenceWritableKeyPath<Store, [Item]>
    ) -> Binding<Item> where Item.ID: Equatable {
        Binding(
            get: {
                self[keyPath: keyPath].first(where: { $0.id == item.id }) ?? item
            },
            set: { newValue in
                guard let index = self[keyPath: keyPath]
                    .firstIndex(where: { $0.id == item.id }) else {
                    return
                }
                self[keyPath: keyPath][index] = newValue
            }
        )
    }

    func promptBinding(for prompt: PromptData) -> Binding<PromptData> {
        binding(for: prompt, in: \.prompts)
    }

    func hookBinding(for hook: HookData) -> Binding<HookData> {
        binding(for: hook, in: \.realHooks)
    }

    private func loadHooks(force: Bool = false) {
        let host = selectedHost
        let localRepository = configRepository
        let remoteRepository = host.isRemote
            ? try? remoteAgentRepository(for: host)
            : nil
        scheduleLoad(
            .hooks,
            hostID: host.id,
            force: force,
            loader: {
                if host.isRemote {
                    guard let remoteRepository else {
                        throw RemoteAgentRepository.RemoteAgentError
                            .missingHostAlias
                    }
                    return try remoteRepository.loadHooks()
                }
                return localRepository.loadHooks()
            },
            assignTo: .init(\.realHooks)
        )
    }
    
    func loadPlugins(force: Bool = true) {
        let host = selectedHost
        let localRepository = configRepository
        let remoteRepository = host.isRemote
            ? try? remoteAgentRepository(for: host)
            : nil
        scheduleLoad(
            .plugins,
            hostID: host.id,
            force: force,
            loader: {
                if host.isRemote {
                    guard let remoteRepository else {
                        throw RemoteAgentRepository.RemoteAgentError
                            .missingHostAlias
                    }
                    return try remoteRepository.loadPlugins()
                }
                return localRepository.loadPlugins()
            },
            assignTo: .init(\.realPlugins)
        )
    }

    func loadMCPs(force: Bool = true) {
        let host = selectedHost
        let localRepository = mcpRepository
        let remoteRepository = host.isRemote
            ? try? remoteAgentRepository(for: host)
            : nil
        scheduleLoad(
            .mcps,
            hostID: host.id,
            force: force,
            loader: {
                if host.isRemote {
                    guard let remoteRepository else {
                        throw RemoteAgentRepository.RemoteAgentError
                            .missingHostAlias
                    }
                    return try remoteRepository.loadMCPs()
                }
                return localRepository.loadMCPs()
            },
            assignTo: .init(\.realMCPs)
        )
    }

    func loadSkills(force: Bool = false) {
        let host = selectedHost
        let localRepository = skillRepository
        let remoteRepository = host.isRemote
            ? try? remoteAgentRepository(for: host)
            : nil
        scheduleLoad(
            .skills,
            hostID: host.id,
            force: force,
            loader: {
                if host.isRemote {
                    guard let remoteRepository else {
                        throw RemoteAgentRepository.RemoteAgentError
                            .missingHostAlias
                    }
                    return try remoteRepository.loadSkills()
                }
                return localRepository.loadSkills()
            },
            assignTo: .init(\.realSkills)
        )
    }

    private func loadEnvironment(force: Bool = false) {
        guard let host = selectedInfrastructureHost else {
            environmentState = .failed("请先在“服务器”中添加一台远程 Linux 主机")
            return
        }
        guard shouldLoad(.environment, force: force) else { return }

        let repository = environmentRepository
        let token = UUID()
        latestLoadTokens[.environment] = token
        activeLoads.insert(.environment)
        loadErrors.removeValue(forKey: .environment)
        if case .loaded = environmentState {
            // Keep cached content visible while revalidating.
        } else {
            environmentState = .loading
        }
        updateSyncState()
        let cache = snapshotCache

        DispatchQueue.global(qos: .userInitiated).async {
            let result: Result<ServerEnvironment, Error> = Result {
                try repository.load(for: host)
            }
            let loadedAt = Date()
            let payload: Data?
            switch result {
            case .success(let value):
                payload = cache.encode(value)
            case .failure:
                payload = nil
            }
            if let payload {
                cache.save(
                    payload: payload,
                    target: .environment,
                    hostID: host.id,
                    updatedAt: loadedAt
                )
            }

            DispatchQueue.main.async { [weak self] in
                guard let self,
                      self.latestLoadTokens[.environment] == token else {
                    return
                }

                self.activeLoads.remove(.environment)
                switch result {
                case .success(let environment):
                    if payload != self.visiblePayloads[.environment] {
                        self.environmentState = .loaded(environment)
                        self.visiblePayloads[.environment] = payload
                    }
                    self.loadedTargets.insert(.environment)
                    self.lastLoadedAt[.environment] = loadedAt
                    self.loadErrors.removeValue(forKey: .environment)
                case .failure(let error):
                    self.loadErrors[.environment] = error.localizedDescription
                    if case .loaded = self.environmentState {
                        break
                    }
                    self.environmentState = .failed(error.localizedDescription)
                }
                self.updateSyncState()
            }
        }
    }
}
