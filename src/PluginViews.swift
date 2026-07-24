import SwiftUI

@MainActor
struct PluginsGridView: View {
    @ObservedObject var store: Store

    private var groupedPlugins: [String: [PluginData]] {
        Dictionary(grouping: store.realPlugins, by: { $0.platform })
    }

    var body: some View {
        if store.isPluginsLoading && store.realPlugins.isEmpty {
            ConfigurationLoadingView(message: "正在读取插件有效配置…")
        } else if store.realPlugins.isEmpty {
            VStack(spacing: 20) {
                ZStack {
                    Circle()
                        .fill(Color.teal.opacity(0.1))
                        .frame(width: 80, height: 80)

                    Image(systemName: "puzzlepiece.extension")
                        .font(.system(size: 32, weight: .light))
                        .foregroundColor(.teal.opacity(0.7))
                }
                .symbolEffect(.pulse, options: .repeating, isActive: true)

                VStack(spacing: 8) {
                    Text("未发现已安装的插件")
                        .font(AgentTypography.sectionTitle)
                        .foregroundColor(.primary)

                    Text("插件可以扩展 Agent 的能力范围")
                        .font(AgentTypography.body)
                        .foregroundColor(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 400)
        } else {
            VStack(spacing: 24) {
                ForEach(Array(groupedPlugins.keys.sorted()), id: \.self) { platform in
                    PluginCategoryCardView(
                        platform: platform,
                        plugins: groupedPlugins[platform] ?? []
                    )
                }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
        }
    }
}

struct PluginCategoryCardView: View {
    let platform: String
    let plugins: [PluginData]
    @State private var isHovering = false
    @State private var isExpanded = false

    private func triggerHapticFeedback() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
    }

    var body: some View {
        VStack(spacing: 0) {
            PlatformSectionHeader(
                title: platform,
                logoName: platform,
                countText: "\(plugins.count) 个插件 · \(enabledCount) 已启用",
                countTint: .teal,
                detailText: sourceText,
                isExpanded: isExpanded
            ) {
                triggerHapticFeedback()
                withAnimation(.easeInOut(duration: 0.2)) {
                    isExpanded.toggle()
                }
            }

            if isExpanded {
                Divider()
                    .opacity(0.5)

                VStack(spacing: 0) {
                    ForEach(Array(plugins.enumerated()), id: \.element.id) { index, plugin in
                        PluginItemRow(plugin: plugin)

                        if index < plugins.count - 1 {
                            Divider()
                                .opacity(0.3)
                        }
                    }
                }
                .padding(.bottom, 8)
            }
        }
        .categoryCardChrome(.plugins, isHovering: $isHovering)
    }

    private var sourcePath: String {
        switch AgentPlatform.resolve(platform) {
        case .claude?:
            return "~/.claude/plugins/installed_plugins.json"
        case .codex?:
            return "codex plugin list --json"
        case .traex?:
            return "traecli plugin list"
        default:
            return plugins.first?.installPath ?? "~"
        }
    }

    private var sourceText: String {
        "来源: \(sourcePath.replacingOccurrences(of: NSHomeDirectory(), with: "~"))"
    }

    private var enabledCount: Int {
        plugins.filter(\.isEnabled).count
    }
}

struct PluginItemRow: View {
    let plugin: PluginData
    @State private var isItemHovering = false

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "puzzlepiece.extension")
                .font(.system(size: 14))
                .foregroundColor(.secondary)
                .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(plugin.name)
                        .font(AgentTypography.itemTitle)
                        .foregroundColor(.primary)
                        .lineLimit(1)

                    if !plugin.version.isEmpty {
                        Text("v\(plugin.version)")
                            .font(AgentTypography.code)
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.05))
                            .cornerRadius(4)
                    }

                    if plugin.isGitRepo || plugin.platform == "Codex" || plugin.platform == "TraeX" {
                        HStack(spacing: 2) {
                            if plugin.platform == "Codex" || plugin.platform == "Claude" {
                                Image(systemName: "arrow.down.circle")
                                Text("Marketplace")
                            } else if plugin.platform == "TraeX" {
                                Text("TraeX")
                            } else {
                                Image(systemName: "arrow.branch")
                                Text("Git")
                            }
                        }
                        .font(AgentTypography.badge)
                        .foregroundColor(.accentColor)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.1))
                        .cornerRadius(4)
                    }

                    Text(plugin.isEnabled ? "已启用" : "已禁用")
                        .font(AgentTypography.badge)
                        .foregroundColor(plugin.isEnabled ? .green : .secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            (plugin.isEnabled ? Color.green : Color.secondary).opacity(0.1)
                        )
                        .cornerRadius(4)
                }

                HStack(spacing: 12) {
                    Text("作者: \(plugin.author)")
                    Text("•")
                        .font(AgentTypography.font(size: 8))
                    Text(plugin.installPath.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .font(AgentTypography.code)
                }
                .font(AgentTypography.metadata)
                .foregroundColor(.secondary)
            }

            Spacer()
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 16)
        .background(isItemHovering ? Color.primary.opacity(0.03) : Color.clear)
        .contentShape(Rectangle())
        .onHover { hovering in
            isItemHovering = hovering
            if hovering {
                NSCursor.pointingHand.push()
            } else {
                NSCursor.pop()
            }
        }
    }
}
