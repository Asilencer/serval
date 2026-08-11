import SwiftUI
import AppKit
import Foundation

@MainActor
private enum AppLogoImageCache {
    static let image = image(
        named: AppBrand.logoResourceName,
        fileExtension: AppBrand.logoResourceExtension
    )

    private static func image(
        named name: String,
        fileExtension: String
    ) -> NSImage? {
        guard let url = Bundle.servalResources.url(
            forResource: name,
            withExtension: fileExtension
        ) else {
            return nil
        }
        return NSImage(contentsOf: url)
    }
}

struct AppLogo: View {
    var size: CGFloat = 42

    var body: some View {
        Group {
            if let image = AppLogoImageCache.image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .shadow(
                        color: AppPalette.accent.opacity(0.18),
                        radius: size * 0.07,
                        y: size * 0.03
                    )
            } else {
                Image(systemName: "square.grid.2x2.fill")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(Color(red: 0.94, green: 0.43, blue: 0.30))
                    .padding(5)
            }
        }
        .frame(width: size, height: size)
    }
}

struct ServalBrandSignature: View {
    var body: some View {
        HStack(alignment: .center, spacing: 9) {
            Text(AppBrand.displayName)
                .font(.custom("ComicShannsMonoNF-Bold", size: 25))
                .tracking(-0.8)
                .foregroundStyle(
                    LinearGradient(
                        colors: [
                            AppPalette.accent,
                            Color.primary.opacity(0.88),
                            AppPalette.remote
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )

            Text(AppBrand.tagline)
                .font(AgentTypography.font(size: 13.5, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(Color.primary.opacity(0.88))
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(AppBrand.displayName)，\(AppBrand.tagline)")
    }
}

@MainActor
struct ContentView: View {
    @ObservedObject var store: Store
    @State private var selectedWorkspace: Workspace = .agent
    @State private var selectedAgentCategory: Category = .skills
    @State private var selectedInfrastructureCategory: Category = .environment
    @State private var pendingSkillDeletion: SkillData? = nil
    @State private var isDeletingSkill = false
    @State private var skillDeletionError: String? = nil
    @Namespace private var topBarNamespace
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    private let backgroundSyncIntervalNs: UInt64 = 30_000_000_000

    enum Workspace: String, CaseIterable, Identifiable {
        case agent = "Agent 管理"
        case infrastructure = "服务器管理"

        var id: String { rawValue }

        var icon: String {
            "nodes"
        }

        var color: Color {
            switch self {
            case .agent:
                return AppPalette.accent
            case .infrastructure:
                return AppPalette.remote
            }
        }
    }
    
    enum Category: String, CaseIterable, Identifiable {
        case skills = "技能配置"
        case mcp = "MCP 服务"
        case plugins = "插件扩展"
        case hooks = "生命周期钩子"
        case prompts = "提示词"
        case environment = "环境信息"
        case settings = "系统设置"
        
        var id: String { self.rawValue }

        static let agentCategories: [Category] = [
            .skills,
            .mcp,
            .plugins,
            .hooks,
            .prompts,
            .settings
        ]

        static let infrastructureCategories: [Category] = [
            .environment
        ]
        
        var icon: String {
            switch self {
            case .skills: return "magic-wand"
            case .mcp: return "data2"
            case .plugins: return "puzzle-piece"
            case .hooks: return "timer-start2"
            case .prompts: return "message-text2"
            case .environment: return "monitor3"
            case .settings: return "setting-42"
            }
        }
        
        var color: Color {
            switch self {
            case .environment:
                return AppPalette.remote
            case .settings:
                return .secondary
            case .skills, .mcp, .plugins, .hooks, .prompts:
                return AppPalette.accent
            }
        }
    }

    private var selectedCategory: Category {
        switch selectedWorkspace {
        case .agent:
            return selectedAgentCategory
        case .infrastructure:
            return selectedInfrastructureCategory
        }
    }

    private var selectedCategoryBinding: Binding<Category> {
        Binding(
            get: { selectedCategory },
            set: { category in
                switch selectedWorkspace {
                case .agent:
                    selectedAgentCategory = category
                case .infrastructure:
                    selectedInfrastructureCategory = category
                }
            }
        )
    }

    private var workspaceCategories: [Category] {
        switch selectedWorkspace {
        case .agent:
            return Category.agentCategories
        case .infrastructure:
            return Category.infrastructureCategories
        }
    }
    
    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                // Main Background
                Color(nsColor: .windowBackgroundColor)
                    .edgesIgnoringSafeArea(.all)
                
                VStack(spacing: 0) {
                    // Row 1: Traffic Lights Safe Area
                    Color.clear.frame(height: 38) // macOS standard titlebar area
                    
                    // Row 2: Custom Designer Header wrapped in a card
                    topBarCard
                    
                    // Main Content
                    MainContentView(
                        category: selectedCategory,
                        store: store,
                        onRequestDeleteSkill: presentSkillDeletion
                    )
                        .padding(.horizontal, 20)
                        .padding(.bottom, 20)
                }
                .edgesIgnoringSafeArea(.top)

                if let skill = pendingSkillDeletion {
                    ZStack {
                        Color.black.opacity(colorScheme == .dark ? 0.4 : 0.18)
                            .ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture { dismissSkillDeletion() }

                        SkillDeleteConfirmationDialog(
                            skill: skill,
                            isDeleting: isDeletingSkill,
                            errorMessage: skillDeletionError,
                            onCancel: dismissSkillDeletion,
                            onConfirm: confirmSkillDeletion
                        )
                        .padding(24)
                    }
                    .zIndex(100)
                    .transition(.opacity)
                }
            }
        }
        .animation(.easeInOut(duration: 0.18), value: pendingSkillDeletion != nil)
        .frame(minWidth: 900, minHeight: 600)
        .preferredColorScheme(store.theme.colorScheme)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                // Keep this empty just to override the default macOS title area logic
            }
        }
        .onAppear {
            store.syncStaleData()
            ensureSelectedCategoryLoaded()
        }
        .onChange(of: selectedCategory) { _, _ in
            ensureSelectedCategoryLoaded()
        }
        .onChange(of: store.selectedHostID) { _, _ in
            pendingSkillDeletion = nil
            skillDeletionError = nil
            if selectedWorkspace == .agent {
                ensureSelectedCategoryLoaded()
            }
        }
        .onChange(of: store.selectedInfrastructureHostID) { _, _ in
            if selectedWorkspace == .infrastructure {
                ensureSelectedCategoryLoaded()
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            store.syncStaleData()
            ensureSelectedCategoryLoaded()
        }
        .onReceive(
            NotificationCenter.default.publisher(
                for: .servalRefreshCurrentData
            )
        ) { _ in
            refreshCurrentWorkspace()
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: backgroundSyncIntervalNs)
                guard !Task.isCancelled, scenePhase == .active else { continue }
                store.syncStaleData()
            }
        }
    }

    private func presentSkillDeletion(_ skill: SkillData) {
        skillDeletionError = nil
        withAnimation(.easeInOut(duration: 0.18)) {
            pendingSkillDeletion = skill
        }
    }

    private func ensureSelectedCategoryLoaded() {
        switch selectedCategory {
        case .skills:
            store.ensureSkillsLoaded()
        case .mcp:
            store.ensureMCPsLoaded()
        case .plugins:
            store.ensurePluginsLoaded()
        case .hooks:
            store.ensureHooksLoaded()
        case .prompts:
            store.ensurePromptsLoaded()
        case .environment:
            store.ensureEnvironmentLoaded()
        case .settings:
            break
        }
    }

    private func dismissSkillDeletion() {
        guard !isDeletingSkill else { return }
        skillDeletionError = nil
        withAnimation(.easeInOut(duration: 0.18)) {
            pendingSkillDeletion = nil
        }
    }

    private func confirmSkillDeletion() {
        guard let skill = pendingSkillDeletion, !isDeletingSkill else { return }

        isDeletingSkill = true
        skillDeletionError = nil

        Task {
            defer { isDeletingSkill = false }

            do {
                try await store.deleteSkill(skill)
                withAnimation(.easeInOut(duration: 0.18)) {
                    pendingSkillDeletion = nil
                }
            } catch {
                skillDeletionError = error.localizedDescription
            }
        }
    }
    
    private var topBarCard: some View {
        ZStack {
            if selectedWorkspace == .agent {
                TopTabsView(
                    categories: workspaceCategories,
                    selectedCategory: selectedCategoryBinding,
                    animationNamespace: topBarNamespace
                )
            }

            HStack(spacing: 12) {
                ServalBrandSignature()

                Spacer(minLength: 0)

                HStack(spacing: 8) {
                    if selectedWorkspace == .agent {
                        ManagedHostPicker(
                            store: store,
                            scope: .agent
                        )
                    }

                    topRefreshButton
                    WorkspaceSwitcher(selection: $selectedWorkspace)
                }
                .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 15)
        .background(
            colorScheme == .light
                ? Color.white
                : Color(nsColor: .controlBackgroundColor).opacity(0.6)
        )
        .cornerRadius(14)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.primary.opacity(0.065), lineWidth: 1)
        )
        .shadow(
            color: Color.black.opacity(colorScheme == .light ? 0.075 : 0.22),
            radius: 9,
            y: 3
        )
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    private var topRefreshButton: some View {
        Button {
            refreshCurrentWorkspace()
        } label: {
            Group {
                if isCurrentWorkspaceRefreshing {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.68)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(refreshTint)
                }
            }
            .frame(width: 24, height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isCurrentWorkspaceRefreshing)
        .accessibilityLabel("刷新当前数据")
    }

    private var isCurrentWorkspaceRefreshing: Bool {
        switch selectedWorkspace {
        case .agent:
            return store.isAgentSyncing
        case .infrastructure:
            return store.isEnvironmentRefreshing
        }
    }

    private var refreshTint: Color {
        let hasError: Bool
        switch selectedWorkspace {
        case .agent:
            hasError = store.agentSyncError != nil
        case .infrastructure:
            hasError = store.environmentSyncError != nil
        }
        return hasError ? .orange : selectedWorkspace.color
    }

    private func refreshCurrentWorkspace() {
        switch selectedWorkspace {
        case .agent:
            store.refreshAgentData()
        case .infrastructure:
            store.refreshEnvironment()
        }
    }
}

