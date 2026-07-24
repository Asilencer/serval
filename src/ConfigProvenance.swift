import SwiftUI
import AppKit

enum ConfigProvenanceTone {
    case active
    case inactive
    case info

    var color: Color {
        switch self {
        case .active:
            return .green
        case .inactive:
            return .secondary
        case .info:
            return .blue
        }
    }

    var symbolName: String {
        switch self {
        case .active:
            return "checkmark.circle.fill"
        case .inactive:
            return "minus.circle.fill"
        case .info:
            return "info.circle.fill"
        }
    }
}

struct ConfigProvenanceDetail: Identifiable {
    let label: String
    let value: String
    let tone: ConfigProvenanceTone?

    var id: String {
        "\(label)|\(value)"
    }
}

struct ConfigProvenance {
    let title: String
    let stateLabel: String
    let tone: ConfigProvenanceTone
    let summary: String
    let sourcePath: String
    let modifiedAt: Date?
    let details: [ConfigProvenanceDetail]
    let openPath: String?
}

extension ConfigProvenance {
    static func mcp(_ mcp: MCPData) -> ConfigProvenance {
        let isRemote = mcp.hostID != ManagedHost.local.id
        let sourcePath = isRemote ? mcp.sourcePath : expandedPath(mcp.sourcePath)
        let transport = switch mcp.transport {
        case "streamable_http": "Streamable HTTP"
        case "sse": "SSE"
        case let value?: value
        case nil: mcp.url == nil ? "stdio" : "HTTP"
        }
        let scope = mcp.scope.map(abbreviatedPath) ?? "用户级"
        let stateBasis: String

        switch AgentPlatform.resolve(mcp.platform) {
        case .claude?:
            stateBasis = "projects 作用域中的 enabled/disabled MCP 列表"
        case .codex?:
            stateBasis = mcp.sourcePath.contains("mcp list")
                ? "codex mcp list 的有效配置"
                : "mcp_servers.\(mcp.name) 的 enabled/disabled 字段"
        case .traex?:
            stateBasis = mcp.sourcePath.contains("mcp list")
                ? "traecli mcp list 的有效配置"
                : "mcp_servers 中该服务的 disabled 字段"
        default:
            stateBasis = "平台配置中的启用状态"
        }

        return ConfigProvenance(
            title: mcp.name,
            stateLabel: mcp.isEnabled ? "已启用" : "已停用",
            tone: mcp.isEnabled ? .active : .inactive,
            summary: mcp.isEnabled
                ? "该服务当前允许由 \(mcp.platform) 加载。"
                : "该服务仍保留配置，但当前不会由 \(mcp.platform) 加载。",
            sourcePath: sourcePath,
            modifiedAt: isRemote ? nil : modificationDate(at: sourcePath),
            details: [
                ConfigProvenanceDetail(
                    label: "主机",
                    value: isRemote ? mcp.hostID.replacingOccurrences(of: "ssh:", with: "") : "本机",
                    tone: .info
                ),
                ConfigProvenanceDetail(label: "平台", value: mcp.platform, tone: .info),
                ConfigProvenanceDetail(label: "作用域", value: scope, tone: nil),
                ConfigProvenanceDetail(label: "传输方式", value: transport, tone: nil),
                ConfigProvenanceDetail(label: "状态依据", value: stateBasis, tone: nil)
            ],
            openPath: isRemote ? nil : existingFile(at: sourcePath)
        )
    }

    private static func modificationDate(at path: String) -> Date? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        return attributes?[.modificationDate] as? Date
    }

    private static func expandedPath(_ path: String) -> String {
        NSString(string: path).expandingTildeInPath
    }

    private static func existingFile(at path: String) -> String? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory),
              !isDirectory.boolValue else {
            return nil
        }
        return path
    }

    private static func abbreviatedPath(_ path: String) -> String {
        path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }
}

struct ProvenanceButton<Label: View>: View {
    let title: String
    let makeProvenance: () -> ConfigProvenance
    let label: Label

    @State private var isPresented = false
    @State private var provenanceSnapshot: ConfigProvenance?

    init(
        title: String,
        provenance: @escaping () -> ConfigProvenance,
        @ViewBuilder label: () -> Label
    ) {
        self.title = title
        self.makeProvenance = provenance
        self.label = label()
    }

    var body: some View {
        Button {
            provenanceSnapshot = makeProvenance()
            isPresented = true
        } label: {
            label
        }
        .buttonStyle(.plain)
        .help("查看状态来源")
        .accessibilityLabel("查看 \(title) 的状态来源")
        .popover(isPresented: $isPresented, arrowEdge: .top) {
            if let provenanceSnapshot {
                ConfigProvenancePopover(provenance: provenanceSnapshot)
            }
        }
    }
}

private struct ConfigProvenancePopover: View {
    let provenance: ConfigProvenance

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: provenance.tone.symbolName)
                    .foregroundColor(provenance.tone.color)
                    .font(.system(size: 16, weight: .semibold))
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 4) {
                    Text(provenance.title)
                        .font(AgentTypography.itemTitle)
                        .lineLimit(1)

                    Text(provenance.stateLabel)
                        .font(AgentTypography.font(size: 11, weight: .semibold))
                        .foregroundColor(provenance.tone.color)
                }

                Spacer(minLength: 0)
            }

            Text(provenance.summary)
                .font(AgentTypography.metadata)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                ForEach(provenance.details) { detail in
                    HStack(alignment: .top, spacing: 12) {
                        Text(detail.label)
                            .font(AgentTypography.font(size: 11, weight: .medium))
                            .foregroundColor(.secondary)
                            .frame(width: 68, alignment: .leading)

                        HStack(alignment: .top, spacing: 5) {
                            if let tone = detail.tone {
                                Image(systemName: tone.symbolName)
                                    .font(.system(size: 10))
                                    .foregroundColor(tone.color)
                                    .padding(.top, 2)
                            }

                            Text(detail.value)
                                .font(AgentTypography.font(size: 11))
                                .foregroundColor(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                    }
                }

                HStack(alignment: .top, spacing: 12) {
                    Text("来源")
                        .font(AgentTypography.font(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                        .frame(width: 68, alignment: .leading)

                    Text(abbreviatedPath(provenance.sourcePath))
                        .font(AgentTypography.font(size: 10))
                        .foregroundColor(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }

                if let modifiedAt = provenance.modifiedAt {
                    HStack(spacing: 12) {
                        Text("最后修改")
                            .font(AgentTypography.font(size: 11, weight: .medium))
                            .foregroundColor(.secondary)
                            .frame(width: 68, alignment: .leading)

                        Text(modifiedAt.formatted(date: .abbreviated, time: .shortened))
                            .font(AgentTypography.font(size: 11))
                            .foregroundColor(.primary)
                    }
                }
            }

            if let openPath = provenance.openPath {
                Divider()

                HStack(spacing: 10) {
                    Button {
                        NSWorkspace.shared.open(URL(fileURLWithPath: openPath))
                    } label: {
                        Label("打开源文件", systemImage: "square.and.pencil")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
        }
        .padding(18)
        .frame(width: 390)
    }

    private func abbreviatedPath(_ path: String) -> String {
        path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }
}
