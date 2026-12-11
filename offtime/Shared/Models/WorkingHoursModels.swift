import Foundation

/// 工作时段重叠计算结果：以目标城市 24 小时为轴。
struct WorkingHoursOverlap: Equatable {
    /// 48 个目标城市半小时槽（0–47），标记每个槽位是否双方均在各自工作日和工作时段。
    /// 这是“今天”的绝对日期结果；提醒模板不要直接复用它。
    let halfHourlyOverlap: [Bool]
    /// 兼容旧界面/测试：任一半小时槽可联系即视为该小时有重叠。
    var hourlyOverlap: [Bool] {
        (0..<24).map { hour in
            halfHourlyOverlap[hour * 2] || halfHourlyOverlap[hour * 2 + 1]
        }
    }
    /// 当前时刻是否处于重叠时段。
    let isCurrentlyOverlapping: Bool
    /// 下一个重叠起点的绝对时间（最多检查未来 8 个自然日），nil 表示没有找到。
    let nextOverlapDate: Date?
    /// 当前时刻在目标城市 24 小时轴上的位置（含分钟小数），用于色条“现在”标记。
    let currentAxisHour: Double
}
