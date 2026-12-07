import SwiftUI

/// 开始 / 结束时间的统一编辑控件。目标城市详情与全局工作时间设置共用。
struct WorkHoursInlineEditor: View {
    @Binding private var startMinutes: Int
    @Binding private var endMinutes: Int
    private let showsTitle: Bool
    private let usesCardRowStyle: Bool

    init(
        startMinutes: Binding<Int>,
        endMinutes: Binding<Int>,
        showsTitle: Bool = true,
        usesCardRowStyle: Bool = false
    ) {
        _startMinutes = startMinutes
        _endMinutes = endMinutes
        self.showsTitle = showsTitle
        self.usesCardRowStyle = usesCardRowStyle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsTitle {
                Text(String(localized: "detail.work.dailyHours"))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            VStack(spacing: usesCardRowStyle ? 8 : 4) {
                workHoursRow(
                    label: "detail.work.start",
                    value: validatedStart,
                    range: 0...(MinuteTime.minutesPerDay - MinuteTime.stepMinutes)
                )
                workHoursRow(
                    label: "detail.work.end",
                    value: validatedEnd,
                    range: MinuteTime.stepMinutes...MinuteTime.minutesPerDay
                )
            }

        }
    }

    private var validatedStart: Binding<Int> {
        Binding(
            get: { startMinutes },
            set: { newValue in
                startMinutes = newValue
                if endMinutes <= newValue {
                    endMinutes = min(
                        MinuteTime.minutesPerDay,
                        newValue + MinuteTime.stepMinutes
                    )
                }
            }
        )
    }

    private var validatedEnd: Binding<Int> {
        Binding(
            get: { endMinutes },
            set: { newValue in
                if newValue <= startMinutes {
                    endMinutes = min(
                        MinuteTime.minutesPerDay,
                        startMinutes + MinuteTime.stepMinutes
                    )
                } else {
                    endMinutes = newValue
                }
            }
        )
    }

    private func workHoursRow(
        label: LocalizedStringKey,
        value: Binding<Int>,
        range: ClosedRange<Int>
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text(label)
                .font(usesCardRowStyle ? .subheadline : .caption)
                .foregroundColor(.secondary)

            Spacer(minLength: 8)

            HStack(spacing: 0) {
                Text(MinuteTime.text(value.wrappedValue))
                    .font(usesCardRowStyle
                        ? .system(.title3, design: .rounded).weight(.semibold)
                        : .title3.weight(.semibold))
                    .monospacedDigit()
                    .frame(minWidth: 60, alignment: .trailing)

                timeStepButton(
                    systemName: "minus",
                    isEnabled: value.wrappedValue > range.lowerBound
                ) {
                    adjust(value, in: range, by: -MinuteTime.stepMinutes)
                }

                timeStepButton(
                    systemName: "plus",
                    isEnabled: value.wrappedValue < range.upperBound
                ) {
                    adjust(value, in: range, by: MinuteTime.stepMinutes)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .frame(minHeight: usesCardRowStyle ? 48 : 40)
    }

    private func timeStepButton(
        systemName: String,
        isEnabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(
                    isEnabled ? Color.accentColor : Color.secondary.opacity(0.35)
                )
                .frame(width: 34, height: 34)
                .background(Color(.tertiarySystemFill))
                .clipShape(Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }

    private func adjust(
        _ value: Binding<Int>,
        in range: ClosedRange<Int>,
        by delta: Int
    ) {
        let adjusted = min(
            max(value.wrappedValue + delta, range.lowerBound),
            range.upperBound
        )
        guard adjusted != value.wrappedValue else { return }
        value.wrappedValue = adjusted
    }
}
