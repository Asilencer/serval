import SwiftUI

struct EnvironmentView: View {
    @ObservedObject var store: Store
    @State private var configurationQuery = ""

    var body: some View {
        Group {
            switch store.environmentState {
            case .idle, .loading:
                ConfigurationLoadingView(message: loadingMessage)
            case .failed(let message):
                ContentUnavailableView(
                    "远程环境采集失败",
                    systemImage: "exclamationmark.triangle",
                    description: Text(message)
                )
                .frame(maxWidth: .infinity, minHeight: 420)
            case .loaded(let environment):
                environmentContent(environment)
            }
        }
    }

    private var loadingMessage: String {
        guard let host = store.selectedInfrastructureHost else {
            return "请先添加远程 Linux 主机"
        }
        return "正在采集 \(host.displayName) 的远程环境…"
    }

    private func environmentContent(
        _ environment: ServerEnvironment
    ) -> some View {
        VStack(alignment: .leading, spacing: AgentLayout.sectionSpacing) {
            environmentHeader(environment)
            machineSection(environment)
            installedToolsSection(environment.installedTools)
            homeConfigurationsSection(environment.homeConfigurations)
        }
        .padding(.horizontal, AgentLayout.pageHorizontalPadding)
        .padding(.vertical, AgentLayout.pageVerticalPadding)
    }

