import Darwin
import Foundation

struct CommandExecutionResult: Sendable {
    let output: String
    let status: Int32
    let timedOut: Bool

    var succeeded: Bool {
        status == 0 && !timedOut
    }
}

struct RemoteFileSnapshot: Sendable {
    let content: String
    let revision: String
}

enum CommandExecutionError: LocalizedError {
    case executableUnavailable(String)
    case launchFailed(String)
    case timedOut
    case failed(Int32, String)
    case invalidHostAlias
    case invalidUTF8
    case writeConflict

    var errorDescription: String? {
        switch self {
        case .executableUnavailable(let path):
            return "找不到可执行文件：\(path)"
        case .launchFailed(let message):
            return "命令启动失败：\(message)"
        case .timedOut:
            return "操作超时"
        case .failed(let status, let output):
            return "命令执行失败（\(status)）：\(output)"
        case .invalidHostAlias:
            return "SSH Host 别名无效"
        case .invalidUTF8:
            return "远程输出不是有效的 UTF-8"
        case .writeConflict:
            return "远程文件已被其他进程修改，请刷新后重试"
        }
    }
}

enum SystemProcess {
    private final class OutputCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var standardOutput = Data()
        private var standardError = Data()

        func setStandardOutput(_ data: Data) {
            lock.withLock {
                standardOutput = data
            }
        }

        func setStandardError(_ data: Data) {
            lock.withLock {
                standardError = data
            }
        }

        func values() -> (standardOutput: Data, standardError: Data) {
            lock.withLock {
                (standardOutput, standardError)
            }
        }
    }

    private final class TimeoutState: @unchecked Sendable {
        private let lock = NSLock()
        private var timedOut = false

        func markTimedOut() {
            lock.withLock {
                timedOut = true
            }
        }

        var value: Bool {
            lock.withLock { timedOut }
        }
    }

    static func run(
        executablePath: String,
        arguments: [String],
        input: Data? = nil,
        environment: [String: String]? = nil,
        timeout: TimeInterval = 20
    ) -> CommandExecutionResult {
        guard FileManager.default.isExecutableFile(atPath: executablePath) else {
            return CommandExecutionResult(
                output: "executable unavailable: \(executablePath)",
                status: 127,
                timedOut: false
            )
        }

        let process = Process()
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        let inputPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.environment = environment
        process.standardOutput = outputPipe
        process.standardError = errorPipe
        if input != nil {
            process.standardInput = inputPipe
        }

        do {
            try process.run()
        } catch {
            return CommandExecutionResult(
                output: error.localizedDescription,
                status: 126,
                timedOut: false
            )
        }

        if let input {
            try? inputPipe.fileHandleForWriting.write(contentsOf: input)
            try? inputPipe.fileHandleForWriting.close()
        }

        let collector = OutputCollector()
        let readGroup = DispatchGroup()
        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            collector.setStandardOutput(
                outputPipe.fileHandleForReading.readDataToEndOfFile()
            )
            readGroup.leave()
        }
        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            collector.setStandardError(
                errorPipe.fileHandleForReading.readDataToEndOfFile()
            )
            readGroup.leave()
        }

        let timeoutState = TimeoutState()
        let timeoutWork = DispatchWorkItem {
            guard process.isRunning else { return }
            timeoutState.markTimedOut()
            process.terminate()
            DispatchQueue.global(qos: .utility).asyncAfter(
                deadline: .now() + 1
            ) {
                guard process.isRunning else { return }
                kill(process.processIdentifier, SIGKILL)
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(
            deadline: .now() + timeout,
            execute: timeoutWork
        )

        process.waitUntilExit()
        timeoutWork.cancel()
        readGroup.wait()

        let values = collector.values()
        let standardOutput = String(data: values.standardOutput, encoding: .utf8) ?? ""
        let standardError = String(data: values.standardError, encoding: .utf8) ?? ""
        let output = process.terminationStatus == 0
            ? (standardOutput.isEmpty ? standardError : standardOutput)
            : [standardError, standardOutput]
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
        return CommandExecutionResult(
            output: output,
            status: process.terminationStatus,
            timedOut: timeoutState.value
        )
    }
}

struct SSHTransport: Sendable {
    let alias: String

    static let effectivePathBootstrap = """
    export PATH="$HOME/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"
    login_shell="${SHELL:-}"
    if [[ ! -x "$login_shell" ]]; then
      login_shell="$(getent passwd "$(id -un)" 2>/dev/null | cut -d: -f7)"
    fi
    if [[ -x "$login_shell" ]]; then
      shell_path="$(
        "$login_shell" -lic 'printf "__SERVAL_PATH__%s\\n" "$PATH"' 2>/dev/null |
          sed -n 's/^__SERVAL_PATH__//p' |
          tail -n1
      )"
      [[ -n "$shell_path" ]] && export PATH="$shell_path"
    fi
    """

    init(alias: String) throws {
        guard Self.isValidAlias(alias) else {
            throw CommandExecutionError.invalidHostAlias
        }
        self.alias = alias
    }

    static func resolvedConfiguration(for alias: String) -> [String: String] {
        guard isValidAlias(alias) else { return [:] }
        let result = SystemProcess.run(
            executablePath: "/usr/bin/ssh",
            arguments: ["-G", "--", alias],
            timeout: 4
        )
        guard result.succeeded else { return [:] }

        return result.output.components(separatedBy: .newlines).reduce(into: [:]) {
            result, line in
            let parts = line.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard parts.count == 2 else { return }
            result[String(parts[0]).lowercased()] = String(parts[1])
        }
    }

