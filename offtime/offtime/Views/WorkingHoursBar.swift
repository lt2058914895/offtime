import SwiftUI

/// 工作时段重叠可视化：48 个半小时色条 + 状态文案。
/// 横轴为目标城市 24 小时；绿色段 = 双方均在各自可联系时段，红色竖线 = 目标城市的当前时刻。
struct WorkingHoursBar: View {
    @EnvironmentObject private var appEnvironment: AppEnvironment

    let overlap: WorkingHoursOverlap
    /// 本地时区标识，用于把“下次可联系”格式化为用户所在地的时间。
    let localTimezoneId: String

    /// 当前时刻在目标城市 24 小时轴上的位置。
    private var currentHourValue: Double {
        overlap.currentAxisHour
    }

    /// 把下一个重叠起点格式化为本地时间；未来日期展示真实星期/日期。
    private func nextOverlapText(_ date: Date) -> String {
        guard let localTimezone = TimeZone(identifier: localTimezoneId) else {
            return ""
        }
        return DateDisplayFormat.relativeDateTime(
            date,
            relativeTo: Date(),
            timezone: localTimezone,
            use24Hour: appEnvironment.settings.use24Hour
        )
    }

    private var statusText: String {
        if overlap.isCurrentlyOverlapping {
            return String(localized: "clock.working.now")
        }
        if let next = overlap.nextOverlapDate {
            return nextOverlapText(next)
        }
        return String(localized: "clock.working.none")
    }

    var body: some View {
        HStack(spacing: 8) {
            Canvas { context, size in
                let segmentCount = max(overlap.halfHourlyOverlap.count, 1)
                let segW = size.width / CGFloat(segmentCount)
                let h = size.height
                for segment in 0..<segmentCount {
                    let x = CGFloat(segment) * segW
                    let rect = CGRect(x: x, y: 0, width: max(segW - 1, 1), height: h)
                    let color: Color = overlap.halfHourlyOverlap[segment] ? .green : Color(.systemGray5)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(color))
                }
                // "现在"标记
                let nowX = CGFloat(currentHourValue) / 24 * size.width
                let marker = CGRect(x: nowX - 1, y: -1.5, width: 2, height: h + 3)
                context.fill(Path(roundedRect: marker, cornerRadius: 1), with: .color(.red))
            }
            .frame(height: 6)

            HStack(spacing: 2) {
                Image(systemName: overlap.isCurrentlyOverlapping ? "phone.fill" : "phone")
                    .font(.system(size: 9))
                Text(statusText)
            }
            .font(.caption2.weight(.semibold))
            .foregroundColor(overlap.isCurrentlyOverlapping ? .green : .secondary)
            .lineLimit(1)
        }
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        if overlap.isCurrentlyOverlapping {
            return String(localized: "clock.working.now")
        }
        if let next = overlap.nextOverlapDate {
            return String(format: String(localized: "clock.working.next"), nextOverlapText(next))
        }
        return String(localized: "clock.working.none")
    }
}
