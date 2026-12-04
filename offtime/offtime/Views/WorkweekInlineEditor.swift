import SwiftUI

/// 城市详情页内联使用的工作日选择器。
///
/// 不单独弹出二级页面；选择结果直接写回绑定，页面退出时沿用详情页原有保存逻辑。
struct WorkweekInlineEditor: View {
    @Binding private var workweek: Workweek

    private let columns = [
        GridItem(.adaptive(minimum: 64), spacing: 8)
    ]

    init(workweek: Binding<Workweek>) {
        _workweek = workweek
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(WeekdayDisplayOrder.days) { day in
                    dayButton(day)
                }
            }

        }
    }

    private func dayButton(_ day: WorkweekDay) -> some View {
        let isSelected = workweek.contains(day)
        return Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                if isSelected {
                    guard workweek.orderedDays.count > 1 else { return }
                    workweek.remove(day.workweek)
                } else {
                    workweek.insert(day.workweek)
                }
            }
        } label: {
            HStack(spacing: 4) {
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                }
                Text(day.shortLocalizedName)
                    .font(.subheadline.weight(isSelected ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 42)
            .padding(.horizontal, 8)
            .foregroundColor(isSelected ? .white : .secondary)
            .background {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isSelected ? Color.accentColor : Color(.secondarySystemFill))
            }
            .overlay {
                if !isSelected {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color(.separator).opacity(0.18), lineWidth: 0.5)
                }
            }
        }
        .buttonStyle(DayPillButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityLabel(day.shortLocalizedName)
        .accessibilityValue(String(localized: isSelected
            ? "accessibility.selected"
            : "accessibility.unselected"))
    }
}

private struct DayPillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
