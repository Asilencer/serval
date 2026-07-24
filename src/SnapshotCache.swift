import Foundation

enum SnapshotCacheTarget: String, CaseIterable, Sendable {
    case prompts
    case hooks
    case plugins
    case mcps
    case skills
    case environment
}

struct CachedSnapshot<Value> {
    let value: Value
    let payload: Data
    let updatedAt: Date
}

struct SnapshotCache: Sendable {
    private struct Envelope: Codable {
        let schemaVersion: Int
        let hostID: String
        let target: String
        let updatedAt: Date
        let payload: Data
    }

    private let directoryURL: URL

    init() {
        directoryURL = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(
                AppBrand.applicationSupportDirectory,
                isDirectory: true
            )
            .appendingPathComponent("SnapshotCache-v1", isDirectory: true)
    }

    func load<Value: Decodable>(
        _ type: Value.Type,
        target: SnapshotCacheTarget,
        hostID: String
    ) -> CachedSnapshot<Value>? {
        guard let data = try? Data(contentsOf: fileURL(target: target, hostID: hostID)),
              let envelope = try? decoder.decode(Envelope.self, from: data),
              envelope.schemaVersion == 1,
              envelope.hostID == hostID,
              envelope.target == target.rawValue,
              let value = try? decoder.decode(type, from: envelope.payload) else {
            return nil
        }

        return CachedSnapshot(
            value: value,
            payload: envelope.payload,
            updatedAt: envelope.updatedAt
        )
    }

    func encode<Value: Encodable>(_ value: Value) -> Data? {
        try? encoder.encode(value)
    }

    func save(
        payload: Data,
        target: SnapshotCacheTarget,
        hostID: String,
        updatedAt: Date
    ) {
        let envelope = Envelope(
            schemaVersion: 1,
            hostID: hostID,
            target: target.rawValue,
            updatedAt: updatedAt,
            payload: payload
        )
        guard let data = try? encoder.encode(envelope) else { return }

        do {
            try FileManager.default.createDirectory(
                at: directoryURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o700],
                ofItemAtPath: directoryURL.path
            )
            let url = fileURL(target: target, hostID: hostID)
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: url.path
            )
        } catch {
            diagLog("snapshot cache write failed: \(error.localizedDescription)")
        }
    }

    private var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    private var decoder: JSONDecoder {
        JSONDecoder()
    }

    private func fileURL(
        target: SnapshotCacheTarget,
        hostID: String
    ) -> URL {
        let encodedHost = Data(hostID.utf8)
            .base64EncodedString()
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "=", with: "")
        return directoryURL.appendingPathComponent(
            "\(encodedHost)--\(target.rawValue).json"
        )
    }
}
