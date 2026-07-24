import Foundation

enum LocalAgentCLI {
    struct Output {
        let data: Data
        let text: String
    }

    static func run(_ executableName: String, arguments: [String]) -> Output? {
        guard let executableURL = resolveExecutable(named: executableName) else { return nil }

        let result = SystemProcess.run(
            executablePath: executableURL.path,
            arguments: arguments,
            environment: commandEnvironment(),
            timeout: 20
        )
        guard result.succeeded else { return nil }
        return Output(data: Data(result.output.utf8), text: result.output)
    }

    static func resolveExecutable(named name: String) -> URL? {
        let home = NSHomeDirectory()
        let candidates = [
            home + "/.local/bin/" + name,
            "/opt/homebrew/bin/" + name,
            "/usr/local/bin/" + name,
            "/usr/bin/" + name,
            name == "codex" ? "/Applications/ChatGPT.app/Contents/Resources/codex" : ""
        ]

        return candidates
            .filter { !$0.isEmpty }
            .map(URL.init(fileURLWithPath:))
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private static func commandEnvironment() -> [String: String] {
        var environment = ProcessInfo.processInfo.environment
        let home = NSHomeDirectory()
        environment["PATH"] = [
            home + "/.local/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ].joined(separator: ":")
        return environment
    }
}
