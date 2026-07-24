import Foundation
@preconcurrency import Dispatch
import Darwin

struct MCPTool: Identifiable, Hashable, Sendable {
    let id = UUID()
    let name: String
    let description: String?
}

enum MCPProbeStatus: Equatable {
    case idle
    case running
    case ok(String)
    case failed(String)
}

enum MCPClientError: LocalizedError, Sendable {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let s):
            return s
        }
    }
}

// Minimal MCP stdio client for connectivity check and tools/list.
// Notes:
// - URL-based MCP transports vary (streamable HTTP / SSE). We only do reachability for URL.
// - stdio support follows the MCP framing: "Content-Length: N\r\n\r\n{json}".
enum MCPClient {
    private enum Framing {
        case header
        case line
    }

    // Prevent the app from crashing when writing to a closed pipe (e.g. CLI exits immediately).
    // Without this, writes to stdin can raise SIGPIPE.
    private static let ignoreSIGPIPEOnce: Void = {
        _ = signal(SIGPIPE, SIG_IGN)
    }()

    private static func ensureSIGPIPEIgnored() {
        _ = ignoreSIGPIPEOnce
    }

    private final class StdioJSONRPCReader: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        private var allData = Data()
        private let semaphore = DispatchSemaphore(value: 0)
        private let stdout: FileHandle

        init(stdout: FileHandle) {
            self.stdout = stdout
            stdout.readabilityHandler = { [weak self] fh in
                let chunk = fh.availableData
                if chunk.isEmpty { return }
                guard let self else { return }
                self.lock.lock()
                self.data.append(chunk)
                self.allData.append(chunk)
                self.lock.unlock()
                self.semaphore.signal()
            }
        }

        deinit {
            stdout.readabilityHandler = nil
        }

        private func rawPrefixLocked(limit: Int = 32_768) -> String {
            String(data: allData.prefix(limit), encoding: .utf8) ?? ""
        }

        func readNext(
            timeoutSeconds: Double,
            stopWhenRawHasSignal: Bool = true
        ) -> (message: ([String: Any], Framing)?, raw: String) {
            var result: ([String: Any], Framing)? = nil
            let deadline = Date().addingTimeInterval(timeoutSeconds)

            while Date() < deadline {
                _ = semaphore.wait(timeout: .now() + 0.05)
                lock.lock()
                if let msg = extractHeaderMessage(from: &data),
                   let obj = (try? JSONSerialization.jsonObject(with: msg)) as? [String: Any] {
                    result = (obj, .header)
                    let raw = rawPrefixLocked()
                    lock.unlock()
                    return (result, raw)
                }
                if let msg = extractHeaderMessageLF(from: &data),
                   let obj = (try? JSONSerialization.jsonObject(with: msg)) as? [String: Any] {
                    result = (obj, .header)
                    let raw = rawPrefixLocked()
                    lock.unlock()
                    return (result, raw)
                }
                if let line = extractLineJSON(from: &data) {
                    if !line.isEmpty,
                       let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] {
                        result = (obj, .line)
                        let raw = rawPrefixLocked()
                        lock.unlock()
                        return (result, raw)
                    }
                }

                if stopWhenRawHasSignal {
                    let raw = rawPrefixLocked()
                    if raw.contains("401 Unauthorized") ||
                        raw.contains("Failed to generate JWT") {
                        lock.unlock()
                        return (nil, raw)
                    }
                }

                _ = rawPrefixLocked()
                lock.unlock()
            }

