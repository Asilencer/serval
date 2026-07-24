import Foundation

private final class DiagnosticsWriter: @unchecked Sendable {
    private let lock = NSLock()
    private let formatter = ISO8601DateFormatter()
    private let url = URL(
        fileURLWithPath: "/tmp/\(AppBrand.diagnosticsLogName)"
    )

    func write(_ message: String) {
        lock.withLock {
            let timestamp = formatter.string(from: Date())
            let line = "[\(timestamp)] \(message)\n"
            if !FileManager.default.fileExists(atPath: url.path) {
                _ = FileManager.default.createFile(
                    atPath: url.path,
                    contents: nil
                )
            }
            guard let data = line.data(using: .utf8),
                  let fileHandle = try? FileHandle(forWritingTo: url) else {
                return
            }
            _ = try? fileHandle.seekToEnd()
            try? fileHandle.write(contentsOf: data)
            try? fileHandle.close()
        }
    }
}

private let diagnosticsWriter = DiagnosticsWriter()

func diagLog(_ message: String) {
    NSLog("[Serval] %@", message)
    diagnosticsWriter.write(message)
}
