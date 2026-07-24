import SwiftUI
import AppKit

// MARK: - Real MCPs Grid View

@MainActor
struct RealMCPsGridView: View {
    @ObservedObject var store: Store

    var groupedMCPs: [String: [MCPData]] {
        Dictionary(grouping: store.realMCPs, by: { $0.platform })
    }

    var body: some View {
        if store.isMCPsLoading && store.realMCPs.isEmpty {
            ConfigurationLoadingView(message: "正在读取 MCP 有效配置…")
        } else if store.realMCPs.isEmpty {
            VStack(spacing: 20) {
                ZStack {
                    Circle()
                        .fill(Color.blue.opacity(0.1))
                        .frame(width: 80, height: 80)

                    Image(systemName: "server.rack")
                        .font(.system(size: 32, weight: .light))
                        .foregroundColor(.blue.opacity(0.7))
                }
                .symbolEffect(.pulse, options: .repeating, isActive: true)

                VStack(spacing: 8) {
                    Text("未发现已配置的 MCP 服务")
                        .font(AgentTypography.sectionTitle)
                        .foregroundColor(.primary)

                    Text("MCP 服务可以为 Agent 提供外部工具调用能力")
                        .font(AgentTypography.body)
                        .foregroundColor(.secondary)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 400)
        } else {
            VStack(spacing: 24) {
                ForEach(Array(groupedMCPs.keys.sorted()), id: \.self) { platform in
                    MCPCategoryCardView(
                        platform: platform,
                        mcps: groupedMCPs[platform] ?? [],
                        store: store
                    )
                }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
        }
    }
}

@MainActor
struct MCPCategoryCardView: View {
    let platform: String
    let mcps: [MCPData]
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
                countText: "\(mcps.count) 个服务",
                countTint: .blue,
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
                    ForEach(Array(mcps.enumerated()), id: \.element.id) { index, mcp in
                        MCPItemRow(mcp: mcp, store: store)

                        if index < mcps.count - 1 {
                            Divider()
                                .opacity(0.3)
                        }
                    }
                }
                .padding(.bottom, 8)
            }
        }
        .categoryCardChrome(.mcp, isHovering: $isHovering)
    }

    private var sourcePath: String {
        mcps.first?.sourcePath ?? "~/.codex/config.toml"
    }

    private var sourceText: String {
        "来源: \(sourcePath.replacingOccurrences(of: NSHomeDirectory(), with: "~"))"
    }
}

@MainActor
struct MCPItemRow: View {
    var mcp: MCPData
    @ObservedObject var store: Store
    @State private var isItemHovering = false
    @State private var isExpanded = false
    @State private var toolsStatus: MCPProbeStatus = .idle
    @State private var tools: [MCPTool] = []

    private enum ToolsFetchSource {
        case toolsButton
        case refreshButton
    }

    @State private var isHoveringTools = false
    @State private var isHoveringProbe = false
    @State private var tempToolsButtonResult: MCPProbeStatus? = nil
    @State private var tempRefreshToolsResult: MCPProbeStatus? = nil
    @State private var isUpdatingEnabled = false

