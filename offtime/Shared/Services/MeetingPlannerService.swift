import Foundation

enum MeetingPlannerService {
    /// 单个参与者在其本地 24 小时轴上的工作时段（48 个半小时槽）。
    static func halfHourlyWorkingHours(
        participant: MeetingParticipant,
        localTimezoneId: String,
        date: Date = Date()
    ) -> [Bool] {
        guard let timezone = TimeZone(identifier: participant.timezoneId),
              let localTimezone = TimeZone(identifier: localTimezoneId) else {
            return Array(repeating: false, count: MinuteTime.slotCount)
        }

        var localCalendar = Calendar(identifier: .gregorian)
        localCalendar.timeZone = localTimezone
        guard let startOfDay = localCalendar.dateInterval(of: .day, for: date)?.start else {
            return Array(repeating: false, count: MinuteTime.slotCount)
        }

        var participantCalendar = Calendar(identifier: .gregorian)
        participantCalendar.timeZone = timezone
        let workHours = WorkHours(
            startMinutes: participant.workStartMinutes,
            endMinutes: participant.workEndMinutes
        ).sanitized()

        return (0..<MinuteTime.slotCount).map { slot in
            guard let slotDate = MinuteTime.date(
                on: startOfDay,
                minuteOfDay: slot * MinuteTime.stepMinutes,
                calendar: localCalendar
            ) else {
                return false
            }
            let participantMinute = participantCalendar.component(.hour, from: slotDate)
                * MinuteTime.minutesPerHour
                + participantCalendar.component(.minute, from: slotDate)
            return !isSleeping(participant, at: slotDate)
                && participant.workdays.contains(date: slotDate, timeZone: timezone)
                && workHours.contains(participantMinute)
        }
    }

    /// 兼容旧调用：仅当整点两个半小时槽都在工作时段内时才标记该小时。
    static func workingHours(
        participant: MeetingParticipant,
        localTimezoneId: String,
        date: Date = Date()
    ) -> [Bool] {
        let halfHourly = halfHourlyWorkingHours(
            participant: participant,
            localTimezoneId: localTimezoneId,
            date: date
        )
        return (0..<24).map { halfHourly[$0 * 2] && halfHourly[$0 * 2 + 1] }
    }

    static func hourlyOverlap(
        participants: [MeetingParticipant],
        localTimezoneId: String,
        date: Date = Date()
    ) -> MeetingOverlap {
        var localCalendar = Calendar(identifier: .gregorian)
        localCalendar.timeZone = TimeZone(identifier: localTimezoneId) ?? .current

        let currentHour = localCalendar.component(.hour, from: date)
        let currentMinute = localCalendar.component(.minute, from: date)
        let currentHourDouble = Double(currentHour) + Double(currentMinute) / 60.0

        let empty = MeetingOverlap(
            halfHourlyOverlap: Array(repeating: false, count: MinuteTime.slotCount),
            currentLocalHour: currentHourDouble,
            isCurrentlyOverlapping: false
        )

        guard !participants.isEmpty else {
            return empty
        }

        // 任一参与者时区非法时直接返回空结果，避免逐小时计算全部落空造成误判
        guard participants.allSatisfy({ TimeZone(identifier: $0.timezoneId) != nil }),
              let localTimezone = TimeZone(identifier: localTimezoneId) else {
            return empty
        }

        let perParticipantHours = participants.map {
            halfHourlyWorkingHours(participant: $0, localTimezoneId: localTimezone.identifier, date: date)
        }

        var halfHourlyOverlap: [Bool] = []
        halfHourlyOverlap.reserveCapacity(MinuteTime.slotCount)
        for slot in 0..<MinuteTime.slotCount {
            halfHourlyOverlap.append(perParticipantHours.allSatisfy { $0[slot] })
        }
        let isCurrentlyOverlapping = participants.allSatisfy { isWorking($0, at: date) }

        return MeetingOverlap(
            halfHourlyOverlap: halfHourlyOverlap,
            currentLocalHour: currentHourDouble,
            isCurrentlyOverlapping: isCurrentlyOverlapping
        )
    }

