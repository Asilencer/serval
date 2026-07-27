import SwiftUI

enum AgentPlatform: String, CaseIterable, Codable, Sendable {
    case claude = "Claude"
    case codex = "Codex"
    case traex = "TraeX"

    static var skillTogglePlatforms: [AgentPlatform] {
        [.claude, .codex, .traex]
    }

    var displayName: String { rawValue }

    var accentColor: Color {
        switch self {
        case .claude:
            return .orange
        case .codex:
            return .green
        case .traex:
            return .teal
        }
    }

    var logoScale: CGFloat {
        self == .traex ? 0.88 : 1.0
    }

    var logoResourceName: String? {
        switch self {
        case .claude:
            return "claude"
        case .codex:
            return "codex"
        case .traex:
            return nil
        }
    }

    var skillLinkDirectory: String? {
        switch self {
        case .claude:
            return ".claude/skills"
        case .codex:
            return ".codex/skills"
        case .traex:
            return ".trae/skills"
        }
    }

    static func resolve(_ raw: String) -> AgentPlatform? {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let uppercased = normalized.uppercased()
        switch uppercased {
        case "CLAUDE":
            return .claude
        case "CODEX":
            return .codex
        case "TRAE X", "TRAEX":
            return .traex
        default:
            return nil
        }
    }
}
