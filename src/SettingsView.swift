import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: Store
    
    var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            VStack(alignment: .leading, spacing: 16) {
                Text("外观样式")
                    .font(AgentTypography.sectionTitle)
                    .foregroundColor(.primary)
                
                VStack(spacing: 12) {
                    SettingRow {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("应用主题")
                                .font(AgentTypography.itemTitle)
                            Text("强制指定应用的整体色彩风格。")
                                .font(AgentTypography.body)
                                .foregroundColor(.secondary)
                        }
                    } control: {
                        ThemeSelector(selection: $store.theme)
                    }
                    .appSurface(cornerRadius: 12)
                }
            }

            ServerManagementView(store: store)

            Spacer()
        }
        .padding(.horizontal, 32)
        .padding(.bottom, 40)
    }
}

private struct ThemeSelector: View {
    @Binding var selection: AppTheme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppTheme.allCases) { theme in
                Button {
                    selection = theme
                } label: {
                    Text(theme.rawValue)
                        .font(AgentTypography.badge)
                        .foregroundStyle(
                            selection == theme ? Color.white : Color.secondary
                        )
                        .frame(
                            width: AgentLayout.compactControlGroupWidth / 2,
                            height: AgentLayout.compactControlHeight
                        )
                        .background(
                            selection == theme
                                ? AppPalette.accent
                                : Color.clear
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(theme.rawValue)
                .accessibilityAddTraits(
                    selection == theme ? .isSelected : []
                )
            }
        }
        .frame(
            width: AgentLayout.compactControlGroupWidth,
            height: AgentLayout.compactControlHeight
        )
        .background(Color.primary.opacity(0.055))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay {
            RoundedRectangle(cornerRadius: 6)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }
}

struct SettingRow<Content: View, Control: View>: View {
    let content: Content
    let control: Control
    
    init(@ViewBuilder content: () -> Content, @ViewBuilder control: () -> Control) {
        self.content = content()
        self.control = control()
    }
    
    var body: some View {
        HStack(alignment: .center) {
            content
            Spacer(minLength: 40)
            control
        }
        .frame(maxWidth: .infinity)
        .padding(.leading, 16)
        .padding(.trailing, AgentLayout.compactControlTrailingPadding)
        .padding(.vertical, 16)
    }
}