    static func windows(
        hourlyOverlap: [Bool],
        localTimezoneId: String,
        date: Date = Date()
    ) -> [MeetingWindow] {
        guard let timezone = TimeZone(identifier: localTimezoneId) else {
            return []
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timezone

        var windows: [MeetingWindow] = []
        var start: Int?

        for hour in 0...24 {
            let isWorking = hour < 24 && hourlyOverlap.indices.contains(hour) && hourlyOverlap[hour]
            if isWorking {
                if start == nil {
                    start = hour
                }
            } else if let windowStart = start {
                windows.append(makeWindow(
                    startHour: windowStart,
                    endHour: hour,
                    calendar: calendar,
                    date: date
                ))
                start = nil
            }
        }

        return windows
            .sorted {
                if $0.durationHours != $1.durationHours {
                    return $0.durationHours > $1.durationHours
                }
                return $0.startHour < $1.startHour
            }
    }

    private static func makeWindow(
        startHour: Int,
        endHour: Int,
        calendar: Calendar,
        date: Date
    ) -> MeetingWindow {
        let startOfDay = calendar.dateInterval(of: .day, for: date)?.start ?? date
        let todayStart = calendar.date(byAdding: .hour, value: startHour, to: startOfDay) ?? date
        let startDate = todayStart > date ? todayStart : todayStart.addingTimeInterval(24 * 60 * 60)

        return MeetingWindow(
            startHour: startHour,
            endHour: endHour,
            durationHours: endHour - startHour,
            startDate: startDate
        )
    }
}

nonisolated struct MeetingBusyScheduleSource: Identifiable, Hashable, Sendable {
    let id: UUID
    let startDate: Date
    let durationMinutes: Int
    let recurrence: MeetingRecurrence?

    init(
        id: UUID,
        startDate: Date,
        durationMinutes: Int,
        recurrence: MeetingRecurrence?
    ) {
        self.id = id
        self.startDate = startDate
        self.durationMinutes = durationMinutes
        self.recurrence = recurrence
    }
}

nonisolated struct MeetingBusyConflictEvaluation: Sendable {
    let candidateIntervals: [MeetingBusyInterval]
    let firstOverlappingSourceID: UUID?
}

nonisolated enum MeetingBusyIntervalCalculator {
    static func intervals(
        for sources: [MeetingBusyScheduleSource],
        from startDate: Date,
        to endDate: Date
    ) -> [MeetingBusyInterval] {
        sources
            .flatMap { intervals(for: $0, from: startDate, to: endDate) }
            .sorted(by: intervalSort)
    }

    static func intervals(
        for source: MeetingBusyScheduleSource,
        from startDate: Date,
        to endDate: Date
    ) -> [MeetingBusyInterval] {
        guard source.durationMinutes > 0, startDate < endDate else { return [] }

        let duration = Double(source.durationMinutes) * 60
        return MeetingRecurrenceCalculator.occurrenceStarts(
            startDate: source.startDate,
            durationMinutes: source.durationMinutes,
            recurrence: source.recurrence,
            after: startDate,
            before: endDate,
            limit: 256
        )
        .compactMap { occurrenceStart in
            let occurrenceEnd = occurrenceStart.addingTimeInterval(duration)
            let clippedStart = max(occurrenceStart, startDate)
            let clippedEnd = min(occurrenceEnd, endDate)
            guard clippedEnd > clippedStart else { return nil }
            return MeetingBusyInterval(
                id: "\(source.id.uuidString)-\(Int(occurrenceStart.timeIntervalSince1970))",
                startDate: clippedStart,
                endDate: clippedEnd
            )
        }
        .sorted(by: intervalSort)
    }

    static func evaluate(
        candidate: MeetingBusyScheduleSource,
        against sources: [MeetingBusyScheduleSource],
        from startDate: Date,
        to endDate: Date
    ) -> MeetingBusyConflictEvaluation {
        let candidateIntervals = intervals(
            for: candidate,
            from: startDate,
            to: endDate
        )
        guard !candidateIntervals.isEmpty else {
            return MeetingBusyConflictEvaluation(
                candidateIntervals: [],
                firstOverlappingSourceID: nil
            )
        }
        guard let queryStart = candidateIntervals.first?.startDate,
              let queryEnd = candidateIntervals.map(\.endDate).max(),
              queryStart < queryEnd else {
            return MeetingBusyConflictEvaluation(
                candidateIntervals: [],
                firstOverlappingSourceID: nil
            )
        }

        for source in sources {
            let sourceIntervals = intervals(
                for: source,
                from: queryStart,
                to: queryEnd
            )
            if overlaps(candidateIntervals, sourceIntervals) {
                return MeetingBusyConflictEvaluation(
                    candidateIntervals: candidateIntervals,
                    firstOverlappingSourceID: source.id
                )
            }
        }

        return MeetingBusyConflictEvaluation(
            candidateIntervals: candidateIntervals,
            firstOverlappingSourceID: nil
        )
    }

    static func overlaps(
        _ lhs: [MeetingBusyInterval],
        _ rhs: [MeetingBusyInterval]
    ) -> Bool {
        var lhsIndex = 0
        var rhsIndex = 0

        while lhsIndex < lhs.count, rhsIndex < rhs.count {
            let left = lhs[lhsIndex]
            let right = rhs[rhsIndex]
            if left.endDate <= right.startDate {
                lhsIndex += 1
            } else if right.endDate <= left.startDate {
                rhsIndex += 1
            } else {
                return true
            }
        }
        return false
    }

    private static func intervalSort(
        _ lhs: MeetingBusyInterval,
        _ rhs: MeetingBusyInterval
    ) -> Bool {
        if lhs.startDate != rhs.startDate {
            return lhs.startDate < rhs.startDate
        }
        if lhs.endDate != rhs.endDate {
            return lhs.endDate < rhs.endDate
        }
        return lhs.id < rhs.id
    }
}

// MARK: - 推荐档期（打分排序）

extension MeetingPlannerService {
    /// 硬性判定所有城市本地的固定免打扰窗口。
    private static let sleepStartHour = 23
    private static let sleepEndHour = 7