func platformAccentColor(for name: String) -> Color {
    AgentPlatform.resolve(name)?.accentColor ?? .secondary
}

struct WorkspaceSwitcher: View {
    @Binding var selection: ContentView.Workspace

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(
                ContentView.Workspace.allCases.filter { $0 != selection }
            ) { workspace in
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        selection = workspace
                    }
                } label: {
                    Reicon(name: workspace.icon, size: 18)
                    .foregroundStyle(
                        selection == workspace
                            ? workspace.color
                            : Color.secondary.opacity(0.72)
                    )
                    .frame(width: 24, height: 32, alignment: .center)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(workspace.rawValue)
            }
        }
        .frame(height: 32, alignment: .center)
        .accessibilityElement(children: .contain)
    }
}

struct TopTabsView: View {
    let categories: [ContentView.Category]
    @Binding var selectedCategory: ContentView.Category
    var animationNamespace: Namespace.ID
    
    var body: some View {
        HStack(spacing: 0) {
            ForEach(categories) { cat in
                TabButton(
                    category: cat,
                    isSelected: selectedCategory == cat,
                    action: {
                        selectedCategory = cat
                    },
                    animationNamespace: animationNamespace
                )
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background(
            Capsule()
                .fill(Color.primary.opacity(0.04))
        )
        .clipShape(Capsule())
        .overlay {
            Capsule()
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }
}

struct TabButton: View {
    let category: ContentView.Category
    let isSelected: Bool
    let action: () -> Void
    @Environment(\.colorScheme) var colorScheme
    
    private func triggerHapticFeedback() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
    }
    
    var body: some View {
        Button(action: {
            triggerHapticFeedback()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                action()
            }
        }) {
            HStack(spacing: 6) {
                Reicon(name: category.icon, size: 17)
                    .foregroundStyle(category.color)
                    .opacity(
                        isSelected
                            ? 1
                            : (colorScheme == .light ? 0.78 : 0.84)
                    )

                Text(category.rawValue)
                    .font(AgentTypography.menuTitle)
                    .foregroundColor(isSelected ? selectedTextColor : .secondary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(
                ZStack {
                    if isSelected {
                        selectedBackground
                            .matchedGeometryEffect(id: "TabBackground", in: animationNamespace)
                    }
                }
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
    }
    
    var animationNamespace: Namespace.ID

    private var selectedTextColor: Color {
        colorScheme == .light
            ? Color.black.opacity(0.82)
            : Color.white.opacity(0.94)
    }

    private var selectedBackgroundBase: Color {
        colorScheme == .light
            ? Color.white.opacity(0.98)
            : Color(nsColor: .controlBackgroundColor).opacity(0.96)
    }

    private var selectedTintGradient: LinearGradient {
        LinearGradient(
            colors: [
                category.color.opacity(colorScheme == .light ? 0.24 : 0.34),
                category.color.opacity(colorScheme == .light ? 0.1 : 0.2)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var selectedHighlightGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(colorScheme == .light ? 0.28 : 0.12),
                Color.clear
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var selectedStrokeGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(colorScheme == .light ? 0.5 : 0.14),
                category.color.opacity(colorScheme == .light ? 0.3 : 0.42)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var selectedShadowColor: Color {
        category.color.opacity(colorScheme == .light ? 0.18 : 0.28)
    }

    private var selectedBackground: some View {
        Capsule()
            .fill(selectedBackgroundBase)
            .overlay {
                Capsule()
                    .fill(selectedTintGradient)
            }
            .overlay {
                Capsule()
                    .fill(selectedHighlightGradient)
            }
            .overlay {
                Capsule()
                    .strokeBorder(selectedStrokeGradient, lineWidth: 0.9)
            }
            .shadow(color: selectedShadowColor, radius: colorScheme == .light ? 7 : 10, y: 1)
            .shadow(color: Color.black.opacity(colorScheme == .light ? 0.08 : 0.18), radius: 4, y: 1)
    }
}

@MainActor
struct PromptsGridView: View {
    @ObservedObject var store: Store
    
    var body: some View {
        VStack(spacing: 12) {
            ForEach(store.prompts) { prompt in
                let customLogo: String? = {
                    if prompt.name.contains("Claude") { return "Claude" }
                    if prompt.name.contains("Codex") { return "Codex" }
                    if prompt.name.contains("TraeX") { return "TraeX" }
                    return nil
                }()
                
                PromptListRowView(
                    data: store.promptBinding(for: prompt),
                    customLogo: customLogo,
                    store: store
                )
            }
        }
    }
}

@MainActor
private enum AgentLogoImageCache {
    private static var images: [AgentPlatform: NSImage] = [:]

    static func image(for platform: AgentPlatform) -> NSImage? {
        if let image = images[platform] {
            return image
        }
        guard let resourceName = platform.logoResourceName,
              let url = Bundle.servalResources.url(
                  forResource: resourceName,
                  withExtension: "png"
              ),
              let image = NSImage(contentsOf: url) else {
            return nil
        }
        images[platform] = image
        return image
    }
}

struct AgentLogoView: View {
    let name: String
    let color: Color

    private var platform: AgentPlatform? {
        AgentPlatform.resolve(name)
    }

    private var baseScale: CGFloat {
        platform?.logoScale ?? 1.0
    }
    
    var body: some View {
        ZStack {
            if platform == .traex {
                GeometryReader { proxy in
                    let width = proxy.size.width
                    let height = proxy.size.height
                    let minSize = min(width, height)
                    let strokeWidth = minSize * 0.15
                    
                    ZStack {
                        // 外部 C 形状的外框
                        Path { path in
                            let corner: CGFloat = minSize * 0.22
                            
                            // Outer bound
                            let outer = CGRect(
                                x: minSize * 0.1,
                                y: minSize * 0.1,
                                width: minSize * 0.9,
                                height: minSize * 0.9
                            )
                            // Inner hole for the C opening
                            let inner = CGRect(
                                x: minSize * 0.1 + strokeWidth,
                                y: minSize * 0.1 + strokeWidth,
                                width: minSize * 0.9 - strokeWidth * 2,
                                height: minSize * 0.9 - strokeWidth * 2
                            )
                            
                            path.addRoundedRect(in: outer, cornerSize: CGSize(width: corner, height: corner))
                            path.addRoundedRect(
                                in: inner,
                                cornerSize: CGSize(width: corner * 0.5, height: corner * 0.5)
                            )
                            
                            // Cutout for the right side of the C
                            let cutoutWidth = strokeWidth * 2.2
                            let cutoutHeight = minSize * 0.35
                            let cutoutY = minSize * 0.1 + (minSize * 0.9 - cutoutHeight) / 2
                            let cutout = CGRect(x: minSize * 0.8, y: cutoutY, width: cutoutWidth, height: cutoutHeight)
                            path.addRect(cutout)
                        }
                        .fill(Color.primary, style: FillStyle(eoFill: true))
                        
                        // 内部终端符号 >_
                        Path { path in
                            let startX = minSize * 0.34
                            let startY = minSize * 0.37
                            
                            // Draw '>'
                            path.move(to: CGPoint(x: startX, y: startY))
                            path.addLine(to: CGPoint(x: startX + minSize * 0.12, y: startY + minSize * 0.11))
                            path.addLine(to: CGPoint(x: startX, y: startY + minSize * 0.22))
                            
                        }
                        .stroke(
                            Color.primary,
                            style: StrokeStyle(
                                lineWidth: strokeWidth * 0.45,
                                lineCap: .round,
                                lineJoin: .round
                            )
                        )
                        
                        // Draw '_'
                        Path { path in
                            let lineX = minSize * 0.51
                            let lineY = minSize * 0.63
                            path.move(to: CGPoint(x: lineX, y: lineY))
                            path.addLine(to: CGPoint(x: lineX + minSize * 0.18, y: lineY))
                        }
                        .stroke(Color.primary, style: StrokeStyle(lineWidth: strokeWidth * 0.45, lineCap: .square))
                        
                        // 底部错位立体框，根据提供的图片风格
                        Path { path in
                            let corner: CGFloat = minSize * 0.22
                            let outer = CGRect(x: 0, y: 0, width: minSize * 0.9, height: minSize * 0.9)
                            path.addRoundedRect(in: outer, cornerSize: CGSize(width: corner, height: corner))
                            
                            let innerOuter = CGRect(
                                x: minSize * 0.1,
                                y: minSize * 0.1,
                                width: minSize * 0.9,
                                height: minSize * 0.9
                            )
                            path.addRoundedRect(in: innerOuter, cornerSize: CGSize(width: corner, height: corner))
                            
                            // 增加右下角的小缺口，以免遮挡
                            let cutoutWidth = minSize * 0.5
                            let cutoutHeight = minSize * 0.5
                            let cutoutX = minSize * 0.4
                            let cutoutY = minSize * 0.4
                            path.addRect(CGRect(x: cutoutX, y: cutoutY, width: cutoutWidth, height: cutoutHeight))
                        }
                        .fill(Color.primary, style: FillStyle(eoFill: true))
                        .opacity(0.4) // 作为阴影层
                    }
                    .frame(width: minSize, height: minSize)
                }
            } else if let platform,
                      let image = AgentLogoImageCache.image(for: platform) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 32, height: 32)
            } else {
                RoundedRectangle(cornerRadius: 8)
                    .fill(color.opacity(0.15))
                    .frame(width: 32, height: 32)
                    .overlay(
                        Text(String(name.prefix(1)).uppercased())
                            .font(AgentTypography.itemTitle)
                            .foregroundColor(color)
                    )
            }
        }
        .scaleEffect(baseScale)
    }
}
@MainActor
struct PromptListRowView: View {
    @Binding var data: PromptData
    var customLogo: String? = nil
    @ObservedObject var store: Store
    @State private var isHovering = false
    @State private var isExpanded = false
    @State private var editedContent = ""
    @State private var isSaving = false
    @State private var saveError: String?
    @Environment(\.colorScheme) var colorScheme
    
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                if let logo = customLogo {
                    AgentLogoView(name: logo, color: data.color)
                        .frame(width: 32, height: 32)
                } else {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(data.color.opacity(colorScheme == .dark ? 0.15 : 0.1))
                        .frame(width: 32, height: 32)
                        .overlay(
                            Image(systemName: data.iconName)
                                .foregroundColor(data.color)
                        )
                }
                
                VStack(alignment: .leading, spacing: 4) {
                    Text(data.name)
                        .font(AgentTypography.itemTitle)
                        .lineLimit(1)
                    Text(data.subtitle)
                        .font(AgentTypography.body)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                
                Spacer()
                
                if data.isEnabled {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                } else {
                    Image(systemName: "exclamationmark.circle")
                        .foregroundColor(.orange)
                }
                
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .foregroundColor(.secondary.opacity(0.5))
                    .font(.system(size: 14, weight: .semibold))
                    .padding(.leading, 8)
            }
            .padding(.vertical, 16)
            .padding(.horizontal, 16)
            .contentShape(Rectangle())
            .onTapGesture {
                // We only handle taps on the header portion of the row to expand/collapse
                if !isExpanded {
                    editedContent = data.content
                    saveError = nil
                }
                withAnimation(.easeInOut(duration: 0.2)) {
                    isExpanded.toggle()
                }
            }
            
            if isExpanded {
                Divider()
                    .padding(.horizontal, 16)
                    .opacity(0.5)
                
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("编辑全局规则")
                            .font(AgentTypography.body)
                            .foregroundColor(.secondary)
                        
                        Spacer()
                        
                        Button {
                            Task {
                                isSaving = true
                                saveError = nil
                                defer { isSaving = false }
                                do {
                                    try await store.savePrompt(
                                        promptId: data.id,
                                        newContent: editedContent
                                    )
                                    data.content = editedContent
                                    if !data.isEnabled {
                                        data.isEnabled = true
                                    }
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        isExpanded = false
                                    }
                                } catch {
                                    saveError = error.localizedDescription
                                }
                            }
                        } label: {
                            if isSaving {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Text("保存更改")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(data.color)
                        .controlSize(.small)
                        .disabled(isSaving || editedContent == data.content)
                    }

                    if let saveError {
                        Label(saveError, systemImage: "exclamationmark.triangle.fill")
                            .font(AgentTypography.metadata)
                            .foregroundStyle(.red)
                    }

                    ZStack(alignment: .topLeading) {
                        TextEditor(text: $editedContent)
                            .font(AgentTypography.body)
                            .padding(4)
                            .scrollContentBackground(.hidden)
                            .background(Color.clear)
                    }
                    .background(Color.primary.opacity(0.02))
                    .frame(minHeight: 150)
                    .cornerRadius(8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.primary.opacity(0.1), lineWidth: 1)
                    )
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(
                    categoryStrokeColor(for: .prompts, isHovering: isHovering),
                    lineWidth: 1
                )
        )
        .shadow(
            color: Color.black.opacity(
                isHovering
                    ? (colorScheme == .dark ? 0.3 : 0.05)
                    : (colorScheme == .dark ? 0 : 0.02)
            ),
            radius: isHovering ? 6 : 2,
            y: isHovering ? 2 : 1
        )
        .scaleEffect(isHovering ? 1.002 : 1.0)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isHovering)
        .onHover { hovering in
            isHovering = hovering
        }
    }
}

// MARK: - Skills Grid View
@MainActor
struct SkillsGridView: View {
    @ObservedObject var store: Store
    let onRequestDeleteSkill: (SkillData) -> Void
    
    var body: some View {
        let skills = store.realSkills
        let lastSkillID = skills.last?.id

        Group {
            if store.isSkillsLoading && skills.isEmpty {
                VStack(spacing: 16) {
                    ProgressView()
                        .controlSize(.large)

                    Text("正在加载技能配置…")
                        .font(AgentTypography.sectionTitle)
                        .foregroundColor(.primary)

                    Text("首次进入或缓存刷新时会在后台扫描当前管理主机的技能目录")
                        .font(AgentTypography.body)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 320)
            } else if skills.isEmpty {
                VStack(spacing: 20) {
                    ZStack {
                        Circle()
                            .fill(Color.purple.opacity(0.1))
                            .frame(width: 80, height: 80)
                        
                        Image(systemName: "cube.box")
                            .font(.system(size: 32, weight: .light))
                            .foregroundColor(.purple.opacity(0.7))
                    }
                    .symbolEffect(.pulse, options: .repeating, isActive: true)
                    
                    VStack(spacing: 8) {
                        Text("未发现已安装的技能")
                            .font(AgentTypography.sectionTitle)
                            .foregroundColor(.primary)
                        
                        Text("技能可以让 Agent 执行特定的任务")
                            .font(AgentTypography.body)
                            .foregroundColor(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 400)
            } else {
                VStack(spacing: AgentLayout.sectionSpacing) {
                    // Statistics Card
                    SkillsStatisticsCard(store: store)
                    
                    LazyVStack(spacing: 0) {
                        ForEach(skills) { skill in
                            SkillItemRow(
                                skill: skill,
                                onRequestDelete: onRequestDeleteSkill,
                                onToggleSkill: { skill, platform in
                                    try await store.toggleSkill(
                                        skill,
                                        for: platform
                                    )
                                },
                                onMigrateSkill: { skill in
                                    try await store.migrateSkill(skill)
                                },
                                onUpdateGitRepo: { skill, completion in
                                    store.updateSkillGitRepo(skill, completion: completion)
                                }
                            )
                            
                            if skill.id != lastSkillID {
                                Divider()
                                    .opacity(0.3)
                            }
                        }
                    }
                    .padding(.bottom, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color(nsColor: .controlBackgroundColor))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(categoryStrokeColor(for: .skills), lineWidth: 1)
                            )
                    )
                }
            }
        }
        .padding(.horizontal, AgentLayout.pageHorizontalPadding)
        .padding(.vertical, AgentLayout.pageVerticalPadding)
    }
}

@MainActor
struct SkillsStatisticsCard: View {
    @ObservedObject var store: Store
    @State private var isHovering = false
    @Environment(\.colorScheme) var colorScheme

    private var totalSkills: Int { store.realSkills.count }

    private func makeEnabledCounts(for skills: [SkillData]) -> [AgentPlatform: Int] {
        var counts = Dictionary(
            uniqueKeysWithValues: AgentPlatform.skillTogglePlatforms.map { ($0, 0) }
        )
        for skill in skills {
            for platform in skill.visiblePlatforms where skill.isEnabled(for: platform) {
                counts[platform, default: 0] += 1
            }
        }
        return counts
    }

    private var gridColumns: [GridItem] {
        Array(
            repeating: GridItem(.flexible(), spacing: 12),
            count: AgentPlatform.skillTogglePlatforms.count
        )
    }

    var body: some View {
        let enabledCounts = makeEnabledCounts(for: store.realSkills)

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("技能概览")
                    .font(AgentTypography.sectionTitle)
                    .foregroundColor(.primary)

                Text("共 \(totalSkills) 个")
                    .font(AgentTypography.metadata)
                    .foregroundColor(.secondary)

                Spacer()
            }

            LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 12) {
                ForEach(AgentPlatform.skillTogglePlatforms, id: \.self) { platform in
                    let enabledCount = enabledCounts[platform, default: 0]
                    SkillsStatChip(
                        title: platform.displayName,
                        value: enabledCount,
                        color: platform.accentColor
                    )
                    .help(Text("\(platform.displayName) 已启用：\(enabledCount)"))
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .background(Color(nsColor: .controlBackgroundColor))
        .cornerRadius(AgentLayout.cardCornerRadius)
        .overlay(
            RoundedRectangle(cornerRadius: AgentLayout.cardCornerRadius)
                .stroke(
                    categoryStrokeColor(for: .skills, isHovering: isHovering),
                    lineWidth: 1
                )
        )
        .shadow(
            color: Color.black.opacity(
                isHovering
                    ? (colorScheme == .dark ? 0.3 : 0.05)
                    : (colorScheme == .dark ? 0 : 0.02)
            ),
            radius: isHovering ? 8 : 4,
            y: isHovering ? 4 : 2
        )
        .scaleEffect(isHovering ? 1.005 : 1.0)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isHovering)
        .onHover { hovering in
            isHovering = hovering
        }
    }
}

struct SkillsStatChip: View {
    let title: String
    let value: Int
    let color: Color
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 10) {
            AgentLogoView(name: title, color: color)
                .frame(width: 24, height: 24)
                .scaleEffect(AgentPlatform.resolve(title)?.logoScale ?? 1.0)
                .opacity(0.95)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(AgentTypography.metadata)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                Text("\(value)")
                    .font(AgentTypography.pageTitle)
                    .foregroundColor(.primary)
            }

            Spacer(minLength: 0)

            Text("已启用")
                .font(AgentTypography.badge)
                .foregroundColor(color)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(color.opacity(0.12))
                .clipShape(Capsule())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(height: AgentLayout.summaryCardHeight)
        .background(Color.primary.opacity(isHovering ? 0.05 : 0.03))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.primary.opacity(isHovering ? 0.12 : 0.06), lineWidth: 1)
        )
        .cornerRadius(10)
        .scaleEffect(isHovering ? 1.01 : 1.0)
        .animation(.spring(response: 0.25, dampingFraction: 0.75), value: isHovering)
        .onHover { hovering in
            isHovering = hovering
        }
    }
}

