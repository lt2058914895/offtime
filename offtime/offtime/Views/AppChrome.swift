import SwiftUI
import Combine

/// 主 Tab 的共享状态。各自定义 Tab 根页面都读取同一份选择，避免系统 Tab 样式随 iOS 版本变化。
@MainActor
final class AppTabRouter: ObservableObject {
    @Published var selection: AppTab

    init(selection: AppTab = .clock) {
        self.selection = selection
    }
}

struct AppTabBar: View {
    @Binding var selection: AppTab
    let isVisible: Bool

    init(selection: Binding<AppTab>, isVisible: Bool = true) {
        _selection = selection
        self.isVisible = isVisible
    }

    private struct Item {
        let tab: AppTab
        let title: String
        let systemImage: String

        var accessibilityIdentifier: String {
            switch tab {
            case .clock: return "mainTab.clock"
            case .converter: return "mainTab.converter"
            case .meeting: return "mainTab.meeting"
            case .settings: return "mainTab.settings"
            }
        }
    }

    private var items: [Item] {
        [
            Item(
                tab: .clock,
                title: String(localized: "tab.clock"),
                systemImage: "clock"
            ),
            Item(
                tab: .converter,
                title: String(localized: "tab.converter"),
                systemImage: "repeat"
            ),
            Item(
                tab: .meeting,
                title: String(localized: "tab.meeting"),
                systemImage: "calendar.badge.clock"
            ),
            Item(
                tab: .settings,
                title: String(localized: "tab.settings"),
                systemImage: "gear"
            )
        ]
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.tab) { item in
                tabButton(item)
            }
        }
        .frame(height: 49)
        .frame(maxWidth: .infinity)
        .background {
            Rectangle()
                .fill(Color(.systemBackground))
                .ignoresSafeArea(edges: .bottom)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mainTabBar")
        .accessibilityHidden(!isVisible)
    }

    private func tabButton(_ item: Item) -> some View {
        let isSelected = selection == item.tab

        return Button {
            guard selection != item.tab else { return }
            Haptics.selection()
            selection = item.tab
        } label: {
            VStack(spacing: 2) {
                tabIcon(item, isSelected: isSelected)
                Text(item.title)
                    .font(.caption2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(item.accessibilityIdentifier)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func tabIcon(_ item: Item, isSelected: Bool) -> some View {
        Image(systemName: item.systemImage)
            .symbolVariant(isSelected ? .fill : .none)
            .font(.system(size: 24, weight: .regular))
    }
}

extension View {
    /// 仅在 Tab 根页面添加自定义 Tab；进入 NavigationStack 子页面后随根内容一起消失。
    func appTabBarInset(selection: Binding<AppTab>?, isVisible: Bool = true) -> some View {
        modifier(AppTabBarInsetModifier(selection: selection, isVisible: isVisible))
    }

    /// 让四个根页面常驻以保留列表和导航状态，但只让当前 Tab 参与显示与交互。
    func appTabPage(isActive: Bool) -> some View {
        opacity(isActive ? 1 : 0)
            .allowsHitTesting(isActive)
            .accessibilityHidden(!isActive)
            .zIndex(isActive ? 1 : 0)
    }
}

private struct AppTabBarInsetModifier: ViewModifier {
    let selection: Binding<AppTab>?
    let isVisible: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if let selection, isVisible {
            content.safeAreaInset(edge: .bottom, spacing: 0) {
                AppTabBar(selection: selection, isVisible: isVisible)
            }
        } else {
            content
        }
    }
}

/// iOS 17 风格的工具栏项：iOS 26 上关闭系统玻璃共享背景，避免出现胶囊按钮。
struct AppToolbarItem<Content: View>: ToolbarContent {
    let placement: ToolbarItemPlacement
    let content: Content

    init(
        placement: ToolbarItemPlacement,
        @ViewBuilder content: () -> Content
    ) {
        self.placement = placement
        self.content = content()
    }

    @ToolbarContentBuilder
    var body: some ToolbarContent {
        if #available(iOS 26.0, *) {
            ToolbarItem(placement: placement) {
                content
            }
            .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: placement) {
                content
            }
        }
    }
}

/// 导航栏图标按钮的统一实现；使用 iOS 17 风格的系统主题色，不添加背景胶囊。
struct AppNavigationIconButton: View {
    let systemImage: String
    let accessibilityLabel: String
    var font: Font = .body.weight(.semibold)
    var foregroundColor: Color = .accentColor
    var accessibilityIdentifier: String?
    var isEnabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(font)
                .foregroundStyle(foregroundColor)
        }
        .disabled(!isEnabled)
        .accessibilityLabel(accessibilityLabel)
        .modifier(OptionalAccessibilityIdentifier(identifier: accessibilityIdentifier))
    }
}

/// 导航栏文字按钮的统一实现，保持系统导航栏原有的字号、颜色和点击反馈。
struct AppNavigationTextButton: View {
    let title: String
    var role: ButtonRole?
    var isEnabled = true
    var accessibilityLabel: String?
    let action: () -> Void

    var body: some View {
        Button(role: role, action: action) {
            Text(title)
                .foregroundStyle(Color.accentColor)
        }
        .disabled(!isEnabled)
        .accessibilityLabel(accessibilityLabel ?? title)
    }
}

/// 导航栏分享按钮的统一实现，保留 ShareLink 的系统分享能力。
struct AppNavigationShareLink: View {
    let item: String
    let accessibilityLabel: String
    var isEnabled = true

    var body: some View {
        ShareLink(item: item) {
            Image(systemName: "square.and.arrow.up")
                .foregroundStyle(Color.accentColor)
        }
        .disabled(!isEnabled)
        .accessibilityLabel(accessibilityLabel)
    }
}

private struct OptionalAccessibilityIdentifier: ViewModifier {
    let identifier: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let identifier {
            content.accessibilityIdentifier(identifier)
        } else {
            content
        }
    }
}
