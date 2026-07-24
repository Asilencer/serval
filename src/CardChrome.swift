import SwiftUI
import AppKit

enum AppPalette {
    static let accent = Color(red: 0.30, green: 0.45, blue: 0.92)
    static let remote = Color(red: 0.12, green: 0.62, blue: 0.58)
    static let accentSoft = Color(red: 0.48, green: 0.58, blue: 1.0)
}

enum AgentTypography {
    static let pageTitle = font(size: 20, weight: .bold)
    static let menuTitle = font(size: 15, weight: .medium)
    static let sectionTitle = font(size: 15, weight: .semibold)
    static let itemTitle = font(size: 14, weight: .semibold)
    static let body = font(size: 13)
    static let metadata = font(size: 12, weight: .medium)
    static let code = font(size: 12)
    static let badge = font(size: 11.5, weight: .semibold)

    static func font(
        size: CGFloat,
        weight: NSFont.Weight = .regular
    ) -> Font {
        let usesBoldFace = weight.rawValue >= NSFont.Weight.semibold.rawValue
        let latinName = usesBoldFace
            ? "ComicShannsMonoNF-Bold"
            : "ComicShannsMonoNF-Regular"
        let hanName = usesBoldFace ? "HannotateSC-W7" : "HannotateSC-W5"
        let descriptor = NSFontDescriptor(name: latinName, size: size)
            .addingAttributes([
                .cascadeList: [NSFontDescriptor(name: hanName, size: size)]
            ])
        let resolvedFont = NSFont(
            descriptor: descriptor,
            size: size
        ) ?? NSFont.systemFont(ofSize: size, weight: weight)
        return Font(resolvedFont)
    }
}

enum AgentLayout {
    static let pageHorizontalPadding: CGFloat = 32
    static let pageVerticalPadding: CGFloat = 24
    static let sectionSpacing: CGFloat = 24
    static let listRowHeight: CGFloat = 68
    static let summaryCardHeight: CGFloat = 64
    static let cardCornerRadius: CGFloat = 12
    static let compactControlWidth: CGFloat = 34
    static let compactControlHeight: CGFloat = 20
    static let compactControlSpacing: CGFloat = 12
    static let compactControlGroupWidth =
        compactControlWidth * 2 + compactControlSpacing
    static let compactControlTrailingPadding: CGFloat = 8
}

private struct AppSurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat
    let tint: Color
    let isSelected: Bool
    let elevated: Bool

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    colorScheme == .light
                        ? Color.white
                        : Color(nsColor: .controlBackgroundColor)
                    tint.opacity(isSelected ? 0.09 : 0.025)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .stroke(
                        isSelected
                            ? tint.opacity(colorScheme == .light ? 0.34 : 0.48)
                            : Color.primary.opacity(0.07),
                        lineWidth: 1
                    )
            }
            .shadow(
                color: Color.black.opacity(
                    elevated ? (colorScheme == .light ? 0.07 : 0.24) : 0
                ),
                radius: elevated ? 12 : 0,
                y: elevated ? 5 : 0
            )
    }
}

extension View {
    func appSurface(
        cornerRadius: CGFloat = 14,
        tint: Color = AppPalette.accent,
        isSelected: Bool = false,
        elevated: Bool = false
    ) -> some View {
        modifier(
            AppSurfaceModifier(
                cornerRadius: cornerRadius,
                tint: tint,
                isSelected: isSelected,
                elevated: elevated
            )
        )
    }
}

func categoryStrokeColor(
    for category: ContentView.Category,
    isHovering: Bool = false
) -> Color {
    category.color.opacity(isHovering ? 0.16 : 0.08)
}

private struct CategoryCardChromeModifier: ViewModifier {
    let category: ContentView.Category
    let isHovering: Bool

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content
            .background(Color(nsColor: .controlBackgroundColor))
            .cornerRadius(10)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(
                        categoryStrokeColor(for: category, isHovering: isHovering),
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
    }
}

extension View {
    func categoryCardChrome(
        _ category: ContentView.Category,
        isHovering: Binding<Bool>
    ) -> some View {
        modifier(
            CategoryCardChromeModifier(
                category: category,
                isHovering: isHovering.wrappedValue
            )
        )
        .onHover { hovering in
            isHovering.wrappedValue = hovering
        }
    }
}

struct PlatformSectionHeader: View {
    let title: String
    let logoName: String
    let countText: String
    let countTint: Color
    let detailText: String
    let isExpanded: Bool
    let onToggle: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onToggle) {
                HStack(spacing: 16) {
                    AgentLogoView(
                        name: logoName,
                        color: platformAccentColor(for: logoName)
                    )
                    .frame(width: 32, height: 32)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(title)
                            .font(AgentTypography.sectionTitle)
                            .foregroundColor(.primary)

                        HStack(spacing: 8) {
                            Text(countText)
                                .font(AgentTypography.badge)
                                .foregroundColor(countTint)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(countTint.opacity(0.12))
                                .cornerRadius(6)

                            Text("•")
                                .font(AgentTypography.font(size: 8))
                                .foregroundColor(.secondary.opacity(0.8))

                            Text(detailText)
                                .font(AgentTypography.metadata)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }

                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(action: onToggle) {
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.secondary.opacity(0.55))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }
}

struct ConfigurationLoadingView: View {
    let message: String

    var body: some View {
        VStack(spacing: 14) {
            ProgressView()
                .controlSize(.large)
            Text(message)
                .font(AgentTypography.sectionTitle)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 320)
        .padding(.horizontal, 32)
        .padding(.vertical, 24)
    }
}