    private func triggerHapticFeedback() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
    }

    private func toggleExpanded() {
        triggerHapticFeedback()
        withAnimation(.easeInOut(duration: 0.2)) {
            isExpanded.toggle()
        }
    }

    private func setTempResult(_ status: MCPProbeStatus?, for source: ToolsFetchSource) {
        switch source {
        case .toolsButton:
            tempToolsButtonResult = status
        case .refreshButton:
            tempRefreshToolsResult = status
        }
    }

    private func clearTempResult(for source: ToolsFetchSource) {
        setTempResult(nil, for: source)
    }

    private func tempResult(for source: ToolsFetchSource) -> MCPProbeStatus? {
        switch source {
        case .toolsButton:
            return tempToolsButtonResult
        case .refreshButton:
            return tempRefreshToolsResult
        }
    }

    private func fetchToolsAndUpdateCache(source: ToolsFetchSource) {
        toolsStatus = .running
        setTempResult(.running, for: source)
        if source == .toolsButton {
            isExpanded = true
        }

        Task(priority: .userInitiated) {
            let res = await store.probeMCPTools(mcp)
            switch res {
            case .success(let list):
                toolsStatus = .ok("共 \(list.count) 个")
                setTempResult(.ok("共 \(list.count) 个"), for: source)
                if source == .toolsButton {
                    tools = list
                }
            case .failure(let err):
                toolsStatus = .failed(err.localizedDescription)
                setTempResult(.failed(err.localizedDescription), for: source)
            }

            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                withAnimation(.easeInOut(duration: 0.3)) {
                    clearTempResult(for: source)
                    if case .running = toolsStatus {
                        toolsStatus = .idle
                    }
                }
            }
        }
    }

    private func setEnabled(_ enabled: Bool) {
        guard !isUpdatingEnabled else { return }
        isUpdatingEnabled = true
        Task {
            defer { isUpdatingEnabled = false }
            do {
                try await store.setMCPEnabled(mcp, enabled: enabled)
            } catch {
                diagLog(
                    "MCP update failed name=\(mcp.name): "
                        + error.localizedDescription
                )
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                ProvenanceButton(
                    title: mcp.name,
                    provenance: { .mcp(mcp) }
                ) {
                    Image(systemName: "server.rack")
                        .font(.system(size: 14))
                        .foregroundColor(mcp.isEnabled ? .blue : .secondary)
                        .frame(width: 32, height: 32)
                        .overlay(alignment: .bottomTrailing) {
                            Circle()
                                .fill(mcp.isEnabled ? Color.green : Color.secondary)
                                .frame(width: 7, height: 7)
                                .overlay(Circle().stroke(Color(nsColor: .controlBackgroundColor), lineWidth: 1.5))
                        }
                }

                Button(action: toggleExpanded) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(mcp.name)
                                .font(AgentTypography.itemTitle)
                                .foregroundColor(.primary)
                                .lineLimit(1)

                            if mcp.url != nil {
                                HStack(spacing: 2) {
                                    Image(systemName: "globe")
                                    Text(mcp.transport == "sse" ? "SSE" : "HTTP")
                                }
                                .font(AgentTypography.badge)
                                .foregroundColor(.orange)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.orange.opacity(0.1))
                                .cornerRadius(4)
                            } else {
                                HStack(spacing: 2) {
                                    Image(systemName: "terminal")
                                    Text("stdio")
                                }
                                .font(AgentTypography.badge)
                                .foregroundColor(.blue)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.blue.opacity(0.1))
                                .cornerRadius(4)
                            }
                        }

                        let cmdText = (mcp.command ?? "") + " " + (mcp.args?.joined(separator: " ") ?? "")
                        Text(cmdText.isEmpty ? (mcp.url ?? "Unknown") : cmdText)
                            .font(AgentTypography.code)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())

                HStack(spacing: 8) {
                    Button {
                        triggerHapticFeedback()
                        isExpanded = true
                        if tools.isEmpty {
                            let cached = store.getCachedTools(for: mcp)
                            if !cached.isEmpty {
                                let hasDesc = cached.contains { t in
                                    if let d = t.description?.trimmingCharacters(in: .whitespacesAndNewlines),
                                       !d.isEmpty {
                                        return true
                                    }
                                    return false
                                }
                                if hasDesc {
                                    tools = cached
                                    toolsStatus = .ok("共 \(cached.count) 个")
                                } else {
                                    fetchToolsAndUpdateCache(source: .toolsButton)
                                }
                            } else {
                                fetchToolsAndUpdateCache(source: .toolsButton)
                            }
                        }
                    } label: {
                        ZStack {
                            if tempResult(for: .toolsButton) == .running {
                                ProgressView().controlSize(.small).scaleEffect(0.6)
                            } else if let temp = tempResult(for: .toolsButton) {
                                if case .ok = temp {
                                    Image(systemName: "checkmark").foregroundColor(.green)
                                } else {
                                    Image(systemName: "xmark").foregroundColor(.red)
                                }
                            } else {
                                Image(systemName: "wrench.and.screwdriver")
                            }
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(isHoveringTools ? .primary : .secondary)
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(
                                    isHoveringTools
                                        ? Color.blue.opacity(0.1)
                                        : Color.primary.opacity(isItemHovering ? 0.06 : 0.03)
                                )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(
                                    isHoveringTools ? Color.blue.opacity(0.3) : Color.clear,
                                    lineWidth: 1
                                )
                        )
                        .scaleEffect(isHoveringTools && toolsStatus != .running ? 1.05 : 1.0)
                        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isHoveringTools)
                        .animation(.easeInOut(duration: 0.2), value: toolsStatus)
                        .animation(.easeInOut(duration: 0.2), value: tempToolsButtonResult)
                    }
                    .buttonStyle(.plain)
                    .help("获取工具列表")
                    .disabled(toolsStatus == .running)
                    .onHover { isHoveringTools = $0 }

                    Button {
                        triggerHapticFeedback()
                        fetchToolsAndUpdateCache(source: .refreshButton)
                    } label: {
                        ZStack {
                            if tempResult(for: .refreshButton) == .running {
                                ProgressView().controlSize(.small).scaleEffect(0.6)
                            } else if let temp = tempResult(for: .refreshButton) {
                                if case .ok = temp {
                                    Image(systemName: "checkmark").foregroundColor(.green)
                                } else {
                                    Image(systemName: "xmark").foregroundColor(.red)
                                }
                            } else {
                                Image(systemName: "arrow.clockwise")
                            }
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(isHoveringProbe ? .primary : .secondary)
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(
                                    isHoveringProbe
                                        ? Color.green.opacity(0.1)
                                        : Color.primary.opacity(isItemHovering ? 0.06 : 0.03)
                                )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(
                                    isHoveringProbe ? Color.green.opacity(0.3) : Color.clear,
                                    lineWidth: 1
                                )
                        )
                        .scaleEffect(isHoveringProbe && toolsStatus != .running ? 1.05 : 1.0)
                        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isHoveringProbe)
                        .animation(.easeInOut(duration: 0.2), value: toolsStatus)
                        .animation(.easeInOut(duration: 0.2), value: tempRefreshToolsResult)
                    }
                    .buttonStyle(.plain)
                    .help("刷新工具列表")
                    .disabled(toolsStatus == .running)
                    .onHover { isHoveringProbe = $0 }
                }

                Toggle(
                    "",
                    isOn: Binding(
                        get: { mcp.isEnabled },
                        set: { enabled in
                            setEnabled(enabled)
                        }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .disabled(isUpdatingEnabled)

                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .foregroundColor(.secondary.opacity(0.5))
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.leading, 8)
                    .contentShape(Rectangle())
                    .onTapGesture { toggleExpanded() }
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 16)
            .background(isItemHovering ? Color.primary.opacity(0.03) : Color.clear)
            .onHover { hovering in
                isItemHovering = hovering
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 12) {
                    if case .failed(let err) = toolsStatus,
                       tempToolsButtonResult == nil,
                       tempRefreshToolsResult == nil {
                        HStack(alignment: .top) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(.red)
                                .padding(.top, 2)
                            Text("工具列表获取失败: \(err)")
                                .font(AgentTypography.metadata)
                                .foregroundColor(.red)
                        }
                        .padding(8)
                        .background(Color.red.opacity(0.05))
                        .cornerRadius(6)
                    }

                    if let command = mcp.command {
                        DetailRowView(label: "Command", value: command)
                        if let args = mcp.args, !args.isEmpty {
                            DetailRowView(label: "Args", value: args.joined(separator: " "))
                        }
                    } else if let url = mcp.url {
                        DetailRowView(label: "URL", value: url)
                    }

                    if let env = mcp.env, !env.isEmpty {
                        HStack(alignment: .top) {
                            Text("Env")
                                .font(AgentTypography.metadata)
                                .foregroundColor(.secondary)
                                .frame(width: 80, alignment: .leading)

                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(Array(env.keys.sorted()), id: \.self) { key in
                                    HStack(alignment: .top) {
                                        Text("\(key)=")
                                            .foregroundColor(.purple)
                                        Text(env[key] ?? "")
                                            .foregroundColor(.primary)
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                            .help("\(key)=\(env[key] ?? "")")
                                    }
                                    .font(AgentTypography.code)
                                }
                            }
                            .padding(8)
                            .background(Color.primary.opacity(0.03))
                            .cornerRadius(6)
                        }
                    }

                    if toolsStatus == .running {
                        Text("工具列表加载中…")
                            .font(AgentTypography.metadata)
                            .foregroundColor(.secondary)
                            .padding(8)
                            .background(Color.primary.opacity(0.03))
                            .cornerRadius(6)
                    } else if !tools.isEmpty {
                        MCPToolsTableView(tools: tools)
                            .padding(8)
                            .background(Color.primary.opacity(0.03))
                            .cornerRadius(6)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
                .padding(.top, 4)
                .onAppear { diagLog("mcp expanded appear name=\(mcp.name)") }
                .onDisappear { diagLog("mcp expanded disappear name=\(mcp.name)") }
            }
        }
    }
}