            lock.lock()
            let raw = rawPrefixLocked()
            lock.unlock()
            return (nil, raw)
        }
    }

    private static func makeProcess(
        command: String,
        args: [String]?,
        env: [String: String]?,
        cwd: String?
    ) -> (Process, FileHandle, FileHandle) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: command)
        p.arguments = args ?? []
        p.currentDirectoryURL = workingDirectoryURL(cwd)
        var e = ProcessInfo.processInfo.environment
        if let env {
            for (k, v) in env {
                e[k] = v
            }
        }
        p.environment = e

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        p.standardInput = stdinPipe
        p.standardOutput = stdoutPipe
        p.standardError = stdoutPipe
        return (p, stdinPipe.fileHandleForWriting, stdoutPipe.fileHandleForReading)
    }

    private static func which(_ cmd: String) -> String? {
        if cmd.hasPrefix("/") { return cmd }
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for dir in path.split(separator: ":") {
            let p = String(dir) + "/" + cmd
            if FileManager.default.isExecutableFile(atPath: p) {
                return p
            }
        }
        return nil
    }

    private static func workingDirectoryURL(_ cwd: String?) -> URL? {
        guard let cwd, !cwd.isEmpty else { return nil }
        let path = NSString(string: cwd).expandingTildeInPath
        if path.hasPrefix("/") {
            return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        }
        return URL(
            fileURLWithPath: FileManager.default.currentDirectoryPath,
            isDirectory: true
        )
        .appendingPathComponent(path, isDirectory: true)
        .standardizedFileURL
    }

    private static func resolveExecutable(_ command: String, cwd: String?) -> String? {
        let command = NSString(string: command).expandingTildeInPath
        if command.hasPrefix("/") { return command }
        if !command.contains("/") { return which(command) }

        let baseURL = workingDirectoryURL(cwd) ?? URL(
            fileURLWithPath: FileManager.default.currentDirectoryPath,
            isDirectory: true
        )
        return baseURL.appendingPathComponent(command).standardizedFileURL.path
    }

    private static func sendJSONRPC(
        _ obj: [String: Any],
        to stdin: FileHandle
    ) throws {
        let data = try JSONSerialization.data(withJSONObject: obj)
        let header = "Content-Length: \(data.count)\r\n\r\n"
        var framed = Data(header.utf8)
        framed.append(data)
        try stdin.write(contentsOf: framed)
    }

    private static func sendJSONRPCLine(
        _ obj: [String: Any],
        to stdin: FileHandle
    ) throws {
        let data = try JSONSerialization.data(withJSONObject: obj)
        var framed = Data()
        framed.append(data)
        framed.append(Data("\n".utf8))
        try stdin.write(contentsOf: framed)
    }

    private static func extractHeaderMessage(from buffer: inout Data) -> Data? {
        guard let headerRange = buffer.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let headerData = buffer.subdata(in: buffer.startIndex..<headerRange.lowerBound)
        guard let headerStr = String(data: headerData, encoding: .utf8) else { return nil }
        var contentLength: Int?
        for line in headerStr.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.lowercased().hasPrefix("content-length:") {
                let v = t
                    .dropFirst("content-length:".count)
                    .trimmingCharacters(in: .whitespaces)
                contentLength = Int(v)
                break
            }
        }
        guard let len = contentLength else { return nil }
        let bodyStart = headerRange.upperBound
        let bodyEnd = bodyStart + len
        guard buffer.count >= bodyEnd else { return nil }
        let body = buffer.subdata(in: bodyStart..<bodyEnd)
        buffer.removeSubrange(buffer.startIndex..<bodyEnd)
        return body
    }

    private static func extractHeaderMessageLF(from buffer: inout Data) -> Data? {
        guard let headerRange = buffer.range(of: Data("\n\n".utf8)) else { return nil }
        let headerData = buffer.subdata(in: buffer.startIndex..<headerRange.lowerBound)
        guard let headerStr = String(data: headerData, encoding: .utf8) else { return nil }
        var contentLength: Int?
        for line in headerStr.split(separator: "\n") {
            let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.lowercased().hasPrefix("content-length:") {
                let v = t
                    .dropFirst("content-length:".count)
                    .trimmingCharacters(in: .whitespaces)
                contentLength = Int(v)
                break
            }
        }
        guard let len = contentLength else { return nil }
        let bodyStart = headerRange.upperBound
        let bodyEnd = bodyStart + len
        guard buffer.count >= bodyEnd else { return nil }
        let body = buffer.subdata(in: bodyStart..<bodyEnd)
        buffer.removeSubrange(buffer.startIndex..<bodyEnd)
        return body
    }

    private static func extractLineJSON(from buffer: inout Data) -> Data? {
        guard let nl = buffer.firstIndex(of: 0x0A) else { return nil }
        let line = buffer.subdata(in: buffer.startIndex..<nl)
        buffer.removeSubrange(buffer.startIndex...nl)
        let trimmed = String(data: line, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.hasPrefix("{") {
            return Data(trimmed.utf8)
        }
        return Data()
    }

    // NOTE: StdioJSONRPCReader replaces the old per-call readabilityHandler approach.
    // The old approach could drop unread bytes when multiple JSON-RPC messages arrived in one chunk.

    private static func formatInterestingOutput(_ raw: String) -> String {
        let lines = raw
            .replacingOccurrences(of: "\r", with: "")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)
        if lines.isEmpty { return "" }
        return lines.prefix(12).joined(separator: "\n")
    }

    private static func parseToolsFromJSONRPC(
        _ obj: [String: Any],
        expectingId: Int
    ) -> Result<[MCPTool], MCPClientError>? {
        if let e = obj["error"] as? [String: Any],
           let msg = e["message"] as? String {
            return .failure(.message("tools/list 失败: \(msg)"))
        }
        if let id = obj["id"] as? Int, id != expectingId {
            return nil
        }
        guard let result = obj["result"] as? [String: Any],
              let tools = result["tools"] as? [[String: Any]] else {
            return .failure(.message("tools/list 返回格式不符合预期"))
        }
        let parsed: [MCPTool] = tools.compactMap { item in
            guard let name = item["name"] as? String else { return nil }
            var desc = item["description"] as? String
            if desc == nil || desc?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true {
                if let schema = item["inputSchema"] as? [String: Any] {
                    desc = (schema["description"] as? String) ?? (schema["title"] as? String)
                }
            }
            return MCPTool(name: name, description: desc)
        }
        return .success(parsed)
    }

    // Streamable HTTP / SSE MCP endpoint (e.g. https://developers.openai.com/mcp)
    // We issue a single tools/list request and parse either JSON or a single SSE message event.
    static func listToolsHTTP(url: String) async -> Result<[MCPTool], MCPClientError> {
        guard let u = URL(string: url) else { return .failure(.message("URL 不合法")) }

        let reqObj: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "tools/list",
            "params": [:]
        ]

        let body: Data
        do {
            body = try JSONSerialization.data(withJSONObject: reqObj)
        } catch {
            return .failure(.message("tools/list 请求序列化失败: \(error.localizedDescription)"))
        }

        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.httpBody = body
        req.timeoutInterval = 12
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")

        do {
            let (bytes, resp) = try await URLSession.shared.bytes(for: req)
            if let http = resp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return .failure(.message("HTTP \(http.statusCode)"))
            }

            let mime = (resp.mimeType ?? "").lowercased()

            if mime.contains("application/json") {
                var data = Data()
                for try await b in bytes {
                    data.append(b)
                    if data.count > 2_000_000 { break }
                }
                guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                    let hint = formatInterestingOutput(String(data: data, encoding: .utf8) ?? "")
                    let message = hint.isEmpty
                        ? "tools/list 返回无法解析"
                        : "tools/list 返回无法解析\n\nstdout:\n\(hint)"
                    return .failure(
                        .message(message)
                    )
                }
                return parseToolsFromJSONRPC(obj, expectingId: 1)
                    ?? .failure(.message("tools/list 返回格式不符合预期"))
            }

            if mime.contains("text/event-stream") {
                var lineData = Data()
                var dataLines: [String] = []

                for try await b in bytes {
                    if b == 0x0A {
                        let line = (String(data: lineData, encoding: .utf8) ?? "")
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        lineData.removeAll(keepingCapacity: true)

                        if line.isEmpty {
                            if !dataLines.isEmpty {
                                let payload = dataLines.joined(separator: "\n")
                                dataLines.removeAll(keepingCapacity: true)
                                if let jsonData = payload.data(using: .utf8),
                                   let obj = (try? JSONSerialization.jsonObject(with: jsonData)) as? [String: Any],
                                   let parsed = parseToolsFromJSONRPC(obj, expectingId: 1) {
                                    return parsed
                                }
                            }
                            continue
                        }

                        if line.hasPrefix("data:") {
                            let v = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                            dataLines.append(String(v))
                        }
                        continue
                    }
                    lineData.append(b)
                    if lineData.count > 64_000 {
                        lineData.removeAll(keepingCapacity: true)
                    }
                }

                return .failure(.message("tools/list 无响应"))
            }

            var data = Data()
            for try await b in bytes {
                data.append(b)
                if data.count > 64_000 { break }
            }
            let hint = formatInterestingOutput(String(data: data, encoding: .utf8) ?? "")
            let message = hint.isEmpty
                ? "tools/list 无响应"
                : "tools/list 无响应\n\nstdout:\n\(hint)"
            return .failure(.message(message))
        } catch {
            return .failure(.message(error.localizedDescription))
        }
    }

    private static func tryInitialize(
        _ framing: Framing,
        stdin: FileHandle,
        stdout: FileHandle
    ) -> Result<Void, MCPClientError> {
        let reader = StdioJSONRPCReader(stdout: stdout)
        let initObj: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "initialize",
            "params": [
                "protocolVersion": "2024-11-05",
                "capabilities": [:],
                "clientInfo": ["name": AppBrand.displayName, "version": "1.0"]
            ]
        ]

        do {
            if framing == .header {
                try sendJSONRPC(initObj, to: stdin)
            } else {
                try sendJSONRPCLine(initObj, to: stdin)
            }
        } catch {
            return .failure(.message("写入初始化请求失败: \(error.localizedDescription)"))
        }

        let rr = reader.readNext(timeoutSeconds: 6.0)
        guard let (resp, _) = rr.message else {
            if rr.raw.contains("401 Unauthorized") {
                return .failure(.message("MCP 进程返回 401 Unauthorized"))
            }
            if rr.raw.contains("Failed to generate JWT") {
                return .failure(.message("MCP 进程获取 JWT 失败"))
            }
            let hint = formatInterestingOutput(rr.raw)
            if !hint.isEmpty {
                return .failure(.message("初始化无响应\n\nstdout:\n\(hint)"))
            }
            return .failure(.message("初始化无响应"))
        }
        if let r = resp["result"] as? [String: Any],
           let isError = r["isError"] as? Bool,
           isError {
            if let content = r["content"] as? [[String: Any]],
               let first = content.first,
               let text = first["text"] as? String {
                return .failure(.message("初始化失败: \(text)"))
            }
            return .failure(.message("初始化失败"))
        }
        if let e = resp["error"] as? [String: Any],
           let msg = e["message"] as? String {
            return .failure(.message("初始化失败: \(msg)"))
        }
        return .success(())
    }

    private static func argsWithCommonMCPSubcommandFallback(_ args: [String]?) -> [String] {
        let a = args ?? []
        if a.contains("mcp") { return a }
        return a + ["mcp"]
    }

    private static func looksLikeInstallerOutput(_ raw: String) -> Bool {
        let s = raw.lowercased()
        return s.contains("downloading") ||
            s.contains("install") ||
            s.contains("running installed tool") ||
            s.contains("downloading and installing")
    }

    static func testReachability(url: String) async -> Result<String, MCPClientError> {
        guard let u = URL(string: url) else { return .failure(.message("URL 不合法")) }
        var req = URLRequest(url: u)
        req.httpMethod = "GET"
        req.timeoutInterval = 3
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse {
                return .success("HTTP \(http.statusCode)")
            }
            return .success("OK")
        } catch {
            return .failure(.message(error.localizedDescription))
        }
    }

    static func testStdio(
        command: String,
        args: [String]?,
        env: [String: String]?,
        cwd: String? = nil
    ) async -> Result<String, MCPClientError> {
        ensureSIGPIPEIgnored()
        guard let exe = resolveExecutable(command, cwd: cwd) else {
            return .failure(.message("找不到可执行文件: \(command)"))
        }
        if !FileManager.default.isExecutableFile(atPath: exe) {
            return .failure(.message("不可执行: \(exe)"))
        }

        func run(_ framing: Framing, using runArgs: [String]) -> Result<String, MCPClientError> {
            let (p, stdin, stdout) = makeProcess(
                command: exe,
                args: runArgs,
                env: env,
                cwd: cwd
            )
            do {
                try p.run()
            } catch {
                return .failure(.message("启动失败: \(error.localizedDescription)"))
            }
            diagLog(
                "mcp test start exe=\(exe) args=\(runArgs.joined(separator: " ")) "
                    + "framing=\(framing == .header ? "header" : "line") "
                    + "pid=\(p.processIdentifier)"
            )

            let reader = StdioJSONRPCReader(stdout: stdout)
            let initObj: [String: Any] = [
                "jsonrpc": "2.0",
                "id": 1,
                "method": "initialize",
                "params": [
                    "protocolVersion": "2024-11-05",
                    "capabilities": [:],
                    "clientInfo": ["name": AppBrand.displayName, "version": "1.0"]
                ]
            ]
            do {
                if framing == .header {
                    try sendJSONRPC(initObj, to: stdin)
                } else {
                    try sendJSONRPCLine(initObj, to: stdin)
                }
            } catch {
                p.terminate()
                return .failure(.message("写入初始化请求失败: \(error.localizedDescription)"))
            }

            var deadline = Date().addingTimeInterval(6.0)
            var rawCombined = ""
            while Date() < deadline {
                let remaining = max(0.2, min(1.0, deadline.timeIntervalSinceNow))
                let rr = reader.readNext(timeoutSeconds: remaining)
                if !rr.raw.isEmpty { rawCombined = rr.raw }
                if looksLikeInstallerOutput(rawCombined) {
                    deadline = max(deadline, Date().addingTimeInterval(20.0))
                }
                if let (resp, _) = rr.message {
                    if let e = resp["error"] as? [String: Any],
                       let msg = e["message"] as? String {
                        p.terminate()
                        return .failure(.message("初始化失败: \(msg)"))
                    }
                    do {
                        let initialized: [String: Any] = [
                            "jsonrpc": "2.0",
                            "method": "notifications/initialized",
                            "params": [:]
                        ]
                        if framing == .header {
                            try sendJSONRPC(initialized, to: stdin)
                        } else {
                            try sendJSONRPCLine(initialized, to: stdin)
                        }
                    } catch {
                    }
                    p.terminate()
                    return .success("初始化 OK")
                }
            }

            p.terminate()
            let hint = formatInterestingOutput(rawCombined)
            if !hint.isEmpty {
                return .failure(.message("初始化无响应\n\nstdout:\n\(hint)"))
            }
            return .failure(.message("初始化无响应"))
        }

        let baseArgs = args ?? []
        let candidates: [[String]] = [
            baseArgs,
            argsWithCommonMCPSubcommandFallback(args)
        ].reduce(into: [[String]]()) { acc, item in
            if !acc.contains(item) { acc.append(item) }
        }

        var errors: [String] = []
        for runArgs in candidates {
            for framing in [Framing.header, Framing.line] {
                let r = run(framing, using: runArgs)
                switch r {
                case .success:
                    return r
                case .failure(let e):
                    errors.append(
                        "args=\(runArgs.joined(separator: " ")) "
                            + "framing=\(framing == .header ? "header" : "line"): "
                            + e.localizedDescription
                    )
                }
            }
        }

        return .failure(.message(errors.joined(separator: "\n")))
    }

    static func listToolsStdio(
        command: String,
        args: [String]?,
        env: [String: String]?,
        cwd: String? = nil,
        logArguments: Bool = true,
        allowMCPSubcommandFallback: Bool = true
    ) async -> Result<[MCPTool], MCPClientError> {
        ensureSIGPIPEIgnored()
        guard let exe = resolveExecutable(command, cwd: cwd) else {
            return .failure(.message("找不到可执行文件: \(command)"))
        }
        if !FileManager.default.isExecutableFile(atPath: exe) {
            return .failure(.message("不可执行: \(exe)"))
        }

        func displayedArguments(_ values: [String]) -> String {
            logArguments ? values.joined(separator: " ") : "<redacted>"
        }

        func run(
            _ framing: Framing,
            using runArgs: [String]
        ) -> (res: Result<[MCPTool], MCPClientError>, sawJSON: Bool, raw: String) {
            let (p, stdin, stdout) = makeProcess(
                command: exe,
                args: runArgs,
                env: env,
                cwd: cwd
            )
            do {
                try p.run()
            } catch {
                return (.failure(.message("启动失败: \(error.localizedDescription)")), false, "")
            }
            defer { p.terminate() }

            diagLog(
                "mcp tools start exe=\(exe) args=\(displayedArguments(runArgs)) "
                    + "framing=\(framing == .header ? "header" : "line") "
                    + "pid=\(p.processIdentifier)"
            )

            let reader = StdioJSONRPCReader(stdout: stdout)
            var sawJSONRPC = false

            let initObj: [String: Any] = [
                "jsonrpc": "2.0",
                "id": 1,
                "method": "initialize",
                "params": [
                    "protocolVersion": "2024-11-05",
                    "capabilities": [:],
                    "clientInfo": ["name": AppBrand.displayName, "version": "1.0"]
                ]
            ]
            do {
                if framing == .header {
                    try sendJSONRPC(initObj, to: stdin)
                } else {
                    try sendJSONRPCLine(initObj, to: stdin)
                }
            } catch {
                return (
                    .failure(.message("写入初始化请求失败: \(error.localizedDescription)")),
                    sawJSONRPC,
                    ""
                )
            }

            do {
                let initDeadline = Date().addingTimeInterval(2.0)
                var rawCombined = ""
                while Date() < initDeadline {
                    let remaining = max(0.2, min(1.0, initDeadline.timeIntervalSinceNow))
                    let rr = reader.readNext(timeoutSeconds: remaining)
                    if !rr.raw.isEmpty { rawCombined = rr.raw }

                    if rawCombined.contains("401 Unauthorized") {
                        return (
                            .failure(.message("MCP 进程返回 401 Unauthorized")),
                            sawJSONRPC,
                            rawCombined
                        )
                    }
                    if rawCombined.contains("Failed to generate JWT") {
                        return (
                            .failure(.message("MCP 进程获取 JWT 失败")),
                            sawJSONRPC,
                            rawCombined
                        )
                    }

                    guard let (obj, _) = rr.message else { continue }
                    if (obj["jsonrpc"] as? String) == "2.0" { sawJSONRPC = true }

                    if let e = obj["error"] as? [String: Any],
                       let msg = e["message"] as? String {
                        return (.failure(.message("初始化失败: \(msg)")), sawJSONRPC, rawCombined)
                    }
                    if let id = obj["id"] as? Int, id != 1 {
                        continue
                    }
                    if let r = obj["result"] as? [String: Any],
                       let isError = r["isError"] as? Bool,
                       isError {
                        if let content = r["content"] as? [[String: Any]],
                           let first = content.first,
                           let text = first["text"] as? String {
                            return (.failure(.message("初始化失败: \(text)")), sawJSONRPC, rawCombined)
                        }
                        return (.failure(.message("初始化失败")), sawJSONRPC, rawCombined)
                    }
                    break
                }
            }

            do {
                let initialized: [String: Any] = [
                    "jsonrpc": "2.0",
                    "method": "notifications/initialized",
                    "params": [:]
                ]
                if framing == .header {
                    try sendJSONRPC(initialized, to: stdin)
                } else {
                    try sendJSONRPCLine(initialized, to: stdin)
                }
            } catch {
            }

            do {
                let req: [String: Any] = [
                    "jsonrpc": "2.0",
                    "id": 2,
                    "method": "tools/list",
                    "params": [:]
                ]
                if framing == .header {
                    try sendJSONRPC(req, to: stdin)
                } else {
                    try sendJSONRPCLine(req, to: stdin)
                }
            } catch {
                return (
                    .failure(.message("写入 tools/list 失败: \(error.localizedDescription)")),
                    sawJSONRPC,
                    ""
                )
            }

            var deadline = Date().addingTimeInterval(6.0)
            var rawCombined = ""
            while Date() < deadline {
                let remaining = max(0.2, min(1.0, deadline.timeIntervalSinceNow))
                let rr = reader.readNext(timeoutSeconds: remaining)
                if !rr.raw.isEmpty { rawCombined = rr.raw }

                if looksLikeInstallerOutput(rawCombined) {
                    deadline = max(deadline, Date().addingTimeInterval(20.0))
                }

                if rawCombined.contains("401 Unauthorized") {
                    return (
                        .failure(.message("MCP 进程返回 401 Unauthorized")),
                        sawJSONRPC,
                        rawCombined
                    )
                }
                if rawCombined.contains("Failed to generate JWT") {
                    return (
                        .failure(.message("MCP 进程获取 JWT 失败")),
                        sawJSONRPC,
                        rawCombined
                    )
                }

                guard let (obj, _) = rr.message else { continue }
                if (obj["jsonrpc"] as? String) == "2.0" { sawJSONRPC = true }
                if let parsed = parseToolsFromJSONRPC(obj, expectingId: 2) {
                    return (parsed, sawJSONRPC, rawCombined)
                }
            }

            let hint = formatInterestingOutput(rawCombined)
            if !hint.isEmpty {
                return (.failure(.message("tools/list 无响应\n\nstdout:\n\(hint)")), sawJSONRPC, rawCombined)
            }
            return (.failure(.message("tools/list 无响应")), sawJSONRPC, rawCombined)
        }

        let baseArgs = args ?? []
        let retryArgs = allowMCPSubcommandFallback
            ? argsWithCommonMCPSubcommandFallback(args)
            : baseArgs

        func hasUsefulDescriptions(_ tools: [MCPTool]) -> Bool {
            tools.contains { t in
                if let d = t.description?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !d.isEmpty {
                    return true
                }
                return false
            }
        }

        var bestTools: [MCPTool]? = nil
        var errors: [String] = []
        var sawAnyJSONRPC = false

        if baseArgs.isEmpty {
            for framing in [Framing.header, Framing.line] {
                let r = run(framing, using: retryArgs)
                sawAnyJSONRPC = sawAnyJSONRPC || r.sawJSON
                switch r.res {
                case .success:
                    if case .success(let tools) = r.res {
                        if hasUsefulDescriptions(tools) { return r.res }
                        if bestTools == nil { bestTools = tools }
                        continue
                    }
                case .failure(let e):
                    errors.append(
                        "args=\(displayedArguments(retryArgs)) "
                            + "framing=\(framing == .header ? "header" : "line"): "
                            + e.localizedDescription
                    )
                }
            }

            for framing in [Framing.header, Framing.line] {
                let r = run(framing, using: baseArgs)
                sawAnyJSONRPC = sawAnyJSONRPC || r.sawJSON
                switch r.res {
                case .success:
                    if case .success(let tools) = r.res {
                        if hasUsefulDescriptions(tools) { return r.res }
                        if bestTools == nil { bestTools = tools }
                        continue
                    }
                case .failure(let e):
                    errors.append(
                        "args=\(displayedArguments(baseArgs)) "
                            + "framing=\(framing == .header ? "header" : "line"): "
                            + e.localizedDescription
                    )
                }
            }
        } else {
            for framing in [Framing.header, Framing.line] {
                let r = run(framing, using: baseArgs)
                sawAnyJSONRPC = sawAnyJSONRPC || r.sawJSON
                switch r.res {
                case .success:
                    if case .success(let tools) = r.res {
                        if hasUsefulDescriptions(tools) { return r.res }
                        if bestTools == nil { bestTools = tools }
                        continue
                    }
                case .failure(let e):
                    errors.append(
                        "args=\(displayedArguments(baseArgs)) "
                            + "framing=\(framing == .header ? "header" : "line"): "
                            + e.localizedDescription
                    )
                }
            }

            if !sawAnyJSONRPC, retryArgs != baseArgs {
                for framing in [Framing.header, Framing.line] {
                    let r = run(framing, using: retryArgs)
                    switch r.res {
                    case .success:
                        if case .success(let tools) = r.res {
                            if hasUsefulDescriptions(tools) { return r.res }
                            if bestTools == nil { bestTools = tools }
                            continue
                        }
                    case .failure(let e):
                        errors.append(
                            "args=\(displayedArguments(retryArgs)) "
                                + "framing=\(framing == .header ? "header" : "line"): "
                                + e.localizedDescription
                        )
                    }
                }
            }
        }

        if let bestTools {
            return .success(bestTools)
        }
        return .failure(.message(errors.joined(separator: "\n")))
    }
}
