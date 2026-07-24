import AppKit
import SwiftUI

@MainActor
struct ServalRootView: View {
    @StateObject private var store = Store()

    var body: some View {
        Group {
            if store.isInitialized {
                ContentView(store: store)
            } else {
                OnboardingView(store: store)
            }
        }
        .tint(AppPalette.accent)
        .font(AgentTypography.body)
        .dynamicTypeSize(.xLarge)
    }
}

enum HostPickerScope {
    case agent
    case infrastructure
}

struct ManagedHostPicker: View {
    @ObservedObject var store: Store
    let scope: HostPickerScope

    var body: some View {
        Group {
            if let selectedHost {
                Button {
                    if let nextHost = nextHost(after: selectedHost) {
                        select(nextHost)
                    }
                } label: {
                    pickerLabel(for: selectedHost)
                }
                .buttonStyle(.plain)
                .frame(width: 28, height: 32, alignment: .trailing)
                .help(
                    nextHost(after: selectedHost).map {
                        "切换到 \($0.displayName)"
                    } ?? selectedHost.endpointDescription
                )
            } else {
                unavailableLabel
                    .help("请先在“服务器”中添加远程 Linux 主机")
            }
        }
        .onAppear {
            testSelectedHost()
        }
        .onChange(of: selectedHost?.id) { _, _ in
            testSelectedHost()
        }
    }

    private var hosts: [ManagedHost] {
        switch scope {
        case .agent:
            return store.managedHosts
        case .infrastructure:
            return store.remoteHosts
        }
    }

    private var selectedHost: ManagedHost? {
        switch scope {
        case .agent:
            return store.selectedHost
        case .infrastructure:
            return store.selectedInfrastructureHost
        }
    }

    private func select(_ host: ManagedHost) {
        switch scope {
        case .agent:
            store.selectHost(host.id)
        case .infrastructure:
            store.selectInfrastructureHost(host.id)
        }
    }

    private func nextHost(after selectedHost: ManagedHost) -> ManagedHost? {
        guard hosts.count > 1,
              let selectedIndex = hosts.firstIndex(
                  where: { $0.id == selectedHost.id }
              ) else {
            return nil
        }
        return hosts[(selectedIndex + 1) % hosts.count]
    }

    private func testSelectedHost() {
        guard let selectedHost,
              store.hostStatuses[selectedHost.id] == nil else {
            return
        }
        store.testConnection(to: selectedHost)
    }

    private func pickerLabel(for host: ManagedHost) -> some View {
        Reicon(name: host.isRemote ? "server-square" : "laptop", size: 19)
            .foregroundStyle(host.isRemote ? AppPalette.remote : Color.primary)
            .frame(width: 28, height: 32, alignment: .center)
            .contentShape(Rectangle())
            .accessibilityLabel("当前主机：\(host.displayName)")
    }

    private var unavailableLabel: some View {
        Reicon(name: "server-square", size: 19)
            .foregroundStyle(Color.secondary)
            .frame(width: 28, height: 32, alignment: .center)
            .contentShape(Rectangle())
            .accessibilityLabel("未添加远程主机")
    }
}

struct OnboardingView: View {
    @ObservedObject var store: Store
    @State private var selectedAliases = Set<String>()
    @State private var validationMessages: [String: String] = [:]
    @State private var isValidating = false
    @State private var errorMessage: String?

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
                .ignoresSafeArea()

