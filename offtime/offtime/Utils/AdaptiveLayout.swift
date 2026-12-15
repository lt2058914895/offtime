import SwiftUI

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
    /// 将内容限制在最大宽度内，并在可用空间中水平居中。
    func appCentered(
        maxWidth: CGFloat,
        horizontalPadding: CGFloat = 0
    ) -> some View {
        self
            .frame(maxWidth: maxWidth)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, horizontalPadding)
    }
}
