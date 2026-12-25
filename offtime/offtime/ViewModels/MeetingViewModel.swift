import Foundation
import Combine
import SwiftUI

enum MeetingDateAvailabilityStatus: Equatable {
    case allContactable
    case needsCoordination
    case unavailable
}

struct MeetingDateAvailability: Identifiable, Equatable {
    let date: Date
    let allContactableWindowCount: Int
    let coordinatedWindowCount: Int
    let nextAllContactableStart: Date?

    var id: Date { date }

    var status: MeetingDateAvailabilityStatus {
        if allContactableWindowCount > 0 {
            return .allContactable
        }
        if coordinatedWindowCount > 0 {
            return .needsCoordination
        }
        return .unavailable
    }
}

enum MeetingCurrentContactStatus: Equatable {
    case availableNow
    case next(Date)
    case unavailable
}

@MainActor
final class MeetingViewModel: ObservableObject {
    @Published var participants: [MeetingParticipant] = []
    @Published var selectedIDs: Set<String> = []
    @Published var localTimezoneId: String = TimeZone.autoupdatingCurrent.identifier
    @Published var currentDate: Date = Date()
    /// 会议日期（本地自然日）
    @Published var meetingDate: Date
    /// 开启“自动避开已有日程”后，由页面汇总的应用内与系统日历忙碌区间。
    @Published var busyIntervals: [MeetingBusyInterval] = []

    private let timezoneService: TimezoneService

    private static let lastSelectedIDsKey = "meeting_lastSelectedParticipantIDs"

    private struct DateAvailabilitySourceKey: Equatable {
        let localTimezoneId: String
        let participants: [MeetingParticipant]
        let busyIntervals: [MeetingBusyInterval]
    }

    private struct DateAvailabilityCache {
        let sourceKey: DateAvailabilitySourceKey
        let today: Date
        var todayReferenceDate: Date?
        var values: [Date: MeetingDateAvailability]
    }

    private var cachedDateAvailability: DateAvailabilityCache?

    init() {
        self.timezoneService = .shared

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let today = calendar.startOfDay(for: Date())
        self.meetingDate = today
    }

    var selectedParticipants: [MeetingParticipant] {
        participants.filter { selectedIDs.contains($0.id) }
    }

    var overlap: MeetingOverlap {
        MeetingPlannerService.hourlyOverlap(
            participants: selectedParticipants,
            localTimezoneId: localTimezoneId,
            date: currentDate
        )
    }

    /// 所选日期的共同窗口（已按「全员工作 > 非工作时间城市少 > 睡眠城市少」排序）
    var windows: [MeetingAvailabilityWindow] {
        MeetingPlannerService.availabilityWindows(
            participants: selectedParticipants,
            localTimezoneId: localTimezoneId,
            startDate: meetingDate,
            endDate: meetingDate,
            date: currentDate,
            busyIntervals: busyIntervals
        )
    }

