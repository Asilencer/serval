import SwiftUI

struct HooksGridView: View {
    @ObservedObject var store: Store

    var body: some View {
        let groupedHooks = Dictionary(grouping: store.realHooks, by: { $0.platform })
        let sortedPlatforms = groupedHooks.keys.sorted()

        if store.isHooksLoading && store.realHooks.isEmpty {
            ConfigurationLoadingView(message: "正在读取生命周期钩子…")
        } else if store.realHooks.isEmpty {
            VStack(spacing: 20) {
                ZStack {
                    Circle()
                        .fill(Color.orange.opacity(0.1))
                        .frame(width: 80, height: 80)

                    Image(systemName: "link")
                        .font(.system(size: 32, weight: .light))
                        .foregroundColor(.orange.opacity(0.7))
                }
                .symbolEffect(.pulse, options: .repeating, isActive: true)

                VStack(spacing: 8) {
                    Text("未发现已配置的生命周期钩子")
                        .font(AgentTypography.sectionTitle)
                        .foregroundColor(.primary)

                    Text("钩子可以在特定事件触发时执行自定义操作")
                        .font(AgentTypography.body)
                        .foregroundColor(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 400)
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
        } else {
            VStack(spacing: 24) {
                ForEach(sortedPlatforms, id: \.self) { platform in
                    HookCategoryCardView(
                        platform: platform,
                        hooks: groupedHooks[platform] ?? [],
                        store: store
                    )
                }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
        }
    }
}

struct HookCategoryCardView: View {
    let platform: String
    let hooks: [HookData]
    @ObservedObject var store: Store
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
                countText: "\(hooks.count) 个事件",
                countTint: .orange,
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

                if hooks.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "link.badge.plus")
                            .font(.system(size: 24))
                            .foregroundColor(.secondary.opacity(0.5))
                        Text("当前未配置任何生命周期事件")
                            .font(AgentTypography.body)
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                } else {
                    VStack(spacing: 0) {
                        let groupedByEvent = Dictionary(grouping: hooks, by: { $0.eventName })
                        let sortedEvents = groupedByEvent.keys.sorted()

                        ForEach(Array(sortedEvents.enumerated()), id: \.element) { index, eventName in
                            HookEventGroupView(
                                eventName: eventName,
                                eventHooks: groupedByEvent[eventName] ?? [],
                                store: store
                            )

                            if index < sortedEvents.count - 1 {
                                Divider()
                                    .opacity(0.3)
                            }
                        }
                    }
                    .padding(.bottom, 8)
                }
            }
        }
        .categoryCardChrome(.hooks, isHovering: $isHovering)
    }

    private var sourcePath: String {
        if let firstHook = hooks.first {
            return firstHook.filePath
        }

        switch AgentPlatform.resolve(platform) {
        case .claude?:
            return "~/.claude/settings.json"
        case .codex?:
            return "~/.codex/hooks.json"
        default:
            return "~/.codex/hooks.json"
        }
    }

    private var sourceText: String {
        let homePath = FileManager.default.homeDirectoryForCurrentUser.path
        return "来源: \(sourcePath.replacingOccurrences(of: homePath, with: "~"))"
    }
}

struct HookEventGroupView: View {
    let eventName: String
    let eventHooks: [HookData]
    @ObservedObject var store: Store
    @State private var isExpanded = false
    @State private var isHovering = false

    private func triggerHapticFeedback() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Image(systemName: "link")
                    .font(.system(size: 14))
                    .foregroundColor(eventHooks.contains(where: { $0.command != nil }) ? .green : .secondary)
                    .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(eventName)
                            .font(AgentTypography.itemTitle)
                            .foregroundColor(.blue)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.blue.opacity(0.1))
                            .cornerRadius(6)
                            .lineLimit(1)
                    }

                    let activeHooksCount = eventHooks.filter { $0.command != nil }.count
                    if activeHooksCount > 0 {
                        Text("\(activeHooksCount) 个活跃配置")
                            .font(AgentTypography.badge)
                            .foregroundColor(.secondary)
                    } else {
                        Text("未配置")
                            .font(AgentTypography.badge)
                            .foregroundColor(.secondary.opacity(0.6))
                    }
                }

                Spacer()

                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .foregroundColor(.secondary.opacity(0.5))
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.leading, 8)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 16)
            .background(isHovering ? Color.primary.opacity(0.03) : Color.clear)
            .contentShape(Rectangle())
            .onHover { hovering in
                isHovering = hovering
                if hovering {
                    NSCursor.pointingHand.push()
                } else {
                    NSCursor.pop()
                }
            }
            .onTapGesture {
                triggerHapticFeedback()
                withAnimation(.easeInOut(duration: 0.2)) {
                    isExpanded.toggle()
                }
            }

            if isExpanded {
                VStack(spacing: 16) {
                    if eventHooks.allSatisfy({ $0.command == nil }) {
                        HStack {
                            Image(systemName: "info.circle")
                                .foregroundColor(.secondary.opacity(0.5))
                            Text("当前生命周期没有绑定任何操作")
                                .font(AgentTypography.body)
                                .foregroundColor(.secondary)
                            Spacer()
                        }
                        .padding(.vertical, 8)
                        .padding(.horizontal, 16)
                    } else {
                        ForEach(eventHooks.filter { $0.command != nil }) { hook in
                            HookEditorView(hook: store.hookBinding(for: hook))
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
        }
    }
}

struct HookEditorView: View {
    @Binding var hook: HookData

    var body: some View {
        HStack(spacing: 12) {
            if let matcher = hook.matcher {
                HStack(spacing: 6) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .foregroundColor(.blue)
                    Text("匹配: \(matcher)")
                        .font(AgentTypography.metadata)
                        .foregroundColor(.primary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.blue.opacity(0.1))
                .cornerRadius(6)
                .fixedSize(horizontal: true, vertical: false)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "globe")
                        .foregroundColor(.secondary)
                    Text("无条件")
                        .font(AgentTypography.metadata)
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.secondary.opacity(0.1))
                .cornerRadius(6)
                .fixedSize(horizontal: true, vertical: false)
            }

            Text(hook.command ?? "未配置命令")
                .font(AgentTypography.body)
                .foregroundColor(hook.command != nil ? .primary : .secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color(nsColor: .textBackgroundColor))
                .cornerRadius(4)
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(Color.primary.opacity(0.1), lineWidth: 1)
                )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.03))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.primary.opacity(0.05), lineWidth: 1)
        )
    }
}