struct DetailRowView: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .top) {
            Text(label)
                .font(AgentTypography.metadata)
                .foregroundColor(.secondary)
                .frame(width: 80, alignment: .leading)

            Text(value)
                .font(AgentTypography.code)
                .foregroundColor(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(value)

            Spacer()
        }
    }
}

struct MCPToolsTableView: View {
    let tools: [MCPTool]

    private var nameColumnWidth: CGFloat {
        let font = NSFont.monospacedSystemFont(ofSize: 11, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let maxText = tools
            .map { ($0.name as NSString).size(withAttributes: attrs).width }
            .max() ?? 0
        let padded = maxText + 12
        return min(max(80, ceil(padded)), 420)
    }

    private func sanitizedHelp(_ s: String) -> String {
        if s.isEmpty { return "" }
        let oneLine = s
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if oneLine.count <= 600 { return oneLine }
        let idx = oneLine.index(oneLine.startIndex, offsetBy: 600)
        return String(oneLine[..<idx]) + "…"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(tools) { tool in
                HStack(alignment: .top, spacing: 12) {
                    Text(tool.name)
                        .font(AgentTypography.font(size: 12.5, weight: .bold))
                        .foregroundColor(.blue)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.blue.opacity(0.1))
                        .cornerRadius(4)
                        .layoutPriority(1)
                        .frame(width: nameColumnWidth, alignment: .leading)

                    VStack(alignment: .leading) {
                        if let d = tool.description, !d.isEmpty {
                            Text(d)
                                .font(AgentTypography.metadata)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .padding(.top, 2)
                                .help(sanitizedHelp(d))
                        } else {
                            Spacer()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}