            VStack(spacing: 24) {
                AppLogo(size: 64)

                VStack(spacing: 7) {
                    Text("连接远程 Linux 主机")
                        .font(AgentTypography.font(size: 28, weight: .bold))
                    Text("从本机 SSH Config 选择需要管理的服务器")
                        .font(AgentTypography.font(size: 15, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 12) {
                        Label(
                            "发现 \(store.sshConfigEntries.count) 个 Host",
                            systemImage: "terminal"
                        )
                        .font(AgentTypography.body)
                        .foregroundStyle(.secondary)

                        Spacer()

                        Button("打开 SSH Config") {
                            let url = FileManager.default.homeDirectoryForCurrentUser
                                .appendingPathComponent(".ssh/config")
                            NSWorkspace.shared.open(url)
                        }
                        .buttonStyle(.plain)
                        .font(AgentTypography.font(size: 14, weight: .semibold))

                        Button {
                            store.refreshSSHConfig()
                        } label: {
                            Label("刷新", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                    }

                    Divider()

                    if store.sshConfigEntries.isEmpty {
                        ContentUnavailableView(
                            "未发现 SSH Host",
                            systemImage: "server.rack",
                            description: Text(
                                "请先在 ~/.ssh/config 中配置明确的 Host 别名；"
                                    + "通配符 Host 不会出现在列表中。"
                            )
                        )
                        .frame(height: 310)
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 10) {
                                ForEach(store.sshConfigEntries) { entry in
                                    sshEntryRow(entry)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .frame(height: 330)
                    }

                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                            .font(AgentTypography.metadata)
                            .foregroundStyle(.red)
                    }

                    HStack(spacing: 16) {
                        Text(
                            "不选择也可先管理本机 Agent；远程环境仅对已添加的服务器开放。"
                        )
                        .font(AgentTypography.metadata)
                        .foregroundStyle(.secondary)

                        Spacer()

                        Button(
                            selectedAliases.isEmpty ? "进入工作台" : "验证并进入"
                        ) {
                            validateAndComplete()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(isValidating)
                    }
                }
                .padding(26)
                .frame(width: 760)
                .appSurface(
                    cornerRadius: 18,
                    tint: AppPalette.accent,
                    elevated: true
                )
            }
            .padding(40)
        }
        .frame(minWidth: 920, minHeight: 700)
    }

    private func sshEntryRow(_ entry: SSHConfigEntry) -> some View {
        let selected = selectedAliases.contains(entry.alias)
        return Button {
            if selected {
                selectedAliases.remove(entry.alias)
                validationMessages.removeValue(forKey: entry.alias)
            } else {
                selectedAliases.insert(entry.alias)
            }
        } label: {
            HStack(spacing: 13) {
                Image(systemName: "server.rack")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(selected ? AppPalette.remote : Color.secondary)
                    .frame(width: 36, height: 36)
                    .background(AppPalette.remote.opacity(selected ? 0.13 : 0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 9))

                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.alias)
                        .font(AgentTypography.sectionTitle)
                        .foregroundStyle(Color.primary)
                    Text(entry.managedHost.endpointDescription)
                        .font(AgentTypography.code)
                        .foregroundStyle(Color.secondary)
                }

                Spacer()

                if let message = validationMessages[entry.alias] {
                    Text(message)
                        .font(AgentTypography.font(size: 13, weight: .semibold))
                        .foregroundStyle(message == "Linux · 已连接" ? AppPalette.remote : .red)
                } else {
                    Text(URL(fileURLWithPath: entry.sourcePath).lastPathComponent)
                        .font(AgentTypography.badge)
                        .foregroundStyle(.tertiary)
                }

                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? AppPalette.remote : Color.secondary)
                    .font(.system(size: 18, weight: .semibold))
            }
            .padding(13)
            .appSurface(
                cornerRadius: 12,
                tint: AppPalette.remote,
                isSelected: selected
            )
        }
        .buttonStyle(.plain)
    }

    private func validateAndComplete() {
        errorMessage = nil
        validationMessages = [:]
        guard !selectedAliases.isEmpty else {
            do {
                try store.completeInitialization(selectedAliases: [])
            } catch {
                errorMessage = error.localizedDescription
            }
            return
        }

        isValidating = true
        let entries = store.sshConfigEntries.filter {
            selectedAliases.contains($0.alias)
        }
        Task {
            var failures: [String] = []
            for entry in entries {
                let result = await Task.detached(priority: .userInitiated) {
                    do {
                        let repository = try RemoteAgentRepository(
                            host: entry.managedHost
                        )
                        try repository.validateLinux()
                        return Result<Void, Error>.success(())
                    } catch {
                        return .failure(error)
                    }
                }.value
                switch result {
                case .success:
                    validationMessages[entry.alias] = "Linux · 已连接"
                case .failure(let error):
                    validationMessages[entry.alias] = error.localizedDescription
                    failures.append(entry.alias)
                }
            }

            isValidating = false
            guard failures.isEmpty else {
                errorMessage = "以下主机未通过 Linux/SSH 校验："
                    + failures.joined(separator: "、")
                return
            }
            do {
                try store.completeInitialization(
                    selectedAliases: Array(selectedAliases)
                )
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

struct ServerManagementView: View {
    @ObservedObject var store: Store
    @State private var errorMessage: String?
    private let tint = AppPalette.accent

    var body: some View {
        let entries = store.sshConfigEntries
        let lastEntryID = entries.last?.id

        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "server.rack")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 30, height: 30)
                    .background(tint.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                Text("SSH 主机")
                    .font(AgentTypography.sectionTitle)

                Text("\(entries.count)")
                    .font(AgentTypography.badge)
                    .foregroundStyle(tint)
                    .padding(.horizontal, 7)
                    .frame(height: 22)
                    .background(tint.opacity(0.08))
                    .clipShape(Capsule())

                Image(systemName: "info.circle")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .help("来源 ~/.ssh/config；启用前执行 Linux 与 SSH 校验")

                Spacer()

                Button {
                    store.refreshSSHConfig()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(tint)
                }
                .buttonStyle(.plain)
                .frame(
                    width: AgentLayout.compactControlWidth,
                    height: AgentLayout.compactControlHeight
                )
                .background(tint.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
                .help("重新读取 SSH Config")
                .accessibilityLabel("重新读取 SSH Config")
                .frame(
                    width: AgentLayout.compactControlGroupWidth,
                    alignment: .trailing
                )
            }
            .padding(
                .trailing,
                AgentLayout.compactControlTrailingPadding
            )

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .font(AgentTypography.metadata)
            }

            if entries.isEmpty {
                ContentUnavailableView(
                    "没有可管理的 SSH Host",
                    systemImage: "server.rack",
                    description: Text("在 ~/.ssh/config 添加明确的 Host 别名后重新读取。")
                )
                .frame(maxWidth: .infinity, minHeight: 360)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(entries) { entry in
                        serverRow(entry)

                        if entry.id != lastEntryID {
                            Divider()
                                .opacity(0.3)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, 8)
                .appSurface(
                    cornerRadius: AgentLayout.cardCornerRadius,
                    tint: tint
                )
            }
        }
    }

    private func serverRow(_ entry: SSHConfigEntry) -> some View {
        let isManaged = store.remoteHosts.contains {
            $0.sshAlias == entry.alias
        }
        let status = store.hostStatuses[entry.managedHost.id] ?? .unknown

        return HStack(spacing: 14) {
            Image(systemName: "server.rack")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isManaged ? tint : Color.secondary)
                .frame(width: 34, height: 34)
                .background(tint.opacity(isManaged ? 0.13 : 0.05))
                .clipShape(RoundedRectangle(cornerRadius: 9))

            VStack(alignment: .leading, spacing: 4) {
                Text(entry.alias)
                    .font(AgentTypography.itemTitle)
                Text(entry.managedHost.endpointDescription)
                    .font(AgentTypography.body)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }

            Spacer()

            HStack(spacing: AgentLayout.compactControlSpacing) {
                Button {
                    store.testConnection(to: entry.managedHost)
                } label: {
                    Image(systemName: statusIcon(status))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(statusColor(status))
                        .frame(
                            width: AgentLayout.compactControlWidth,
                            height: AgentLayout.compactControlHeight
                        )
                        .background(statusColor(status).opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help("\(statusHelp(status))；点击测试连接")
                .accessibilityLabel("测试连接，\(status.label)")

                Button {
                    update(entry, enabled: !isManaged)
                } label: {
                    ZStack(alignment: isManaged ? .trailing : .leading) {
                        Capsule()
                            .fill(
                                isManaged
                                    ? tint.opacity(0.2)
                                    : Color.primary.opacity(0.07)
                            )

                        Circle()
                            .fill(isManaged ? tint : Color.secondary)
                            .frame(width: 14, height: 14)
                            .padding(3)
                    }
                    .frame(
                        width: AgentLayout.compactControlWidth,
                        height: AgentLayout.compactControlHeight
                    )
                    .overlay {
                        Capsule()
                            .stroke(
                                isManaged
                                    ? tint.opacity(0.22)
                                    : Color.primary.opacity(0.08),
                                lineWidth: 1
                            )
                    }
                }
                .buttonStyle(.plain)
                .help(isManaged ? "停止管理" : "开始管理")
                .accessibilityLabel(isManaged ? "已管理" : "管理")
            }
            .frame(width: AgentLayout.compactControlGroupWidth)
        }
        .padding(.leading, 16)
        .padding(
            .trailing,
            AgentLayout.compactControlTrailingPadding
        )
        .frame(minHeight: AgentLayout.listRowHeight)
        .background(isManaged ? tint.opacity(0.055) : Color.clear)
        .contentShape(Rectangle())
    }

    private func update(_ entry: SSHConfigEntry, enabled: Bool) {
        var aliases = Set(store.remoteHosts.compactMap(\.sshAlias))
        guard enabled else {
            aliases.remove(entry.alias)
            do {
                try store.updateManagedAliases(Array(aliases))
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
            return
        }

        store.hostStatuses[entry.managedHost.id] = .checking
        Task {
            let validation = await Task.detached(priority: .userInitiated) {
                do {
                    let repository = try RemoteAgentRepository(
                        host: entry.managedHost
                    )
                    try repository.validateLinux()
                    return Result<Void, Error>.success(())
                } catch {
                    return .failure(error)
                }
            }.value

            switch validation {
            case .success:
                aliases.insert(entry.alias)
                do {
                    try store.updateManagedAliases(Array(aliases))
                    store.hostStatuses[entry.managedHost.id] = .online
                    errorMessage = nil
                } catch {
                    store.hostStatuses[entry.managedHost.id] = .offline(
                        error.localizedDescription
                    )
                    errorMessage = error.localizedDescription
                }
            case .failure(let error):
                store.hostStatuses[entry.managedHost.id] = .offline(
                    error.localizedDescription
                )
                errorMessage = "\(entry.alias)：\(error.localizedDescription)"
            }
        }
    }

    private func statusColor(_ status: HostConnectionStatus) -> Color {
        switch status {
        case .online:
            return AppPalette.remote
        case .checking:
            return .orange
        case .offline:
            return .red
        case .unsupported:
            return .orange
        case .unknown:
            return .secondary
        }
    }

    private func statusIcon(_ status: HostConnectionStatus) -> String {
        switch status {
        case .unknown:
            return "circle.dashed"
        case .checking:
            return "arrow.triangle.2.circlepath"
        case .online:
            return "checkmark.circle.fill"
        case .offline:
            return "xmark.circle.fill"
        case .unsupported:
            return "exclamationmark.triangle.fill"
        }
    }

    private func statusHelp(_ status: HostConnectionStatus) -> String {
        switch status {
        case .offline(let message), .unsupported(let message):
            return "\(status.label)：\(message)"
        case .unknown, .checking, .online:
            return status.label
        }
    }
}