    private static func isSleeping(
        _ participant: MeetingParticipant,
        at date: Date
    ) -> Bool {
        guard let timezone = TimeZone(identifier: participant.timezoneId) else {
            return false
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timezone
        let hour = calendar.component(.hour, from: date)
        let minute = calendar.component(.minute, from: date)
        let minutes = hour * 60 + minute

        let sleepStart = Self.sleepStartHour * 60
        let sleepEnd = Self.sleepEndHour * 60
        guard sleepStart != sleepEnd else { return false }

        if sleepStart < sleepEnd {
            return minutes >= sleepStart && minutes < sleepEnd
        }
        return minutes >= sleepStart || minutes < sleepEnd
    }

    /// 参与者在指定绝对时刻的状态（按其自身时区判断）
    static func state(of participant: MeetingParticipant, at date: Date) -> MeetingParticipantState {
        if isWorking(participant, at: date) {
            return .working
        }
        if isSleeping(participant, at: date) {
            return .sleeping
        }
        return .awake
    }

    /// 参与者在 [startDate, endDate) 整段区间内的最差状态：
    /// 任一时间点处于固定免打扰时段 → 睡眠；否则不在工作时间 → 非工作时间；全程在工作时间 → 工作中。
    static func state(
        of participant: MeetingParticipant,
        from startDate: Date,
        to endDate: Date
    ) -> MeetingParticipantState {
        guard endDate > startDate else {
            return state(of: participant, at: startDate)
        }
        var result: MeetingParticipantState = .working
        var cursor = startDate
        while cursor < endDate {
            let current: MeetingParticipantState
            if isWorking(participant, at: cursor) {
                current = .working
            } else if isSleeping(participant, at: cursor) {
                current = .sleeping
            } else {
                current = .awake
            }
            if current == .sleeping { return .sleeping }
            if current == .awake { result = .awake }
            cursor = cursor.addingTimeInterval(60)
        }
        return result
    }

    private static func isWorking(
        _ participant: MeetingParticipant,
        at date: Date
    ) -> Bool {
        guard let timezone = TimeZone(identifier: participant.timezoneId) else {
            return false
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timezone
        let minutes = calendar.component(.hour, from: date) * 60
            + calendar.component(.minute, from: date)
        return !isSleeping(participant, at: date)
            && participant.workdays.contains(date: date, timeZone: timezone)
            && minutes >= participant.workStartMinutes
            && minutes < participant.workEndMinutes
    }

    /// 将连续状态时段分割后生成候选档期，并按
    /// 「全员工作 > 非工作时间城市更少 > 睡眠城市更少 > 时间更早」排序。
    /// 已过时刻会被跳过，因此结果里的 startDate 恒为未来时间。
    static func recommendedSlots(
        participants: [MeetingParticipant],
        localTimezoneId: String,
        durationMinutes: Int,
        startDate: Date,
        endDate: Date,
        date: Date = Date(),
        stepMinutes: Int = 30
    ) -> [MeetingSlot] {
        guard let localTimezone = TimeZone(identifier: localTimezoneId),
              !participants.isEmpty,
              durationMinutes > 0,
              endDate >= startDate,
              stepMinutes > 0 else {
            return []
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = localTimezone
        guard let rangeStart = calendar.dateInterval(of: .day, for: startDate)?.start,
              let rangeEnd = calendar.dateInterval(of: .day, for: endDate)?.start else {
            return []
        }

        var slots: [MeetingSlot] = []
        let rangeEndDate = calendar.date(byAdding: .day, value: 1, to: rangeEnd) ?? rangeEnd
        let boundaries = statusSegmentBoundaries(
            participants: participants,
            localTimezoneId: localTimezoneId,
            rangeStart: rangeStart,
            rangeEnd: rangeEnd
        )

        for index in 0..<max(0, boundaries.count - 1) {
            let segmentStart = max(boundaries[index], rangeStart)
            let segmentEnd = min(boundaries[index + 1], rangeEndDate)
            let segmentDuration = segmentEnd.timeIntervalSince(segmentStart)
            guard segmentDuration >= Double(durationMinutes) * 60 else { continue }

            let midpoint = segmentStart.addingTimeInterval(segmentDuration / 2)
            var working = 0
            var awake = 0
            var sleeping = 0
            for participant in participants {
                let participantState = state(of: participant, at: midpoint)
                switch participantState {
                case .working: working += 1
                case .awake: awake += 1
                case .sleeping: sleeping += 1
                }
            }

            let tier: Int = working == participants.count ? 0 : (sleeping == 0 ? 1 : 2)
            var offset = MinuteTime.minutesUntilNextSlot(
                from: segmentStart,
                calendar: calendar
            )
            while true {
                guard let slotStart = MinuteTime.date(
                    byAddingWallClockMinutes: offset,
                    to: segmentStart,
                    calendar: calendar
                ) else {
                    offset += stepMinutes
                    continue
                }
                guard slotStart.addingTimeInterval(Double(durationMinutes) * 60) <= segmentEnd else {
                    break
                }
                if slotStart > date {
                    slots.append(MeetingSlot(
                        startDate: slotStart,
                        segmentStart: segmentStart,
                        segmentEnd: segmentEnd,
                        durationMinutes: durationMinutes,
                        workingCount: working,
                        awakeCount: awake,
                        sleepingCount: sleeping,
                        tier: tier
                    ))
                }
                offset += stepMinutes
            }
        }

        return slots.sorted {
            if $0.tier != $1.tier { return $0.tier < $1.tier }
            if $0.sleepingCount != $1.sleepingCount { return $0.sleepingCount < $1.sleepingCount }
            if $0.awakeCount != $1.awakeCount { return $0.awakeCount < $1.awakeCount }
            return $0.startDate < $1.startDate
        }
    }

    /// 先生成不依赖会议时长的共同窗口，供页面展示完整可用区间。
    static func availabilityWindows(
        participants: [MeetingParticipant],
        localTimezoneId: String,
        startDate: Date,
        endDate: Date,
        date: Date = Date(),
        busyIntervals: [MeetingBusyInterval] = []
    ) -> [MeetingAvailabilityWindow] {
        let baseWindows = slotGroups(from: recommendedSlots(
            participants: participants,
            localTimezoneId: localTimezoneId,
            durationMinutes: MinuteTime.stepMinutes,
            startDate: startDate,
            endDate: endDate,
            date: date
        )).map {
            MeetingAvailabilityWindow(
                startDate: $0.startDate,
                endDate: $0.endDate,
                tier: $0.tier,
                workingCount: $0.workingCount,
                awakeCount: $0.awakeCount,
                sleepingCount: $0.sleepingCount
            )
        }

        let mergedBusyRanges = mergedBusyRanges(busyIntervals)
        guard !mergedBusyRanges.isEmpty else {
            return baseWindows
        }

        let minimumMeetingDuration = Double(MinuteTime.stepMinutes) * 60
        var windows: [MeetingAvailabilityWindow] = []
        for window in baseWindows {
            let freeRanges = freeRanges(
                in: window.startDate..<window.endDate,
                excluding: mergedBusyRanges
            )
            for freeRange in freeRanges {
                guard let range = alignedFreeRange(
                    from: freeRange.start,
                    to: freeRange.end,
                    timezoneId: localTimezoneId
                ), range.duration >= minimumMeetingDuration else {
                    continue
                }
                windows.append(
                    MeetingAvailabilityWindow(
                        startDate: range.start,
                        endDate: range.end,
                        tier: window.tier,
                        workingCount: window.workingCount,
                        awakeCount: window.awakeCount,
                        sleepingCount: window.sleepingCount
                    )
                )
            }
        }
        return windows.sorted {
            if $0.tier != $1.tier { return $0.tier < $1.tier }
            if $0.sleepingCount != $1.sleepingCount {
                return $0.sleepingCount < $1.sleepingCount
            }
            if $0.awakeCount != $1.awakeCount {
                return $0.awakeCount < $1.awakeCount
            }
            return $0.startDate < $1.startDate
        }
    }

    /// 窗口内的可选开始时间，按 30 分钟步进且保证完整时长能落在窗口内。
    static func startTimes(
        in window: MeetingAvailabilityWindow,
        durationMinutes: Int,
        localTimezoneId: String,
        busyIntervals: [MeetingBusyInterval] = []
    ) -> [Date] {
        guard let timezone = TimeZone(identifier: localTimezoneId),
              durationMinutes > 0,
              window.endDate > window.startDate else {
            return []
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timezone
        var result: [Date] = []
        var offset = MinuteTime.minutesUntilNextSlot(
            from: window.startDate,
            calendar: calendar
        )
        let duration = Double(durationMinutes) * 60

        while let start = MinuteTime.date(
            byAddingWallClockMinutes: offset,
            to: window.startDate,
            calendar: calendar
        ) {
            let end = start.addingTimeInterval(duration)
            guard end <= window.endDate else { break }
            if !isRangeBusy(
                startDate: start,
                endDate: end,
                busyIntervals: busyIntervals
            ) {
                result.append(start)
            }
            offset += MinuteTime.stepMinutes
        }
        return result
    }

    /// 指定开始时间后，持续到首个冲突前可选的结束时间。
    static func endTimes(
        from startDate: Date,
        in window: MeetingAvailabilityWindow,
        localTimezoneId: String,
        busyIntervals: [MeetingBusyInterval] = []
    ) -> [Date] {
        guard let timezone = TimeZone(identifier: localTimezoneId),
              startDate >= window.startDate,
              startDate < window.endDate else {
            return []
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timezone
        var result: [Date] = []
        var offset = MinuteTime.stepMinutes

        while let end = MinuteTime.date(
            byAddingWallClockMinutes: offset,
            to: startDate,
            calendar: calendar
        ), end <= window.endDate {
            guard !isRangeBusy(
                startDate: startDate,
                endDate: end,
                busyIntervals: busyIntervals
            ) else {
                break
            }
            result.append(end)
            if end == window.endDate {
                break
            }
            offset += MinuteTime.stepMinutes
        }

        if let last = result.last,
           last < window.endDate,
           !isRangeBusy(
               startDate: startDate,
               endDate: window.endDate,
               busyIntervals: busyIntervals
           ) {
            result.append(window.endDate)
        }
        return result
    }

    static func isRangeBusy(
        startDate: Date,
        endDate: Date,
        busyIntervals: [MeetingBusyInterval]
    ) -> Bool {
        guard endDate > startDate else {
            return isMomentBusy(startDate, busyIntervals: busyIntervals)
        }
        return busyIntervals.contains {
            $0.endDate > startDate && $0.startDate < endDate
        }
    }

    static func isMomentBusy(
        _ date: Date,
        busyIntervals: [MeetingBusyInterval]
    ) -> Bool {
        busyIntervals.contains {
            $0.startDate <= date && date < $0.endDate
        }
    }

    static func availableMinutes(
        in window: MeetingAvailabilityWindow,
        localTimezoneId: String,
        busyIntervals: [MeetingBusyInterval]
    ) -> Int {
        let total = window.endDate.timeIntervalSince(window.startDate)
        guard total > 0 else { return 0 }
        let ranges = freeRanges(
            in: window.startDate..<window.endDate,
            excluding: mergedBusyRanges(busyIntervals)
        )
        let seconds = ranges.compactMap {
            alignedFreeRange(
                from: $0.start,
                to: $0.end,
                timezoneId: localTimezoneId
            )?.duration
        }.reduce(0, +)
        return max(Int(seconds / 60), 0)
    }

    private static func mergedBusyRanges(
        _ intervals: [MeetingBusyInterval]
    ) -> [(start: Date, end: Date)] {
        let sorted = intervals
            .filter { $0.endDate > $0.startDate }
            .sorted {
                if $0.startDate != $1.startDate {
                    return $0.startDate < $1.startDate
                }
                return $0.endDate < $1.endDate
            }

        var merged: [(start: Date, end: Date)] = []
        for interval in sorted {
            if let last = merged.last, interval.startDate <= last.end {
                merged[merged.count - 1].end = max(last.end, interval.endDate)
            } else {
                merged.append((interval.startDate, interval.endDate))
            }
        }
        return merged
    }

    private static func freeRanges(
        in window: Range<Date>,
        excluding busyRanges: [(start: Date, end: Date)]
    ) -> [(start: Date, end: Date, duration: TimeInterval)] {
        guard !busyRanges.isEmpty else {
            let duration = window.upperBound.timeIntervalSince(window.lowerBound)
            return duration > 0
                ? [(window.lowerBound, window.upperBound, duration)]
                : []
        }

        var ranges: [(start: Date, end: Date, duration: TimeInterval)] = []
        var cursor = window.lowerBound

        for busy in busyRanges {
            if busy.end <= cursor { continue }
            if busy.start >= window.upperBound { break }

            if busy.start > cursor {
                let end = min(busy.start, window.upperBound)
                let duration = end.timeIntervalSince(cursor)
                if duration > 0 {
                    ranges.append((cursor, end, duration))
                }
            }
            cursor = max(cursor, busy.end)
            if cursor >= window.upperBound { break }
        }

        if cursor < window.upperBound {
            let duration = window.upperBound.timeIntervalSince(cursor)
            ranges.append((cursor, window.upperBound, duration))
        }
        return ranges
    }

    /// 忙碌事件通常不会恰好落在 30 分钟边界上；可用窗口需要向内收敛到业务步进。
    private static func alignedFreeRange(
        from startDate: Date,
        to endDate: Date,
        timezoneId: String
    ) -> (start: Date, end: Date, duration: TimeInterval)? {
        guard let timezone = TimeZone(identifier: timezoneId),
              endDate > startDate else {
            return nil
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timezone
        let leadingMinutes = MinuteTime.minutesUntilNextSlot(
            from: startDate,
            calendar: calendar
        )
        guard let alignedStart = MinuteTime.date(
            byAddingWallClockMinutes: leadingMinutes,
            to: startDate,
            calendar: calendar
        ) else {
            return nil
        }

        let endComponents = calendar.dateComponents(
            [.hour, .minute, .second, .nanosecond],
            from: endDate
        )
        guard let hour = endComponents.hour,
              let minute = endComponents.minute else {
            return nil
        }

        let trailingMinutes = (hour * MinuteTime.minutesPerHour + minute)
            % MinuteTime.stepMinutes
        guard let alignedEnd = MinuteTime.date(
            byAddingWallClockMinutes: -trailingMinutes,
            to: endDate,
            calendar: calendar
        ), alignedEnd > alignedStart else {
            return nil
        }

        return (
            start: alignedStart,
            end: alignedEnd,
            duration: alignedEnd.timeIntervalSince(alignedStart)
        )
    }

    private static func statusSegmentBoundaries(
        participants: [MeetingParticipant],
        localTimezoneId: String,
        rangeStart: Date,
        rangeEnd: Date
    ) -> [Date] {
        guard let localTimezone = TimeZone(identifier: localTimezoneId) else {
            return []
        }

        var localCalendar = Calendar(identifier: .gregorian)
        localCalendar.timeZone = localTimezone
        guard let firstLocalDay = localCalendar.dateInterval(of: .day, for: rangeStart)?.start,
              let lastLocalDay = localCalendar.dateInterval(of: .day, for: rangeEnd)?.start else {
            return []
        }

        let rangeEndDate = localCalendar.date(byAdding: .day, value: 1, to: rangeEnd) ?? rangeEnd
        var boundaries: [Date] = [rangeStart, rangeEndDate]
        for participant in participants {
            guard let timezone = TimeZone(identifier: participant.timezoneId) else { continue }
            var participantCalendar = Calendar(identifier: .gregorian)
            participantCalendar.timeZone = timezone

            let firstParticipantDay = participantCalendar.startOfDay(for: firstLocalDay)
            let lastParticipantDay = participantCalendar.startOfDay(for: lastLocalDay)
            guard var day = participantCalendar.date(byAdding: .day, value: -1, to: firstParticipantDay),
                  let lastDay = participantCalendar.date(byAdding: .day, value: 1, to: lastParticipantDay) else {
                continue
            }
            let boundaryMinutes = [
                0,
                Self.sleepEndHour * MinuteTime.minutesPerHour,
                participant.workStartMinutes,
                participant.workEndMinutes,
                Self.sleepStartHour * MinuteTime.minutesPerHour
            ]

            while day <= lastDay {
                for boundaryMinute in boundaryMinutes {
                    if let boundary = MinuteTime.date(
                        on: day,
                        minuteOfDay: boundaryMinute,
                        calendar: participantCalendar
                    ) {
                        boundaries.append(boundary)
                    }
                }
                guard let nextDay = participantCalendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = nextDay
            }
        }

        var uniqueBoundaries: [Date] = []
        for boundary in boundaries.sorted() where uniqueBoundaries.last != boundary {
            uniqueBoundaries.append(boundary)
        }
        return uniqueBoundaries
    }

    private static let slotStepSeconds = 30 * 60

    /// 将候选开始时间合并为状态时段：时间相邻且级别一致；睡眠/免打扰时段在数量变化时也不拆分。
    static func slotGroups(from slots: [MeetingSlot]) -> [MeetingSlotGroup] {
        let sorted = slots.sorted { $0.startDate < $1.startDate }
        var groups: [MeetingSlotGroup] = []
        var current: [MeetingSlot] = []

        func flush() {
            guard let first = current.first, let last = current.last else { return }
            let endDate = last.segmentEnd
            let sleepingCount = current.map(\.sleepingCount).max() ?? 0
            groups.append(
                MeetingSlotGroup(
                    startDate: first.startDate,
                    endDate: endDate,
                    durationMinutes: first.durationMinutes,
                    tier: first.tier,
                    workingCount: first.workingCount,
                    awakeCount: first.awakeCount,
                    sleepingCount: sleepingCount,
                    optionStartDates: current.map(\.startDate)
                )
            )
            current = []
        }

        for slot in sorted {
            let isAdjacent = current.last.map {
                slot.startDate == $0.startDate.addingTimeInterval(Double(Self.slotStepSeconds))
                    || slot.segmentStart == $0.segmentEnd
            } ?? false
            let sameProfile = current.last.map {
                $0.tier == slot.tier
                    && $0.workingCount == slot.workingCount
                    && $0.awakeCount == slot.awakeCount
                    && $0.sleepingCount == slot.sleepingCount
                    && $0.durationMinutes == slot.durationMinutes
            } ?? false
            let sameQuietHours = current.last?.tier == 2 && slot.tier == 2
            if isAdjacent && (sameProfile || sameQuietHours) {
                current.append(slot)
            } else {
                flush()
                current = [slot]
            }
        }
        flush()

        return groups.sorted {
            if $0.tier != $1.tier { return $0.tier < $1.tier }
            if $0.sleepingCount != $1.sleepingCount { return $0.sleepingCount < $1.sleepingCount }
            if $0.awakeCount != $1.awakeCount { return $0.awakeCount < $1.awakeCount }
            return $0.startDate < $1.startDate
        }
    }

    // MARK: - 重叠不足提示

    /// 日期范围内「全员都在工作」的最长连续分钟数（仅统计未来时间，30 分钟粒度）。
    static func maxOverlapMinutes(
        participants: [MeetingParticipant],
        localTimezoneId: String,
        startDate: Date,
        endDate: Date,
        date: Date = Date()
    ) -> Int {
        longestAllWorkingSpan(
            participants: participants,
            localTimezoneId: localTimezoneId,
            startDate: startDate,
            endDate: endDate,
            date: date
        )?.minutes ?? 0
    }

    /// 哪些城市的工作时间边界限制了最长全员重叠（即需要牺牲/调整的城市）。
    static func constraintParticipants(
        participants: [MeetingParticipant],
        localTimezoneId: String,
        startDate: Date,
        endDate: Date,
        date: Date = Date()
    ) -> [MeetingConstraint] {
        guard let span = longestAllWorkingSpan(
            participants: participants,
            localTimezoneId: localTimezoneId,
            startDate: startDate,
            endDate: endDate,
            date: date
        ) else { return [] }

        return participants.compactMap { participant in
            let beforeStart = state(of: participant, at: span.start.addingTimeInterval(-60))
            let atEnd = state(of: participant, at: span.end)
            if beforeStart != .working && atEnd != .working {
                return MeetingConstraint(participant: participant, kind: .start)
            }
            if beforeStart != .working {
                return MeetingConstraint(participant: participant, kind: .start)
            }
            if atEnd != .working {
                return MeetingConstraint(participant: participant, kind: .end)
            }
            return nil
        }
    }

    private static func longestAllWorkingSpan(
        participants: [MeetingParticipant],
        localTimezoneId: String,
        startDate: Date,
        endDate: Date,
        date: Date
    ) -> (start: Date, end: Date, minutes: Int)? {
        guard !participants.isEmpty,
              let localTimezone = TimeZone(identifier: localTimezoneId) else {
            return nil
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = localTimezone
        guard let rangeStart = calendar.dateInterval(of: .day, for: startDate)?.start,
              let rangeEnd = calendar.dateInterval(of: .day, for: endDate)?.start,
              rangeEnd >= rangeStart else {
            return nil
        }

        var bestStart: Date?
        var bestMinutes = 0
        var currentStart: Date?
        var currentMinutes = 0

        var day = rangeStart
        while day <= rangeEnd {
            for slot in 0..<MinuteTime.slotCount {
                guard let moment = MinuteTime.date(
                    on: day,
                    minuteOfDay: slot * MinuteTime.stepMinutes,
                    calendar: calendar
                ) else { continue }
                let allWorking = moment > date && participants.allSatisfy {
                    state(of: $0, at: moment) == .working
                }
                if allWorking {
                    if currentStart == nil { currentStart = moment }
                    currentMinutes += MinuteTime.stepMinutes
                } else {
                    if currentMinutes > bestMinutes {
                        bestMinutes = currentMinutes
                        bestStart = currentStart
                    }
                    currentStart = nil
                    currentMinutes = 0
                }
            }
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = nextDay
        }
        if currentMinutes > bestMinutes {
            bestMinutes = currentMinutes
            bestStart = currentStart
        }

        guard let start = bestStart, bestMinutes > 0 else { return nil }
        let end = MinuteTime.date(
            byAddingWallClockMinutes: bestMinutes,
            to: start,
            calendar: calendar
        ) ?? start
        return (start, end, bestMinutes)
    }
}