@MainActor
struct SkillItemRow: View {
    var skill: SkillData
    let onRequestDelete: (SkillData) -> Void
    let onToggleSkill: (SkillData, AgentPlatform) async throws -> Void
    let onMigrateSkill: (SkillData) async throws -> Void
    let onUpdateGitRepo: (
        SkillData,
        @escaping @MainActor (Result<Void, Error>) -> Void
    ) -> Void
    @State private var isItemHovering = false
    @State private var isMigrating = false
    @State private var isUpdating = false
    @State private var updateResult: String?
    @State private var isUpdatePressed = false
    @State private var isDeletePressed = false
    @State private var isMigratePressed = false
    @State private var isMigrateHovered = false
    @State private var isUpdateHovered = false
    @State private var isDeleteHovered = false
    @State private var togglingPlatforms: Set<AgentPlatform> = []
    
    private func triggerHapticFeedback() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
    }
    
    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(skill.name)
                        .font(AgentTypography.itemTitle)
                        .foregroundColor(.primary)
                        .lineLimit(1)
                        
                    if let gitUrl = skill.gitUrl, let url = URL(string: gitUrl) {
                        GitRepoButton(url: url)
                    }
                    
                    Text(
                        skill.location.replacingOccurrences(
                            of: NSHomeDirectory(),
                            with: "~"
                        )
                    )
                        .lineLimit(1)
                        .font(AgentTypography.code)
                        .foregroundColor(.secondary.opacity(0.75))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.08))
                        .cornerRadius(4)
                }
                
                if !skill.description.isEmpty {
                    Text(skill.description)
                        .font(AgentTypography.body)
                        .lineSpacing(4)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            
            Spacer()
            
            HStack(spacing: 4) {
                ForEach(skill.visiblePlatforms, id: \.self) { platform in
                    AgentSkillIcon(
                        platform: platform,
                        isEnabled: skill.isEnabled(for: platform),
                        isLoading: togglingPlatforms.contains(platform)
                    ) {
                        guard togglingPlatforms.insert(platform).inserted else {
                            return
                        }
                        Task {
                            defer { togglingPlatforms.remove(platform) }
                            do {
                                try await onToggleSkill(skill, platform)
                            } catch {
                                diagLog(
                                    "skill toggle failed name=\(skill.name) "
                                        + "platform=\(platform.displayName): "
                                        + error.localizedDescription
                                )
                            }
                        }
                    }
                }
                
                if isItemHovering {
                    if !isGlobalSkill {
                        Button(action: {
                            triggerHapticFeedback()
                            Task {
                                isMigrating = true
                                defer { isMigrating = false }

                                do {
                                    try await onMigrateSkill(skill)
                                } catch {
                                    diagLog(
                                        "skill migration failed name=\(skill.name): "
                                            + error.localizedDescription
                                    )
                                }
                            }
                        }) {
                            if isMigrating {
                                ProgressView()
                                    .controlSize(.small)
                                    .scaleEffect(0.6)
                                    .frame(width: 14, height: 14)
                            } else {
                                Image(systemName: "folder.badge.gearshape")
                                    .font(.system(size: 14))
                                    .foregroundColor(isMigrateHovered ? .accentColor : .secondary.opacity(0.6))
                            }
                        }
                        .buttonStyle(.plain)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                        .overlay(alignment: .top) {
                            if isMigrateHovered {
                                HoverHintBubble(text: "迁移到全局目录")
                                    .offset(y: -40)
                            }
                        }
                        .zIndex(isMigrateHovered ? 2 : 0)
                        .scaleEffect(isMigrateHovered ? 1.15 : (isMigratePressed ? 0.85 : 1.0))
                        .animation(.spring(response: 0.2, dampingFraction: 0.6), value: isMigratePressed)
                        .animation(.spring(response: 0.2, dampingFraction: 0.6), value: isMigrateHovered)
                        .onHover { hovering in
                            isMigrateHovered = hovering
                            if hovering { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                        }
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { _ in isMigratePressed = true }
                                .onEnded { _ in isMigratePressed = false }
                        )
                        .disabled(isMigrating)
                        .accessibilityLabel(Text("迁移到全局目录"))
                        .accessibilityHint(Text("将该技能迁移到全局 skills 目录"))
                    }
                    
                    if skill.canUpdateFromRemote {
                        Button(action: {
                            triggerHapticFeedback()
                            updateGitRepo()
                        }) {
                            if isUpdating {
                                ProgressView()
                                    .controlSize(.small)
                                    .scaleEffect(0.6)
                                    .frame(width: 14, height: 14)
                            } else if updateResult == "success" {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 14))
                                    .foregroundColor(.green)
                            } else if updateResult == "failed" {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 14))
                                    .foregroundColor(.red)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 14))
                                    .foregroundColor(isUpdateHovered ? .blue : .secondary.opacity(0.6))
                            }
                        }
                        .buttonStyle(.plain)
                        .scaleEffect(isUpdateHovered ? 1.15 : (isUpdatePressed ? 0.85 : 1.0))
                        .animation(.spring(response: 0.2, dampingFraction: 0.6), value: isUpdatePressed)
                        .animation(.spring(response: 0.2, dampingFraction: 0.6), value: isUpdateHovered)
                        .onHover { hovering in
                            isUpdateHovered = hovering
                            if hovering { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                        }
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { _ in isUpdatePressed = true }
                                .onEnded { _ in isUpdatePressed = false }
                        )
                        .disabled(isUpdating)
                        .help(Text("更新技能"))
                        .accessibilityLabel(Text("更新技能"))
                        .accessibilityHint(Text("拉取远端更新并刷新技能"))
                    }
                    
                    // Delete Button
                    Button(action: {
                        triggerHapticFeedback()
                        onRequestDelete(skill)
                    }) {
                        Image(systemName: "trash")
                            .font(.system(size: 14))
                            .foregroundColor(isDeleteHovered ? .red : .secondary.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                    .scaleEffect(isDeleteHovered ? 1.15 : (isDeletePressed ? 0.85 : 1.0))
                    .animation(.spring(response: 0.2, dampingFraction: 0.6), value: isDeletePressed)
                    .animation(.spring(response: 0.2, dampingFraction: 0.6), value: isDeleteHovered)
                    .onHover { hovering in
                        isDeleteHovered = hovering
                        if hovering { NSCursor.pointingHand.push() } else { NSCursor.pop() }
                    }
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { _ in isDeletePressed = true }
                            .onEnded { _ in isDeletePressed = false }
                    )
                    .help(Text("删除技能"))
                    .accessibilityLabel(Text("删除技能"))
                    .accessibilityHint(Text("删除该技能目录"))
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: AgentLayout.listRowHeight)
        .background(isItemHovering ? Color.primary.opacity(0.03) : Color.clear)
        .contentShape(Rectangle())
        .zIndex(isItemHovering ? 1 : 0)
        .onHover { hovering in
            isItemHovering = hovering
            if hovering { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
    }
    
    private var isGlobalSkill: Bool {
        skill.installScope.isGlobal
    }
    
    private func updateGitRepo() {
        isUpdating = true
        updateResult = nil
        onUpdateGitRepo(skill) { result in
            isUpdating = false
            switch result {
            case .success:
                updateResult = "success"
            case .failure(let error):
                updateResult = "failed"
                diagLog(
                    "skill update failed name=\(skill.name): "
                        + error.localizedDescription
                )
            }

            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if updateResult == "success" || updateResult == "failed" {
                    updateResult = nil
                }
            }
        }
    }
}

