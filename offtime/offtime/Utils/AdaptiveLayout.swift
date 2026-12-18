import SwiftUI
import UIKit

/// 根据详情区域的实际可用宽度决定布局，而不是根据设备型号判断。
enum AppWidthClass: Equatable {
    case compact
    case regular
    case wide

    init(width: CGFloat) {
        if width >= 900 {
            self = .wide
        } else if width >= 600 {
            self = .regular
        } else {
            self = .compact
        }
    }

    var isRegularOrWide: Bool {
        self != .compact
    }

    var isWide: Bool {
        self == .wide
    }
}

/// 全应用共用的页面最大宽度。
enum AppPageWidth {
    /// 所有主页面与二级页面共用。
    static let content: CGFloat = 960
}

/// 区分 iPad / Mac 的宽屏页面规则与 iPhone 原有布局。
enum AppDeviceLayout {
    static var usesTabletLayout: Bool {
        let idiom = UIDevice.current.userInterfaceIdiom
        return idiom == .pad || idiom == .mac
    }
}

/// 为页面内容提供当前容器宽度档位。
struct AppAdaptiveWidth<Content: View>: View {
    private let content: (AppWidthClass) -> Content

    init(@ViewBuilder content: @escaping (AppWidthClass) -> Content) {
        self.content = content
    }

    var body: some View {
        GeometryReader { proxy in
            content(AppWidthClass(width: proxy.size.width))
                .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
}

extension View {
    /// 将页面内容限制在统一的最大宽度内，并在可用空间中水平居中。
    /// `maxWidth` 包含 `horizontalPadding`，避免因修饰顺序不同造成实际内容宽度不一致。
    func appCentered(
        maxWidth: CGFloat,
        iphoneMaxWidth: CGFloat? = nil,
        horizontalPadding: CGFloat = 0
    ) -> some View {
        let resolvedMaxWidth = AppDeviceLayout.usesTabletLayout
            ? maxWidth
            : (iphoneMaxWidth ?? maxWidth)

        return self
            .padding(.horizontal, horizontalPadding)
            .frame(maxWidth: resolvedMaxWidth)
            .frame(maxWidth: .infinity)
    }
}