    private func environmentHeader(
        _ environment: ServerEnvironment
    ) -> some View {
        HStack(alignment: .center, spacing: 10) {
            if let nextHost = nextInfrastructureHost {
                Button {
                    store.selectInfrastructureHost(nextHost.id)
                } label: {
                    hostIdentity(environment.hostName)
                }
                .buttonStyle(.plain)
            } else {
                hostIdentity(environment.hostName)
            }

            Spacer()

            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "clock")
                        .font(.system(size: 12, weight: .medium))
                    Text(
                        environment.collectedAt.formatted(
                            date: .omitted,
                            time: .shortened
                        )
                    )
                    .font(AgentTypography.metadata)
                }
                .foregroundStyle(.secondary)
            }
        }
    }

    private func hostIdentity(_ hostName: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "server.rack")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppPalette.remote)
                .frame(width: 30, height: 30)
                .background(AppPalette.remote.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8))

            Text(hostName)
                .font(AgentTypography.sectionTitle)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
    }

    private var nextInfrastructureHost: ManagedHost? {
        guard store.remoteHosts.count > 1,
              let selectedHost = store.selectedInfrastructureHost,
              let selectedIndex = store.remoteHosts.firstIndex(
                  where: { $0.id == selectedHost.id }
              ) else {
            return nil
        }
        return store.remoteHosts[(selectedIndex + 1) % store.remoteHosts.count]
    }

    private func machineSection(
        _ environment: ServerEnvironment
    ) -> some View {
        let totalDisk = environment.disks.reduce(Int64(0)) {
            $0 + $1.totalBytes
        }
        let usedDisk = environment.disks.reduce(Int64(0)) {
            $0 + $1.usedBytes
        }

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionTitle("机器", icon: "desktopcomputer")
                Spacer()
            }

            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(), spacing: 12),
                    count: 3
                ),
                spacing: 12
            ) {
                metricCard(
                    value: "\(environment.logicalCPUCount) 核",
                    detail: "负载 \(environment.loadAverage)",
                    icon: "cpu"
                )
                metricCard(
                    value: byteText(environment.totalMemoryBytes),
                    detail: "可用 \(byteText(environment.availableMemoryBytes))",
                    icon: "memorychip"
                )
                metricCard(
                    value: totalDisk > 0 ? byteText(totalDisk) : "—",
                    detail: "已用 \(byteText(usedDisk))"
                        + " · \(environment.disks.count) 挂载点",
                    icon: "internaldrive"
                )
            }

            VStack(spacing: 12) {
                systemPanel(environment)
                networkPanel(environment)
                storagePanel(environment.disks)
            }
        }
    }

    private func metricCard(
        value: String,
        detail: String,
        icon: String
    ) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppPalette.remote)
                .frame(width: 30, height: 30)
                .background(AppPalette.remote.opacity(0.09))
                .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                Text(value)
                    .font(AgentTypography.pageTitle)
                    .lineLimit(1)

                Text(detail)
                    .font(AgentTypography.metadata)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        .frame(height: AgentLayout.summaryCardHeight)
        .appSurface(cornerRadius: 10, tint: AppPalette.remote)
    }

    private func systemPanel(
        _ environment: ServerEnvironment
    ) -> some View {
        machinePanel("系统", icon: "server.rack") {
            LazyVGrid(
                columns: machineDetailColumns,
                alignment: .leading,
                spacing: 8
            ) {
                machineInfoCell(
                    icon: "desktopcomputer",
                    label: "系统",
                    value: environment.operatingSystem
                )
                machineInfoCell(
                    icon: "shippingbox",
                    label: "内核",
                    value: "\(environment.kernel) · \(environment.architecture)"
                )
                machineInfoCell(
                    icon: "cpu",
                    label: "处理器",
                    value: environment.cpuModel
                )
                machineInfoCell(
                    icon: "person",
                    label: "用户",
                    value: environment.userName
                )
                machineInfoCell(
                    icon: "house",
                    label: "HOME",
                    value: environment.homeDirectory
                )
                machineInfoCell(
                    icon: "terminal",
                    label: "Shell",
                    value: environment.loginShell
                )
                machineInfoCell(
                    icon: "clock",
                    label: "运行",
                    value: compactUptime(environment.uptime)
                )
                machineInfoCell(
                    icon: "globe.asia.australia",
                    label: "时区",
                    value: environment.timeZone.isEmpty ? "—" : environment.timeZone
                )
                machineInfoCell(
                    icon: "point.3.connected.trianglepath.dotted",
                    label: "PATH",
                    value: "\(environment.pathEntries.count) 项"
                )
            }
        }
    }

    private func storagePanel(
        _ disks: [DiskEnvironmentInfo]
    ) -> some View {
        let lastDiskID = disks.last?.id

        return machinePanel("存储", icon: "internaldrive") {
            if disks.isEmpty {
                compactEmptyState(
                    "无磁盘信息",
                    icon: "internaldrive.fill.badge.xmark"
                )
            } else {
                VStack(spacing: 0) {
                    ForEach(disks) { disk in
                        storageRow(disk)

                        if disk.id != lastDiskID {
                            Divider()
                                .opacity(0.3)
                        }
                    }
                }
            }
        }
    }

    private func networkPanel(
        _ environment: ServerEnvironment
    ) -> some View {
        let dns = environment.dnsServers.joined(separator: " · ")

        return machinePanel("网络", icon: "network") {
            if environment.defaultGateway == nil,
               environment.networkInterfaces.isEmpty,
               environment.dnsServers.isEmpty {
                compactEmptyState("无网络信息", icon: "network.slash")
            } else {
                LazyVGrid(
                    columns: machineDetailColumns,
                    alignment: .leading,
                    spacing: 8
                ) {
                    if let gateway = environment.defaultGateway {
                        machineInfoCell(
                            icon: "arrow.triangle.swap",
                            label: "网关",
                            value: gateway
                        )
                    }

                    if !dns.isEmpty {
                        machineInfoCell(
                            icon: "globe",
                            label: "DNS",
                            value: dns
                        )
                    }

                    ForEach(environment.networkInterfaces) { interface in
                        machineInfoCell(
                            icon: "network",
                            label: interface.interface,
                            value: interface.address
                        )
                    }
                }
            }
        }
    }

    private var machineDetailColumns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: 8),
            count: 3
        )
    }

    private func machinePanel<Content: View>(
        _ title: String,
        icon: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppPalette.remote)
                    .frame(width: 26, height: 26)
                    .background(AppPalette.remote.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 7))

                Text(title)
                    .font(AgentTypography.itemTitle)
            }

            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .appSurface(
            cornerRadius: AgentLayout.cardCornerRadius,
            tint: AppPalette.remote
        )
    }

    private func machineInfoCell(
        icon: String,
        label: String,
        value: String
    ) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppPalette.remote)
                .frame(width: 28, height: 28)
                .background(AppPalette.remote.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: 7))

            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(AgentTypography.metadata)
                    .foregroundStyle(.secondary)

                Text(value)
                    .font(AgentTypography.body)
                    .foregroundStyle(.primary.opacity(0.84))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(height: 52)
        .background(Color.primary.opacity(0.025))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func storageRow(
        _ disk: DiskEnvironmentInfo
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "internaldrive")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppPalette.remote)
                .frame(width: 28, height: 28)
                .background(AppPalette.remote.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: 7))

            VStack(alignment: .leading, spacing: 2) {
                Text(disk.mountPoint)
                    .font(AgentTypography.itemTitle)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text(disk.filesystem)
                    .font(AgentTypography.metadata)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(width: 150, alignment: .leading)

            ProgressView(value: disk.usage)
                .tint(disk.usage > 0.9 ? .red : AppPalette.remote)
                .frame(maxWidth: .infinity)

            Text(
                "\(byteText(disk.usedBytes)) / "
                    + byteText(disk.totalBytes)
            )
            .font(AgentTypography.body)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .frame(width: 180, alignment: .trailing)

            Text("\(Int((disk.usage * 100).rounded()))%")
                .font(AgentTypography.badge)
                .foregroundStyle(
                    disk.usage > 0.9 ? Color.red : AppPalette.remote
                )
                .frame(width: 42, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .frame(height: 56)
    }

    private func installedToolsSection(
        _ tools: [InstalledToolInfo]
    ) -> some View {
        let grouped = Dictionary(grouping: tools, by: \.category)
        let categories = orderedToolCategories(Array(grouped.keys))

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionTitle(
                    "工具",
                    icon: "terminal",
                    count: tools.count
                )
                Spacer()
            }

            if tools.isEmpty {
                compactEmptyCard(
                    "未发现命令行工具",
                    icon: "terminal"
                )
            } else {
                VStack(spacing: 12) {
                    ForEach(categories, id: \.self) { category in
                        toolCategoryCard(
                            category,
                            tools: grouped[category] ?? []
                        )
                    }
                }
            }
        }
    }

    private func toolCategoryCard(
        _ category: String,
        tools: [InstalledToolInfo]
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                Image(systemName: toolCategoryIcon(category))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppPalette.remote)
                    .frame(width: 28, height: 28)
                    .background(AppPalette.remote.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 7))

                Text(category)
                    .font(AgentTypography.itemTitle)

                countBadge(tools.count)

                Spacer()
            }

            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(), spacing: 8),
                    count: 3
                ),
                alignment: .leading,
                spacing: 8
            ) {
                ForEach(tools.sorted { $0.name < $1.name }) { tool in
                    toolRow(tool)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .appSurface(
            cornerRadius: AgentLayout.cardCornerRadius,
            tint: AppPalette.remote
        )
    }

    private func toolRow(
        _ tool: InstalledToolInfo
    ) -> some View {
        HStack(alignment: .center, spacing: 9) {
            Image(systemName: toolCategoryIcon(tool.category))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppPalette.remote)
                .frame(width: 28, height: 28)
                .background(AppPalette.remote.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: 7))

            Text(tool.name)
                .font(AgentTypography.itemTitle)
                .lineLimit(1)

            Spacer(minLength: 8)

            if let version = toolVersion(tool) {
                Text(version)
                    .font(AgentTypography.body)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 220, alignment: .trailing)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 46)
        .background(Color.primary.opacity(0.025))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func homeConfigurationsSection(
        _ configurations: [HomeConfigurationInfo]
    ) -> some View {
        let filtered = configurations.filter { configuration in
            configurationQuery.isEmpty
                || configuration.name.localizedCaseInsensitiveContains(
                    configurationQuery
                )
                || configuration.path.localizedCaseInsensitiveContains(
                    configurationQuery
                )
        }
        let grouped = Dictionary(grouping: filtered, by: \.scope)
        let scopes = orderedConfigurationScopes(Array(grouped.keys))

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                sectionTitle(
                    "配置",
                    icon: "folder",
                    count: configurations.count
                )

                Spacer()

                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)

                    TextField("筛选", text: $configurationQuery)
                        .textFieldStyle(.plain)
                        .font(AgentTypography.body)
                }
                .padding(.horizontal, 10)
                .frame(width: 210, height: 32)
                .appSurface(cornerRadius: 9, tint: AppPalette.remote)
            }

            if filtered.isEmpty {
                compactEmptyCard(
                    configurationQuery.isEmpty
                        ? "未发现 HOME 配置"
                        : "没有匹配项",
                    icon: "folder"
                )
            } else {
                VStack(spacing: 12) {
                    ForEach(scopes, id: \.self) { scope in
                        configurationScopeCard(
                            scope,
                            configurations: grouped[scope] ?? []
                        )
                    }
                }
            }
        }
    }

    private func configurationScopeCard(
        _ scope: String,
        configurations: [HomeConfigurationInfo]
    ) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                Image(systemName: configurationScopeIcon(scope))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AppPalette.remote)
                    .frame(width: 28, height: 28)
                    .background(AppPalette.remote.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                Text(configurationScopeTitle(scope))
                    .font(AgentTypography.itemTitle)

                Spacer()

                countBadge(configurations.count)
            }

            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(), spacing: 8),
                    count: 3
                ),
                alignment: .leading,
                spacing: 8
            ) {
                ForEach(
                    configurations.sorted { $0.name < $1.name }
                ) { configuration in
                    configurationRow(configuration)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(12)
        .appSurface(cornerRadius: 12, tint: AppPalette.remote)
    }

    private func configurationRow(
        _ configuration: HomeConfigurationInfo
    ) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: configurationKindIcon(configuration.kind))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppPalette.remote)
                .frame(width: 20)

            Text(configuration.name)
                .font(AgentTypography.itemTitle)
                .lineLimit(1)

            Spacer(minLength: 8)

            HStack(spacing: 5) {
                Image(systemName: "lock")
                    .font(.system(size: 10, weight: .medium))
                Text(configuration.permissions)
                    .font(AgentTypography.badge)
            }
            .foregroundStyle(.secondary)

            if configuration.size > 0 {
                Text(byteText(configuration.size))
                    .font(AgentTypography.badge)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 42)
        .background(Color.primary.opacity(0.025))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func sectionTitle(
        _ title: String,
        icon: String,
        count: Int? = nil
    ) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(AppPalette.remote)
                .frame(width: 30, height: 30)
                .background(AppPalette.remote.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8))

            Text(title)
                .font(AgentTypography.sectionTitle)

            if let count {
                countBadge(count)
            }
        }
    }

    private func countBadge(_ count: Int) -> some View {
        Text("\(count)")
            .font(AgentTypography.badge)
            .foregroundStyle(AppPalette.remote)
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(AppPalette.remote.opacity(0.08))
            .clipShape(Capsule())
    }

    private func compactEmptyCard(
        _ text: String,
        icon: String
    ) -> some View {
        compactEmptyState(text, icon: icon)
            .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
            .padding(.horizontal, 16)
            .appSurface(cornerRadius: 12, tint: AppPalette.remote)
    }

    private func compactEmptyState(
        _ text: String,
        icon: String
    ) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(AppPalette.remote)
                .frame(width: 22)

            Text(text)
                .font(AgentTypography.body)
                .foregroundStyle(.secondary)
        }
    }

    private func orderedToolCategories(
        _ categories: [String]
    ) -> [String] {
        let order = [
            "Agent",
            "运行时",
            "版本控制",
            "构建工具",
            "容器与基础设施",
            "Shell",
            "包管理",
            "数据工具",
            "网络工具",
            "云平台",
            "编辑器",
            "服务工具",
            "开发工具",
            "诊断工具",
            "其他 CLI"
        ]
        let positions = Dictionary(
            uniqueKeysWithValues: order.enumerated().map {
                ($0.element, $0.offset)
            }
        )
        return categories.sorted {
            let left = positions[$0] ?? Int.max
            let right = positions[$1] ?? Int.max
            return left == right ? $0 < $1 : left < right
        }
    }

    private func toolCategoryIcon(_ category: String) -> String {
        switch category {
        case "Agent": return "sparkles"
        case "运行时": return "shippingbox"
        case "版本控制": return "arrow.triangle.branch"
        case "构建工具": return "hammer"
        case "容器与基础设施": return "cube.transparent"
        case "Shell": return "terminal"
        case "包管理": return "archivebox"
        case "数据工具": return "cylinder.split.1x2"
        case "网络工具": return "network"
        case "云平台": return "cloud"
        case "编辑器": return "chevron.left.forwardslash.chevron.right"
        case "服务工具": return "gearshape.2"
        case "开发工具": return "wrench.and.screwdriver"
        case "诊断工具": return "stethoscope"
        case "其他 CLI": return "ellipsis.rectangle"
        default: return "wrench.and.screwdriver"
        }
    }

    private func toolVersion(_ tool: InstalledToolInfo) -> String? {
        guard let version = tool.version, !version.isEmpty else {
            return nil
        }

        guard let firstLine = version.split(whereSeparator: \.isNewline).first else {
            return nil
        }

        var value = String(firstLine)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let lowercased = value.lowercased()
        guard !lowercased.contains("error:"),
              !lowercased.contains("unknown option"),
              !lowercased.contains("invalid option"),
              !lowercased.contains("illegal option"),
              !lowercased.contains("unrecognized option"),
              !lowercased.contains("unknown command"),
              !lowercased.hasPrefix("usage:") else {
            return nil
        }

        if value.hasPrefix(tool.executablePath) {
            value.removeFirst(tool.executablePath.count)
            value = value.trimmingCharacters(in: .whitespaces)
        }

        let prefix = "\(tool.name) "
        if value.lowercased().hasPrefix(prefix.lowercased()) {
            value.removeFirst(prefix.count)
        }

        guard !value.isEmpty else { return nil }
        return value.count > 42
            ? String(value.prefix(41)) + "…"
            : value
    }

    private func orderedConfigurationScopes(
        _ scopes: [String]
    ) -> [String] {
        scopes.sorted {
            let order = ["HOME", "~/.config"]
            let left = order.firstIndex(of: $0) ?? Int.max
            let right = order.firstIndex(of: $1) ?? Int.max
            return left == right ? $0 < $1 : left < right
        }
    }

    private func configurationScopeTitle(_ scope: String) -> String {
        scope == "HOME" ? "~" : scope
    }

    private func configurationScopeIcon(_ scope: String) -> String {
        scope == "HOME" ? "house" : "folder"
    }

    private func configurationKindIcon(_ kind: String) -> String {
        switch kind {
        case "目录": return "folder"
        case "符号链接": return "link"
        default: return "doc.text"
        }
    }

    private func compactUptime(_ uptime: String) -> String {
        let value = uptime
            .replacingOccurrences(of: "up ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let components = value
            .split(separator: ",")
            .prefix(2)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        return components.isEmpty ? uptime : components.joined(separator: " · ")
    }

    private func byteText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .binary)
    }
}