struct AgentSkillIcon: View {
    let platform: AgentPlatform
    let isEnabled: Bool
    let isLoading: Bool
    let action: () -> Void
    @State private var isPressed = false
    @State private var isHovered = false

    private var agentColor: Color {
        platform.accentColor
    }

    private var displayName: String {
        platform.displayName
    }

    private var baseScale: CGFloat {
        platform.logoScale
    }

    private var hintText: String {
        if isLoading {
            return "\(displayName)：正在更新"
        }
        return "\(displayName)：\(isEnabled ? "关闭技能" : "启用技能")"
    }
    
    private func triggerHapticFeedback() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
    }
    
    var body: some View {
        Button(action: {
            triggerHapticFeedback()
            action()
        }) {
            Group {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.65)
                } else {
                    AgentLogoView(name: displayName, color: agentColor)
                        .opacity(
                            isEnabled ? 1.0 : (isHovered ? 0.6 : 0.3)
                        )
                        .scaleEffect(
                            isHovered ? (1.1 * baseScale) : baseScale
                        )
                        .animation(
                            .spring(response: 0.2, dampingFraction: 0.6),
                            value: isHovered
                        )
                }
            }
            .frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
        .frame(width: 28, height: 28)
        .contentShape(Rectangle())
        .overlay(alignment: .top) {
            if isHovered {
                HoverHintBubble(text: hintText)
                    .offset(y: -40)
            }
        }
        .zIndex(isHovered ? 2 : 0)
        .scaleEffect(isPressed ? 0.9 : 1.0)
        .animation(.spring(response: 0.2, dampingFraction: 0.6), value: isPressed)
        .onHover { hovering in
            isHovered = hovering
            if hovering { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in isPressed = true }
                .onEnded { _ in isPressed = false }
        )
        .accessibilityLabel(Text("\(displayName) 技能开关"))
        .accessibilityHint(Text(isEnabled ? "点击关闭技能" : "点击启用技能"))
    }
}

