import SwiftUI
import Combine

/// 主导航的共享状态。iPhone 使用系统 TabView，iPad 使用 NavigationSplitView，二者读取同一份选择。
@MainActor
final class AppTabRouter: ObservableObject {
    @Published var selection: AppTab

    init(selection: AppTab = .clock) {
        self.selection = selection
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
#if compiler(>=6.2)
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
#else
        ToolbarItem(placement: placement) {
            content
        }
#endif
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