    func runBash(_ script: String, timeout: TimeInterval = 20) throws -> String {
        let result = SystemProcess.run(
            executablePath: "/usr/bin/ssh",
            arguments: [
                "-o", "BatchMode=yes",
                "-o", "ConnectTimeout=8",
                "--",
                alias,
                "bash", "-s"
            ],
            input: Data(script.utf8),
            timeout: timeout
        )
        if result.timedOut {
            throw CommandExecutionError.timedOut
        }
        guard result.succeeded else {
            throw CommandExecutionError.failed(
                result.status,
                result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        return result.output
    }

    func runExecutable(
        _ executable: String,
        arguments: [String],
        timeout: TimeInterval = 25
    ) throws -> String {
        guard executable.range(
            of: "^[A-Za-z0-9._+-]+$",
            options: .regularExpression
        ) != nil else {
            throw CommandExecutionError.launchFailed("可执行文件名无效")
        }

        let command = ([executable] + arguments)
            .map(Self.shellQuote)
            .joined(separator: " ")
        return try runBash(
            """
            set -euo pipefail
            \(Self.effectivePathBootstrap)
            command -v \(Self.shellQuote(executable)) >/dev/null
            exec \(command)
            """,
            timeout: timeout
        )
    }

    func probeLinux() throws -> String {
        let output = try runBash(
            """
            set -euo pipefail
            home="$(readlink -f -- "$HOME")"
            printf '%s\\n' "$(uname -s)"
            printf '%s\\n' "$(printf '%s' "$home" | base64 -w0)"
            printf '%s\\n' "$(hostname)"
            """,
            timeout: 12
        )
        return output
    }

    func readTextFile(at path: String) throws -> String {
        try readTextFileSnapshot(at: path).content
    }

    func readTextFileSnapshot(at path: String) throws -> RemoteFileSnapshot {
        let output = try runBash(
            """
            set -euo pipefail
            path=\(Self.shellQuote(path))
            [[ -f "$path" ]] || exit 44
            snapshot="$(mktemp)"
            cleanup() { rm -f -- "$snapshot"; }
            trap cleanup EXIT
            cp -- "$path" "$snapshot"
            sha256sum -- "$snapshot" | awk '{printf "%s\\t", $1}'
            base64 -w0 -- "$snapshot"
            printf '\\n'
            """,
            timeout: 15
        )
        let fields = output
            .trimmingCharacters(in: .newlines)
            .split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
        guard fields.count == 2,
              fields[0].count == 64,
              let data = Data(base64Encoded: String(fields[1])),
        let text = String(data: data, encoding: .utf8) else {
            throw CommandExecutionError.invalidUTF8
        }
        return RemoteFileSnapshot(
            content: text,
            revision: String(fields[0])
        )
    }

    func writeTextFileAtomically(
        at path: String,
        content: String,
        expectedRevision: String?,
        expectedFileExists: Bool? = nil
    ) throws -> String {
        let payload = Data(content.utf8).base64EncodedString()
        let expected = expectedRevision ?? ""
        let expectation = expectedFileExists.map { $0 ? "present" : "absent" }
            ?? "unchecked"
        let output: String
        do {
            output = try runBash(
                """
                set -euo pipefail
                path=\(Self.shellQuote(path))
                expected=\(Self.shellQuote(expected))
                expectation=\(Self.shellQuote(expectation))
                directory="$(dirname -- "$path")"
                mkdir -p -- "$directory"
                if [[ "$expectation" == "present" ]]; then
                  [[ -f "$path" && -n "$expected" ]] || exit 73
                  current="$(sha256sum -- "$path" | awk '{print $1}')"
                  [[ "$current" == "$expected" ]] || exit 73
                elif [[ "$expectation" == "absent" ]]; then
                  [[ ! -e "$path" && ! -L "$path" ]] || exit 73
                elif [[ -n "$expected" ]]; then
                  [[ -f "$path" ]] || exit 73
                  current="$(sha256sum -- "$path" | awk '{print $1}')"
                  [[ "$current" == "$expected" ]] || exit 73
                fi
                temporary="$(mktemp "$directory/.serval.XXXXXX")"
                cleanup() { rm -f -- "$temporary"; }
                trap cleanup EXIT
                printf '%s' \(Self.shellQuote(payload)) | base64 -d > "$temporary"
                if [[ -f "$path" ]]; then
                  chmod --reference="$path" "$temporary" 2>/dev/null || true
                  cp -p -- "$path" "$path.serval-backup-$(date +%Y%m%d%H%M%S)"
                fi
                mv -f -- "$temporary" "$path"
                trap - EXIT
                sha256sum -- "$path" | awk '{print $1}'
                """,
                timeout: 20
            )
        } catch let CommandExecutionError.failed(status, _) where status == 73 {
            throw CommandExecutionError.writeConflict
        }
        return output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    private static func isValidAlias(_ alias: String) -> Bool {
        !alias.isEmpty
            && !alias.hasPrefix("-")
            && alias.count <= 1_024
            && alias.rangeOfCharacter(from: .whitespacesAndNewlines) == nil
            && alias.rangeOfCharacter(from: .controlCharacters) == nil
    }
}