struct HoverHintBubble: View {
    let text: String
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        Text(text)
            .font(AgentTypography.font(size: 11, weight: .medium))
            .foregroundColor(.primary)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                colorScheme == .light
                    ? Color.white
                    : Color(nsColor: .controlBackgroundColor)
            )
            .cornerRadius(8)
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.1),
                radius: 10,
                y: 4
            )
            .fixedSize()
            .allowsHitTesting(false)
    }
}

struct SkillDeleteConfirmationDialog: View {
    let skill: SkillData
    let isDeleting: Bool
    let errorMessage: String?
    let onCancel: () -> Void
    let onConfirm: () -> Void
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("删除技能")
                    .font(AgentTypography.pageTitle)
                    .foregroundColor(.primary)

                Text(skill.name)
                    .font(AgentTypography.pageTitle)
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer()
            }

            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.red)
                    .padding(.top, 1)

                Text(
                    "此操作会移除该技能在当前管理主机上的目录、"
                        + "平台链接及关联配置，且无法撤销；"
                        + "如需恢复，需要重新安装或重新迁移。"
                )
                    .font(AgentTypography.metadata)
                    .foregroundColor(.secondary)
                    .lineSpacing(3)
            }
            .padding(10)
            .background(Color.red.opacity(0.08))
            .cornerRadius(10)

            if let errorMessage, !errorMessage.isEmpty {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "xmark.octagon.fill")
                        .foregroundColor(.red)
                        .padding(.top, 1)

                    Text(errorMessage)
                        .font(AgentTypography.metadata)
                        .foregroundColor(.red)
                        .lineSpacing(3)
                }
                .padding(10)
                .background(Color.red.opacity(0.08))
                .cornerRadius(10)
            }

            HStack(spacing: 10) {
                Spacer()

                Button("取消", action: onCancel)
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(isDeleting)

                Button(action: onConfirm) {
                    if isDeleting {
                        ProgressView()
                            .controlSize(.small)
                            .frame(minWidth: 84)
                    } else {
                        Text("删除技能")
                            .frame(minWidth: 84)
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(.red)
                .disabled(isDeleting)
            }
        }
        .padding(24)
        .frame(width: 440)
        .background(
            colorScheme == .light
                ? Color.white
                : Color(nsColor: .controlBackgroundColor)
        )
        .cornerRadius(16)
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.32 : 0.14),
            radius: 24,
            y: 12
        )
    }
}

