import Foundation

enum ManagedHostKind: String, Codable, Sendable {
    case local
    case ssh
}

struct ManagedHost: Identifiable, Codable, Hashable, Sendable {
    static let local = ManagedHost(
        id: "local",
        displayName: "本机",
        kind: .local,
        sshAlias: nil,
        hostName: "localhost",
        user: NSUserName(),
        port: nil
    )

    let id: String
    let displayName: String
    let kind: ManagedHostKind
    let sshAlias: String?
    let hostName: String
    let user: String?
    let port: Int?

    var isRemote: Bool {
        kind == .ssh
    }

    var endpointDescription: String {
        guard isRemote else { return "当前 Mac" }
        let destination = user.map { "\($0)@\(hostName)" } ?? hostName
        return port.map { "\(destination):\($0)" } ?? destination
    }
}

struct SSHConfigEntry: Identifiable, Hashable, Sendable {
    var id: String { alias }
    let alias: String
    let hostName: String
    let user: String?
    let port: Int?
    let sourcePath: String

    var managedHost: ManagedHost {
        ManagedHost(
            id: "ssh:\(alias)",
            displayName: alias,
            kind: .ssh,
            sshAlias: alias,
            hostName: hostName,
            user: user,
            port: port
        )
    }
}

enum HostConnectionStatus: Equatable, Sendable {
    case unknown
    case checking
    case online
    case offline(String)
    case unsupported(String)

    var label: String {
        switch self {
        case .unknown:
            return "未检测"
        case .checking:
            return "检测中"
        case .online:
            return "在线"
        case .offline:
            return "连接失败"
        case .unsupported:
            return "不支持"
        }
    }
}

enum EnvironmentSnapshotState: Sendable {
    case idle
    case loading
    case loaded(ServerEnvironment)
    case failed(String)
}

struct InstalledToolInfo: Identifiable, Codable, Sendable {
    var id: String { "\(category)|\(name)" }
    let category: String
    let name: String
    let executablePath: String
    let version: String?
}

struct HomeConfigurationInfo: Identifiable, Codable, Sendable {
    var id: String { path }
    let name: String
    let scope: String
    let path: String
    let kind: String
    let size: Int64
    let permissions: String
    let owner: String
    let modifiedAt: Date
}

struct DiskEnvironmentInfo: Identifiable, Codable, Sendable {
    var id: String { mountPoint }
    let filesystem: String
    let mountPoint: String
    let totalBytes: Int64
    let usedBytes: Int64
    let availableBytes: Int64

    var usage: Double {
        guard totalBytes > 0 else { return 0 }
        return Double(usedBytes) / Double(totalBytes)
    }
}

struct NetworkEnvironmentInfo: Identifiable, Codable, Sendable {
    var id: String { "\(interface)|\(address)" }
    let interface: String
    let address: String
}

struct ServerEnvironment: Codable, Sendable {
    let hostID: String
    let hostName: String
    let userName: String
    let homeDirectory: String
    let loginShell: String
    let pathEntries: [String]
    let operatingSystem: String
    let kernel: String
    let architecture: String
    let uptime: String
    let timeZone: String
    let cpuModel: String
    let logicalCPUCount: Int
    let loadAverage: String
    let totalMemoryBytes: Int64
    let availableMemoryBytes: Int64
    let defaultGateway: String?
    let dnsServers: [String]
    let networkInterfaces: [NetworkEnvironmentInfo]
    let disks: [DiskEnvironmentInfo]
    let installedTools: [InstalledToolInfo]
    let homeConfigurations: [HomeConfigurationInfo]
    let collectedAt: Date
}