    /// 横向日期条可选的自然日（今天起 14 天，按本地时区）
    var dateOptions: [Date] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: localTimezoneId) ?? .current
        let today = calendar.startOfDay(for: currentDate)
        return (0..<14).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
    }

    /// 横向日期条中每一天的轻量可用性摘要。
    var dateAvailability: [MeetingDateAvailability] {
        let dates = dateOptions
        let availability = allDateAvailability(for: dates)
        return dates.compactMap { availability[$0] }
    }

    /// 精简的即时联系状态，保留“现在能不能聊”的信息，不展示全天色条。
    var currentContactStatus: MeetingCurrentContactStatus {
        if overlap.isCurrentlyOverlapping,
           !MeetingPlannerService.isMomentBusy(
               currentDate,
               busyIntervals: busyIntervals
           ) {
            return .availableNow
        }
        if let next = dateAvailability.compactMap(\.nextAllContactableStart).min() {
            return .next(next)
        }
        return .unavailable
    }

    private func allDateAvailability(
        for dates: [Date]
    ) -> [Date: MeetingDateAvailability] {
        let sourceKey = DateAvailabilitySourceKey(
            localTimezoneId: localTimezoneId,
            participants: selectedParticipants,
            busyIntervals: busyIntervals
        )
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: localTimezoneId) ?? .current
        let today = calendar.startOfDay(for: currentDate)

        var cache: DateAvailabilityCache
        if let existing = cachedDateAvailability,
           existing.sourceKey == sourceKey,
           existing.today == today {
            cache = existing
        } else {
            cache = DateAvailabilityCache(
                sourceKey: sourceKey,
                today: today,
                todayReferenceDate: nil,
                values: [:]
            )
        }

        if cache.todayReferenceDate != currentDate {
            cache.values[today] = dateAvailability(
                for: today,
                referenceDate: currentDate
            )
            cache.todayReferenceDate = currentDate
        }

        for date in dates where cache.values[date] == nil {
            let referenceDate = calendar.isDate(date, inSameDayAs: currentDate)
                ? currentDate
                : date
            cache.values[date] = dateAvailability(
                for: date,
                referenceDate: referenceDate
            )
        }

        cachedDateAvailability = cache
        return dates.reduce(into: [Date: MeetingDateAvailability]()) {
            $0[$1] = cache.values[$1]
        }
    }

    private func dateAvailability(
        for date: Date,
        referenceDate: Date
    ) -> MeetingDateAvailability {
        let windows = MeetingPlannerService.availabilityWindows(
            participants: selectedParticipants,
            localTimezoneId: localTimezoneId,
            startDate: date,
            endDate: date,
            date: referenceDate,
            busyIntervals: busyIntervals
        )
        let allContactableWindows = windows.filter { $0.tier == 0 }
        return MeetingDateAvailability(
            date: date,
            allContactableWindowCount: allContactableWindows.count,
            coordinatedWindowCount: windows.count - allContactableWindows.count,
            nextAllContactableStart: allContactableWindows.first?.startDate
        )
    }

    /// 会议日期内全员重叠的最长分钟数（不足会议时长时用于提示）
    var maxOverlapMinutes: Int {
        MeetingPlannerService.maxOverlapMinutes(
            participants: selectedParticipants,
            localTimezoneId: localTimezoneId,
            startDate: meetingDate,
            endDate: meetingDate,
            date: currentDate
        )
    }

    /// 限制最长全员重叠、需要牺牲调整的城市
    var constraints: [MeetingConstraint] {
        MeetingPlannerService.constraintParticipants(
            participants: selectedParticipants,
            localTimezoneId: localTimezoneId,
            startDate: meetingDate,
            endDate: meetingDate,
            date: currentDate
        )
    }

    /// 选中城市的名称（用于保存会议记录）
    var participantNames: [String] {
        selectedParticipants.map(\.cityName)
    }

    /// 选中城市的英文名称（用于保存会议记录）
    var participantEnNames: [String] {
        selectedParticipants.map(\.cityEn)
    }

    /// 选中城市的自定义称呼（用于保存会议记录）
    var participantCustomNames: [String] {
        selectedParticipants.map { $0.customName ?? "" }
    }

    /// 保存最近一次成功添加会议时的参与者选中状态，下次进入会议页时自动恢复。
    func saveSelectedParticipantIDs() {
        let ids = Array(selectedIDs)
        UserDefaults.standard.set(ids, forKey: Self.lastSelectedIDsKey)
    }

    /// 加载上次保存的参与者选中 ID（仅在添加过会议后才有值）。
    private func loadLastSelectedParticipantIDs() -> Set<String>? {
        guard let ids = UserDefaults.standard.stringArray(forKey: Self.lastSelectedIDsKey),
              !ids.isEmpty else {
            return nil
        }
        return Set(ids)
    }

    func loadParticipants(
        localTimezoneId: String,
        localCityName: String?,
        localCityEn: String?,
        localWorkHours: WorkHours = AppSettings.storedLocalWorkHours,
        localWorkdays: Workweek = .default,
        cities: [CityRecordSnapshot] = []
    ) async {
        self.localTimezoneId = localTimezoneId
        normalizeMeetingDateIfNeeded()

        let systemTimezoneName = CurrentLocation.systemTimezoneName(
            for: localTimezoneId
        )
        let localName = localCityName ?? systemTimezoneName
        let localEn = localCityEn ?? systemTimezoneName

        var loaded: [MeetingParticipant] = [
            MeetingParticipant(
                id: "local",
                cityName: localName,
                cityEn: localEn,
                timezoneId: localTimezoneId,
                workStartMinutes: localWorkHours.startMinutes,
                workEndMinutes: localWorkHours.endMinutes,
                workdays: localWorkdays,
                isLocal: true
            )
        ]

        for city in cities {
            loaded.append(
                MeetingParticipant(
                    id: city.id.uuidString,
                    cityName: city.cityName,
                    cityEn: city.cityEn,
                    customName: city.customName,
                    timezoneId: city.timezoneId,
                    workStartMinutes: city.workStartMinutes,
                    workEndMinutes: city.workEndMinutes,
                    workdays: city.workdays,
                    isLocal: false
                )
            )
        }

        // 保持已有勾选（按 id 稳定），并确保默认选中前 3 个
        let validIDs = Set(loaded.map(\.id))
        selectedIDs.formIntersection(validIDs)
        if selectedIDs.isEmpty {
            // 优先恢复上次添加会议时保存的选中状态
            if let savedIDs = loadLastSelectedParticipantIDs() {
                selectedIDs = savedIDs.intersection(validIDs)
            }
            // 如果没有保存记录或保存的 ID 已失效，则默认选中前 3 个
            if selectedIDs.isEmpty {
                let defaultCount = min(loaded.count, 3)
                selectedIDs = Set(loaded.prefix(defaultCount).map(\.id))
            }
        }

        participants = loaded
    }

    /// 会议日期默认从「今天」开始；跨天后自动把已过日期校正到今天。
    func updateCurrentDate(_ date: Date) {
        currentDate = date
        normalizeMeetingDateIfNeeded()
    }

    private func normalizeMeetingDateIfNeeded() {
        guard let today = dateOptions.first else { return }
        if meetingDate < today {
            meetingDate = today
        }
    }

    func toggleParticipant(_ participant: MeetingParticipant) {
        if selectedIDs.contains(participant.id) {
            selectedIDs.remove(participant.id)
        } else {
            selectedIDs.insert(participant.id)
        }
    }

    var localParticipant: MeetingParticipant? {
        participants.first { $0.isLocal }
    }

    var targetParticipant: MeetingParticipant? {
        selectedParticipants.first { !$0.isLocal && $0.timezoneId != localTimezoneId }
            ?? selectedParticipants.first { !$0.isLocal }
            ?? localParticipant
    }

    /// 指定开始时刻与时长时，各参与者时区下的起止时间与状态（用于详情弹层）。
    func slotDetail(startDate: Date, durationMinutes: Int, use24Hour: Bool) -> MeetingSlotDetail {
        let endDate = startDate.addingTimeInterval(Double(durationMinutes) * 60)
        let rows = selectedParticipants.map { participant in
            return MeetingSlotRow(
                id: participant.id,
                cityName: participant.cityName,
                cityEn: participant.cityEn,
                customName: participant.customName,
                isLocal: participant.isLocal,
                timeText: formatRange(
                    start: startDate,
                    end: endDate,
                    participant: participant,
                    use24Hour: use24Hour
                ),
                state: MeetingPlannerService.state(of: participant, from: startDate, to: endDate)
            )
        }
        let slot = MeetingSlot(
            startDate: startDate,
            segmentStart: startDate,
            segmentEnd: endDate,
            durationMinutes: durationMinutes,
            workingCount: selectedParticipants.count,
            awakeCount: 0,
            sleepingCount: 0,
            tier: 0
        )
        return MeetingSlotDetail(slot: slot, rows: rows)
    }

    private func formatRange(
        start: Date,
        end: Date,
        participant: MeetingParticipant,
        use24Hour: Bool
    ) -> String {
        guard let participantTimezone = TimeZone(identifier: participant.timezoneId) else {
            return ""
        }
        let range = DateDisplayFormat.timeRange(
            start: start,
            end: end,
            timezone: participantTimezone,
            use24Hour: use24Hour
        )

        guard let localTimezone = TimeZone(identifier: localTimezoneId),
              !participant.isLocal else {
            return range
        }

        var localCalendar = Calendar(identifier: .gregorian)
        localCalendar.timeZone = localTimezone
        var participantCalendar = Calendar(identifier: .gregorian)
        participantCalendar.timeZone = participantTimezone

        // 参考日为会议日期（本地时区），而非边界时刻的本地日
        let referenceDay = dayOrder(
            localCalendar.dateComponents([.year, .month, .day], from: meetingDate)
        )
        let participantDay = dayOrder(
            participantCalendar.dateComponents([.year, .month, .day], from: start)
        )

        if participantDay != referenceDay {
            let dateText = DateDisplayFormat.dateWithWeekday(
                start,
                timezone: participantTimezone
            )
            return "\(dateText) \(range)"
        }
        return range
    }

    /// 将日历日期转为可比较的年月日序号（同日返回相同值，跨时区比较不再受零点时刻影响）。
    private func dayOrder(_ components: DateComponents) -> Int {
        (components.year ?? 0) * 10000 + (components.month ?? 0) * 100 + (components.day ?? 0)
    }
}

struct MeetingSlotDetail: Identifiable {
    let slot: MeetingSlot
    let rows: [MeetingSlotRow]

    var id: String { slot.id }
}

struct MeetingSlotRow: Identifiable {
    let id: String
    let cityName: String
    let cityEn: String
    let customName: String?
    let isLocal: Bool
    let timeText: String
    let state: MeetingParticipantState
}