// Removing SidebarView since it's no longer needed in the new layout

@MainActor
struct MainContentView: View {
    let category: ContentView.Category
    @ObservedObject var store: Store
    let onRequestDeleteSkill: (SkillData) -> Void
    @Environment(\.colorScheme) var colorScheme
    
    var body: some View {
        ScrollView(showsIndicators: false) {
            switch category {
            case .settings:
                SettingsView(store: store)
                    .padding(.top, 16)
            case .prompts:
                PromptsGridView(store: store)
                    .padding(.horizontal, 32)
                    .padding(.vertical, 24)
            case .hooks:
                HooksGridView(store: store)
            case .mcp:
                RealMCPsGridView(store: store)
            case .plugins:
                PluginsGridView(store: store)
            case .skills:
                SkillsGridView(
                    store: store,
                    onRequestDeleteSkill: onRequestDeleteSkill
                )
            case .environment:
                EnvironmentView(store: store)
            }
        }
        .background(colorScheme == .light ? Color.white : Color(nsColor: .windowBackgroundColor))
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.primary.opacity(0.05), lineWidth: 1)
        )
    }
}

extension View {
    func border(width: CGFloat, edges: [Edge], color: Color) -> some View {
        overlay(EdgeBorder(width: width, edges: edges).foregroundColor(color))
    }
}

extension Color {
    static let separatorColor = Color(nsColor: .separatorColor)
}

struct EdgeBorder: Shape {
    var width: CGFloat
    var edges: [Edge]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        for edge in edges {
            var x: CGFloat {
                switch edge {
                case .top, .bottom, .leading: return rect.minX
                case .trailing: return rect.maxX - width
                }
            }

            var y: CGFloat {
                switch edge {
                case .top, .leading, .trailing: return rect.minY
                case .bottom: return rect.maxY - width
                }
            }

            var w: CGFloat {
                switch edge {
                case .top, .bottom: return rect.width
                case .leading, .trailing: return width
                }
            }

            var h: CGFloat {
                switch edge {
                case .top, .bottom: return width
                case .leading, .trailing: return rect.height
                }
            }
            path.addRect(CGRect(x: x, y: y, width: w, height: h))
        }
        return path
    }
}

// MARK: - Custom Git Components
struct CustomGitBranchIcon: View {
    var color: Color = .primary
    
    var body: some View {
        Canvas { context, size in
            let lineWidth: CGFloat = 1.5
            let dotRadius: CGFloat = 2.0
            
            // X coordinates
            let trunkX = size.width * 0.35
            let branchX = size.width * 0.75
            
            // Y coordinates
            let topY = size.height * 0.2
            let bottomY = size.height * 0.8
            let branchY = size.height * 0.35
            
            // 1. Draw trunk line
            var trunkPath = Path()
            trunkPath.move(to: CGPoint(x: trunkX, y: topY))
            trunkPath.addLine(to: CGPoint(x: trunkX, y: bottomY))
            context.stroke(trunkPath, with: .color(color), lineWidth: lineWidth)
            
            // 2. Draw branch line
            var branchPath = Path()
            branchPath.move(to: CGPoint(x: trunkX, y: bottomY - dotRadius))
            branchPath.addCurve(
                to: CGPoint(x: branchX, y: branchY + dotRadius),
                control1: CGPoint(x: trunkX, y: size.height * 0.5),
                control2: CGPoint(x: branchX, y: size.height * 0.6)
            )
            context.stroke(branchPath, with: .color(color), lineWidth: lineWidth)
            
            // 3. Draw dots
            let dots = [
                CGPoint(x: trunkX, y: topY),
                CGPoint(x: trunkX, y: bottomY),
                CGPoint(x: branchX, y: branchY)
            ]
            
            for dot in dots {
                let dotRect = CGRect(
                    x: dot.x - dotRadius,
                    y: dot.y - dotRadius,
                    width: dotRadius * 2,
                    height: dotRadius * 2
                )
                context.fill(Path(ellipseIn: dotRect), with: .color(color))
            }
        }
    }
}

struct GitRepoButton: View {
    let url: URL
    @State private var isHovered = false
    
    // Official Git color #F05032
    let gitColor = Color(red: 0.94, green: 0.31, blue: 0.20)
    
    var body: some View {
        Button(action: { NSWorkspace.shared.open(url) }) {
            CustomGitBranchIcon(color: gitColor)
                .frame(width: 14, height: 14)
                .scaleEffect(isHovered ? 1.15 : 1.0)
                .opacity(isHovered ? 1.0 : 0.8)
                .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isHovered)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHovered = hovering
            if hovering {
                NSCursor.pointingHand.push()
            } else {
                NSCursor.pop()
            }
        }
        .help("打开代码仓库: \(url.absoluteString)")
    }
}
