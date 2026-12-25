import XCTest
@testable import offtime

final class MeetingPlannerServiceTests: XCTestCase {
    private struct SlotGroupExpectation: Equatable {
        let start: Int
        let end: Int
        let tier: Int
        let awake: Int
        let sleeping: Int
    }

    private let shanghai = MeetingParticipant(
        id: "sh",
        cityName: "Shanghai",
        cityEn: "Shanghai",
        timezoneId: "Asia/Shanghai",
        workStartHour: 9,
        workEndHour: 18,
        isLocal: true
    )

    private let london = MeetingParticipant(
        id: "ldn",
        cityName: "London",
        cityEn: "London",
        timezoneId: "Europe/London",
        workStartHour: 9,
        workEndHour: 18,
        isLocal: false
    )

    private let losAngeles = MeetingParticipant(
        id: "la",
        cityName: "Los Angeles",
        cityEn: "Los Angeles",
        timezoneId: "America/Los_Angeles",
        workStartHour: 9,
        workEndHour: 18,
        isLocal: false
    )

    private func date(hour: Int, minute: Int = 0, timezoneId: String) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timezoneId)!
        return calendar.date(
            from: DateComponents(year: 2026, month: 8, day: 21, hour: hour, minute: minute)
        )!
    }

    private func shanghaiCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }

    // MARK: - 工作时段重叠

    func testTwoCityOverlapFindsCommonWorkingHours() {
        // 上海轴：上海 9–18，伦敦（UTC+1）9–18 = 上海 16:00–次日 01:00
        // 交集 = 16、17 两个整点小时
        let overlap = MeetingPlannerService.hourlyOverlap(
            participants: [shanghai, london],
            localTimezoneId: "Asia/Shanghai",
            date: date(hour: 12, timezoneId: "Asia/Shanghai")
        )

        XCTAssertEqual(overlap.hourlyOverlap.filter { $0 }.count, 2)
        XCTAssertTrue(overlap.hourlyOverlap[16])
        XCTAssertTrue(overlap.hourlyOverlap[17])
        XCTAssertFalse(overlap.hourlyOverlap[15])
        XCTAssertFalse(overlap.hourlyOverlap[18])
        XCTAssertEqual(overlap.currentLocalHour, 12, accuracy: 0.01)
        XCTAssertFalse(overlap.isCurrentlyOverlapping)
    }

    func testOverlapDuringCurrentHourFlagsCurrentlyOverlapping() {
        // 上海 16:30 正处于上海+伦敦交集内
        let overlap = MeetingPlannerService.hourlyOverlap(
            participants: [shanghai, london],
            localTimezoneId: "Asia/Shanghai",
            date: date(hour: 16, minute: 30, timezoneId: "Asia/Shanghai")
        )

        XCTAssertTrue(overlap.isCurrentlyOverlapping)
        XCTAssertEqual(overlap.currentLocalHour, 16.5, accuracy: 0.01)
    }

    func testThreeCityWithoutFullOverlapReturnsEmpty() {
        // 上海 9–18、洛杉矶 9–18 = 上海 00:00–09:00、伦敦 = 上海 16:00–次日 01:00
        // 三方在当日轴上无交集
        let overlap = MeetingPlannerService.hourlyOverlap(
            participants: [shanghai, losAngeles, london],
            localTimezoneId: "Asia/Shanghai",
            date: date(hour: 12, timezoneId: "Asia/Shanghai")
        )

        XCTAssertFalse(overlap.hourlyOverlap.contains(true))
        XCTAssertFalse(overlap.isCurrentlyOverlapping)
    }

    func testSingleParticipantWorkingHoursMatchItsOwnSchedule() {
        let hours = MeetingPlannerService.workingHours(
            participant: shanghai,
            localTimezoneId: "Asia/Shanghai",
            date: date(hour: 12, timezoneId: "Asia/Shanghai")
        )

        XCTAssertEqual(hours.count, 24)
        XCTAssertEqual(hours.filter { $0 }.count, 9)
        XCTAssertTrue(hours[9])
        XCTAssertTrue(hours[17])
        XCTAssertFalse(hours[8])
        XCTAssertFalse(hours[18])
    }

    func testParticipantHalfHourWorkHoursUseThirtyMinuteGrid() {
        let participant = MeetingParticipant(
            id: "sh",
            cityName: "Shanghai",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai",
            workStartMinutes: 9 * 60 + 30,
            workEndMinutes: 18 * 60,
            isLocal: true
        )

        let overlap = MeetingPlannerService.hourlyOverlap(
            participants: [participant],
            localTimezoneId: "Asia/Shanghai",
            date: date(hour: 10, timezoneId: "Asia/Shanghai")
        )

        XCTAssertEqual(overlap.halfHourlyOverlap.filter { $0 }.count, 17)
        XCTAssertFalse(overlap.halfHourlyOverlap[18])
        XCTAssertTrue(overlap.halfHourlyOverlap[19])
        XCTAssertTrue(overlap.halfHourlyOverlap[35])
        XCTAssertFalse(overlap.halfHourlyOverlap[36])
    }

    func testWindowsSortedByDurationDescendingThenStartAscending() {
        var overlap = Array(repeating: false, count: 24)
        for hour in 0..<2 { overlap[hour] = true }
        for hour in 3..<6 { overlap[hour] = true }

        let windows = MeetingPlannerService.windows(
            hourlyOverlap: overlap,
            localTimezoneId: "Asia/Shanghai",
            date: date(hour: 12, timezoneId: "Asia/Shanghai")
        )

        XCTAssertEqual(windows.count, 2)
        XCTAssertEqual(windows[0].startHour, 3)
        XCTAssertEqual(windows[0].endHour, 6)
        XCTAssertEqual(windows[0].durationHours, 3)
        XCTAssertEqual(windows[1].startHour, 0)
        XCTAssertEqual(windows[1].durationHours, 2)
    }

    func testWindowStartDateIsNextOccurrenceInLocalTime() {
        var overlap = Array(repeating: false, count: 24)
        for hour in 14..<16 { overlap[hour] = true }

        let windows = MeetingPlannerService.windows(
            hourlyOverlap: overlap,
            localTimezoneId: "Asia/Shanghai",
            date: date(hour: 12, timezoneId: "Asia/Shanghai")
        )

        let window = try! XCTUnwrap(windows.first)
        let hour = shanghaiCalendar().component(.hour, from: window.startDate)
        XCTAssertEqual(hour, 14)
    }

    func testEmptyParticipantsReturnEmptyOverlap() {
        let overlap = MeetingPlannerService.hourlyOverlap(
            participants: [],
            localTimezoneId: "Asia/Shanghai",
            date: date(hour: 12, timezoneId: "Asia/Shanghai")
        )

        XCTAssertEqual(overlap.hourlyOverlap, Array(repeating: false, count: 24))
        XCTAssertFalse(overlap.isCurrentlyOverlapping)
        XCTAssertTrue(MeetingPlannerService.windows(
            hourlyOverlap: overlap.hourlyOverlap,
            localTimezoneId: "Asia/Shanghai",
            date: date(hour: 12, timezoneId: "Asia/Shanghai")
        ).isEmpty)
    }

    // MARK: - 推荐档期

    func testRecommendedSlotsPutAllWorkingFirst() {
        // 上海+伦敦：16:00–18:00 全员工作，应优先推荐
        let slots = MeetingPlannerService.recommendedSlots(
            participants: [shanghai, london],
            localTimezoneId: "Asia/Shanghai",
            durationMinutes: 60,
            startDate: date(hour: 0, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 0, timezoneId: "Asia/Shanghai"),
            date: date(hour: 12, timezoneId: "Asia/Shanghai")
        )

        let top = try! XCTUnwrap(slots.first)
        XCTAssertEqual(top.tier, 0)
        XCTAssertEqual(top.workingCount, 2)
        XCTAssertEqual(top.awakeCount, 0)
        XCTAssertEqual(top.sleepingCount, 0)
        XCTAssertEqual(shanghaiCalendar().component(.hour, from: top.startDate), 16)
    }

    func testRecommendedSlotsSortsByTier() {
        let slots = MeetingPlannerService.recommendedSlots(
            participants: [shanghai, losAngeles],
            localTimezoneId: "Asia/Shanghai",
            durationMinutes: 60,
            startDate: date(hour: 0, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 0, timezoneId: "Asia/Shanghai"),
            date: date(hour: 0, timezoneId: "Asia/Shanghai")
        )

        XCTAssertFalse(slots.isEmpty)
        XCTAssertEqual(slots.first?.tier, 1)
        // awakeCount 只统计「非工作且清醒」的城市，工作中城市不计入该数量。
        XCTAssertEqual(slots.first?.awakeCount, 1)
        XCTAssertEqual(slots.first?.sleepingCount, 0)
        XCTAssertTrue(slots.contains { $0.tier == 2 })
    }

    func testRecommendedSlotsPreferFewerSacrificesWithinTier() {
        // 同一时区、不同工作时段：p1/p2 9–18，p3 11–16，p4 14–18
        // 14:00–16:00 全员工作（tier 0）；11:00–14:00 仅 p4 不在工作；09:00–11:00 有 2 人不在工作
        let p1 = MeetingParticipant(id: "1", cityName: "A", cityEn: "A", timezoneId: "Asia/Shanghai", workStartHour: 9, workEndHour: 18, isLocal: true)
        let p2 = MeetingParticipant(id: "2", cityName: "B", cityEn: "B", timezoneId: "Asia/Shanghai", workStartHour: 9, workEndHour: 18, isLocal: false)
        let p3 = MeetingParticipant(id: "3", cityName: "C", cityEn: "C", timezoneId: "Asia/Shanghai", workStartHour: 11, workEndHour: 16, isLocal: false)
        let p4 = MeetingParticipant(id: "4", cityName: "D", cityEn: "D", timezoneId: "Asia/Shanghai", workStartHour: 14, workEndHour: 18, isLocal: false)

        let slots = MeetingPlannerService.recommendedSlots(
            participants: [p1, p2, p3, p4],
            localTimezoneId: "Asia/Shanghai",
            durationMinutes: 60,
            startDate: date(hour: 0, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 0, timezoneId: "Asia/Shanghai"),
            date: date(hour: 0, timezoneId: "Asia/Shanghai")
        )

        XCTAssertEqual(slots.first?.tier, 0)
        XCTAssertEqual(slots.first?.workingCount, 4)

        let firstNonAll = try! XCTUnwrap(slots.first { $0.tier == 1 })
        XCTAssertEqual(firstNonAll.awakeCount, 1)
        XCTAssertEqual(firstNonAll.sleepingCount, 0)
        XCTAssertEqual(shanghaiCalendar().component(.hour, from: firstNonAll.startDate), 11)

        let nineSlot = try! XCTUnwrap(slots.first { shanghaiCalendar().component(.hour, from: $0.startDate) == 9 })
        XCTAssertEqual(nineSlot.tier, 1)
        XCTAssertEqual(nineSlot.awakeCount, 2)
        XCTAssertEqual(nineSlot.sleepingCount, 0)
        let nineIndex = try! XCTUnwrap(slots.firstIndex { $0.id == nineSlot.id })
        let nonAllIndex = try! XCTUnwrap(slots.firstIndex { $0.id == firstNonAll.id })
        XCTAssertGreaterThan(nineIndex, nonAllIndex)
    }

    func testRecommendedSlotsRankAwakeBuffersBeforeSleep() {
        let shanghai = MeetingParticipant(
            id: "sh",
            cityName: "Shanghai",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai",
            workStartHour: 9,
            workEndHour: 18,
            isLocal: true
        )
        let calgary = MeetingParticipant(
            id: "yyc",
            cityName: "Calgary",
            cityEn: "Calgary",
            timezoneId: "America/Edmonton",
            workStartHour: 9,
            workEndHour: 20,
            isLocal: false
        )

        let slots = MeetingPlannerService.recommendedSlots(
            participants: [shanghai, calgary],
            localTimezoneId: "Asia/Shanghai",
            durationMinutes: 60,
            startDate: date(hour: 0, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 0, timezoneId: "Asia/Shanghai"),
            date: date(hour: 0, timezoneId: "Asia/Shanghai")
        )

        let allWorking = try! XCTUnwrap(slots.first)
        XCTAssertEqual(allWorking.startDate, date(hour: 9, timezoneId: "Asia/Shanghai"))
        XCTAssertEqual(allWorking.tier, 0)

        let awakeSlot = try! XCTUnwrap(slots.first { $0.startDate == date(hour: 10, timezoneId: "Asia/Shanghai") })
        XCTAssertEqual(awakeSlot.tier, 1)
        XCTAssertEqual(awakeSlot.awakeCount, 1)
        XCTAssertEqual(awakeSlot.sleepingCount, 0)

        let sleepingSlot = try! XCTUnwrap(slots.first { $0.startDate == date(hour: 13, timezoneId: "Asia/Shanghai") })
        XCTAssertEqual(sleepingSlot.tier, 2)
        XCTAssertEqual(sleepingSlot.sleepingCount, 1)

        let awakeIndex = try! XCTUnwrap(slots.firstIndex { $0.id == awakeSlot.id })
        let sleepingIndex = try! XCTUnwrap(slots.firstIndex { $0.id == sleepingSlot.id })
        XCTAssertLessThan(awakeIndex, sleepingIndex)
    }

    func testRecommendedSlotsSegmentAndOrderByExample() {
        let calgary = MeetingParticipant(
            id: "yyc",
            cityName: "Calgary",
            cityEn: "Calgary",
            timezoneId: "America/Edmonton",
            workStartHour: 9,
            workEndHour: 20,
            isLocal: false
        )

        let slots = MeetingPlannerService.recommendedSlots(
            participants: [shanghai, calgary],
            localTimezoneId: "Asia/Shanghai",
            durationMinutes: 60,
            startDate: date(hour: 0, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 0, timezoneId: "Asia/Shanghai"),
            date: date(hour: 0, timezoneId: "Asia/Shanghai")
        )

        let groups = MeetingPlannerService.slotGroups(from: slots)
        let ordered = groups.map { group in
            let endHour = shanghaiCalendar().component(.hour, from: group.endDate)
            return SlotGroupExpectation(
                start: shanghaiCalendar().component(.hour, from: group.startDate),
                end: endHour == 0 ? 24 : endHour,
                tier: group.tier,
                awake: group.awakeCount,
                sleeping: group.sleepingCount
            )
        }

        XCTAssertEqual(ordered.count, 7)
        XCTAssertEqual(ordered[0], SlotGroupExpectation(start: 9, end: 10, tier: 0, awake: 0, sleeping: 0))
        XCTAssertEqual(ordered[1], SlotGroupExpectation(start: 7, end: 9, tier: 1, awake: 1, sleeping: 0))
        XCTAssertEqual(ordered[2], SlotGroupExpectation(start: 10, end: 13, tier: 1, awake: 1, sleeping: 0))
        XCTAssertEqual(ordered[3], SlotGroupExpectation(start: 21, end: 23, tier: 1, awake: 2, sleeping: 0))
        XCTAssertEqual(ordered[4], SlotGroupExpectation(start: 0, end: 7, tier: 2, awake: 0, sleeping: 1))
        XCTAssertEqual(ordered[5], SlotGroupExpectation(start: 13, end: 21, tier: 2, awake: 0, sleeping: 1))
        XCTAssertEqual(ordered[6], SlotGroupExpectation(start: 23, end: 24, tier: 2, awake: 0, sleeping: 1))
    }

    func testSleepingUsesFixedLocalQuietHours() {
        XCTAssertTrue(
            MeetingPlannerService.state(
                of: shanghai,
                at: date(hour: 23, timezoneId: "Asia/Shanghai")
            ) == .sleeping
        )
        XCTAssertTrue(
            MeetingPlannerService.state(
                of: shanghai,
                at: date(hour: 6, minute: 59, timezoneId: "Asia/Shanghai")
            ) == .sleeping
        )
        XCTAssertFalse(
            MeetingPlannerService.state(
                of: shanghai,
                at: date(hour: 22, minute: 59, timezoneId: "Asia/Shanghai")
            ) == .sleeping
        )
        XCTAssertFalse(
            MeetingPlannerService.state(
                of: shanghai,
                at: date(hour: 7, timezoneId: "Asia/Shanghai")
            ) == .sleeping
        )
    }

    func testAllDayAvailabilityStillRespectsMeetingQuietHours() {
        let participant = MeetingParticipant(
            id: "all-day",
            cityName: "Shanghai",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai",
            workStartHour: 0,
            workEndHour: 24,
            workdays: .everyDay,
            isLocal: true
        )
        let startOfDay = date(hour: 0, timezoneId: "Asia/Shanghai")
        let availability = MeetingPlannerService.halfHourlyWorkingHours(
            participant: participant,
            localTimezoneId: "Asia/Shanghai",
            date: startOfDay
        )

        XCTAssertEqual(
            MeetingPlannerService.state(
                of: participant,
                at: date(hour: 3, timezoneId: "Asia/Shanghai")
            ),
            .sleeping
        )
        XCTAssertFalse(availability[6])
        XCTAssertTrue(availability[18])
    }

    func testRecommendedSlotsSkipsPassedSlotsAndSpansDays() {
        // 17:00 时，当日 9:00 档期已过应被跳过；范围延伸至明日时应有明日档期
        let slots = MeetingPlannerService.recommendedSlots(
            participants: [shanghai, london],
            localTimezoneId: "Asia/Shanghai",
            durationMinutes: 60,
            startDate: date(hour: 0, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 0, timezoneId: "Asia/Shanghai").addingTimeInterval(24 * 60 * 60),
            date: date(hour: 17, timezoneId: "Asia/Shanghai")
        )

        XCTAssertFalse(slots.isEmpty)
        let now = date(hour: 17, timezoneId: "Asia/Shanghai")
        XCTAssertTrue(slots.allSatisfy { $0.startDate > now })

        let tomorrowMorning = try! XCTUnwrap(
            slots.first {
                shanghaiCalendar().component(.hour, from: $0.startDate) == 9
                    && shanghaiCalendar().component(.day, from: $0.startDate) == 22
            }
        )
        XCTAssertEqual(shanghaiCalendar().component(.day, from: tomorrowMorning.startDate), 22)
    }

    func testRecommendedSlotsRejectsInvertedDateRange() {
        // 结束日期早于开始日期 → 无法生成
        let slots = MeetingPlannerService.recommendedSlots(
            participants: [shanghai, london],
            localTimezoneId: "Asia/Shanghai",
            durationMinutes: 60,
            startDate: date(hour: 0, timezoneId: "Asia/Shanghai").addingTimeInterval(24 * 60 * 60),
            endDate: date(hour: 0, timezoneId: "Asia/Shanghai"),
            date: date(hour: 12, timezoneId: "Asia/Shanghai")
        )
        XCTAssertTrue(slots.isEmpty)
    }

    // MARK: - 共同窗口

    func testAvailabilityWindowsExposeFullSharedRangeWithoutDuration() {
        let day = date(hour: 0, timezoneId: "Asia/Shanghai")
        let windows = MeetingPlannerService.availabilityWindows(
            participants: [shanghai, london],
            localTimezoneId: "Asia/Shanghai",
            startDate: day,
            endDate: day,
            date: day.addingTimeInterval(-1)
        )

        let sharedWindow = try! XCTUnwrap(windows.first { $0.tier == 0 })
        XCTAssertEqual(shanghaiCalendar().component(.hour, from: sharedWindow.startDate), 16)
        XCTAssertEqual(shanghaiCalendar().component(.hour, from: sharedWindow.endDate), 18)
        XCTAssertEqual(sharedWindow.availableMinutes, 120)
    }

    func testWindowStartTimesDependOnSelectedDuration() {
        let window = MeetingAvailabilityWindow(
            startDate: date(hour: 16, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 18, timezoneId: "Asia/Shanghai"),
            tier: 0,
            workingCount: 2,
            awakeCount: 0,
            sleepingCount: 0
        )

        let startsFor60 = MeetingPlannerService.startTimes(
            in: window,
            durationMinutes: 60,
            localTimezoneId: "Asia/Shanghai"
        )
        let startsFor90 = MeetingPlannerService.startTimes(
            in: window,
            durationMinutes: 90,
            localTimezoneId: "Asia/Shanghai"
        )

        XCTAssertEqual(startsFor60.count, 3)
        XCTAssertEqual(startsFor90.count, 2)
        XCTAssertEqual(
            startsFor90.first.map { shanghaiCalendar().component(.hour, from: $0) },
            16
        )
        XCTAssertEqual(
            startsFor90.last.map { shanghaiCalendar().component(.hour, from: $0) },
            16
        )
        XCTAssertEqual(
            startsFor90.last.map { shanghaiCalendar().component(.minute, from: $0) },
            30
        )
    }

    func testAvailabilityWindowsSplitAroundBusyInterval() {
        let day = date(hour: 0, timezoneId: "Asia/Shanghai")
        let busy = MeetingBusyInterval(
            id: "busy",
            startDate: date(hour: 16, minute: 30, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 17, timezoneId: "Asia/Shanghai")
        )

        let windows = MeetingPlannerService.availabilityWindows(
            participants: [shanghai, london],
            localTimezoneId: "Asia/Shanghai",
            startDate: day,
            endDate: day,
            date: day.addingTimeInterval(-1),
            busyIntervals: [busy]
        ).filter { $0.tier == 0 }

        XCTAssertEqual(windows.count, 2)
        XCTAssertEqual(windows[0].startDate, date(hour: 16, timezoneId: "Asia/Shanghai"))
        XCTAssertEqual(
            windows[0].endDate,
            date(hour: 16, minute: 30, timezoneId: "Asia/Shanghai")
        )
        XCTAssertEqual(windows[1].startDate, date(hour: 17, timezoneId: "Asia/Shanghai"))
        XCTAssertEqual(windows[1].endDate, date(hour: 18, timezoneId: "Asia/Shanghai"))
    }

    func testAvailabilityWindowsMergeOverlappingBusyIntervals() {
        let day = date(hour: 0, timezoneId: "Asia/Shanghai")
        let busyIntervals = [
            MeetingBusyInterval(
                id: "first",
                startDate: date(hour: 16, minute: 30, timezoneId: "Asia/Shanghai"),
                endDate: date(hour: 17, timezoneId: "Asia/Shanghai")
            ),
            MeetingBusyInterval(
                id: "second",
                startDate: date(hour: 16, minute: 45, timezoneId: "Asia/Shanghai"),
                endDate: date(hour: 17, minute: 15, timezoneId: "Asia/Shanghai")
            )
        ]

        let windows = MeetingPlannerService.availabilityWindows(
            participants: [shanghai, london],
            localTimezoneId: "Asia/Shanghai",
            startDate: day,
            endDate: day,
            date: day.addingTimeInterval(-1),
            busyIntervals: busyIntervals
        ).filter { $0.tier == 0 }

        XCTAssertEqual(windows.count, 2)
        XCTAssertEqual(
            windows[1].startDate,
            date(hour: 17, minute: 30, timezoneId: "Asia/Shanghai")
        )
        XCTAssertEqual(windows[1].endDate, date(hour: 18, timezoneId: "Asia/Shanghai"))
    }

    func testAvailabilityWindowsReturnEmptyWhenBusyCoverWindow() {
        let day = date(hour: 0, timezoneId: "Asia/Shanghai")
        let busy = MeetingBusyInterval(
            id: "busy",
            startDate: date(hour: 16, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 18, timezoneId: "Asia/Shanghai")
        )

        let windows = MeetingPlannerService.availabilityWindows(
            participants: [shanghai, london],
            localTimezoneId: "Asia/Shanghai",
            startDate: day,
            endDate: day,
            date: day.addingTimeInterval(-1),
            busyIntervals: [busy]
        ).filter { $0.tier == 0 }

        XCTAssertTrue(windows.isEmpty)
    }

    func testAvailabilityWindowsFilterFragmentsShorterThanStep() {
        let day = date(hour: 0, timezoneId: "Asia/Shanghai")
        let busy = MeetingBusyInterval(
            id: "busy",
            startDate: date(hour: 16, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 17, minute: 45, timezoneId: "Asia/Shanghai")
        )

        let windows = MeetingPlannerService.availabilityWindows(
            participants: [shanghai, london],
            localTimezoneId: "Asia/Shanghai",
            startDate: day,
            endDate: day,
            date: day.addingTimeInterval(-1),
            busyIntervals: [busy]
        ).filter { $0.tier == 0 }

        XCTAssertTrue(windows.isEmpty)
    }

    func testAvailabilityWindowsAlignInwardAroundUnalignedBusyInterval() {
        let day = date(hour: 0, timezoneId: "Asia/Shanghai")
        let busy = MeetingBusyInterval(
            id: "busy",
            startDate: date(hour: 16, minute: 7, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 16, minute: 37, timezoneId: "Asia/Shanghai")
        )

        let windows = MeetingPlannerService.availabilityWindows(
            participants: [shanghai, london],
            localTimezoneId: "Asia/Shanghai",
            startDate: day,
            endDate: day,
            date: day.addingTimeInterval(-1),
            busyIntervals: [busy]
        ).filter { $0.tier == 0 }

        XCTAssertEqual(windows.count, 1)
        XCTAssertEqual(windows[0].startDate, date(hour: 17, timezoneId: "Asia/Shanghai"))
        XCTAssertEqual(windows[0].endDate, date(hour: 18, timezoneId: "Asia/Shanghai"))
    }

    func testAvailabilityWindowsAlignBusyStartWithNonZeroSecondsInward() {
        let day = date(hour: 0, timezoneId: "Asia/Shanghai")
        let busy = MeetingBusyInterval(
            id: "busy",
            startDate: date(hour: 16, minute: 30, timezoneId: "Asia/Shanghai")
                .addingTimeInterval(1),
            endDate: date(hour: 17, minute: 30, timezoneId: "Asia/Shanghai")
        )

        let windows = MeetingPlannerService.availabilityWindows(
            participants: [shanghai, london],
            localTimezoneId: "Asia/Shanghai",
            startDate: day,
            endDate: day,
            date: day.addingTimeInterval(-1),
            busyIntervals: [busy]
        ).filter { $0.tier == 0 }

        XCTAssertEqual(windows.count, 2)
        XCTAssertEqual(windows[0].startDate, date(hour: 16, timezoneId: "Asia/Shanghai"))
        XCTAssertEqual(
            windows[0].endDate,
            date(hour: 16, minute: 30, timezoneId: "Asia/Shanghai")
        )
        XCTAssertEqual(
            windows[1].startDate,
            date(hour: 17, minute: 30, timezoneId: "Asia/Shanghai")
        )
        XCTAssertEqual(windows[1].endDate, date(hour: 18, timezoneId: "Asia/Shanghai"))
    }

    func testStartTimesRequireFullDurationOutsideBusyIntervals() {
        let window = MeetingAvailabilityWindow(
            startDate: date(hour: 16, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 18, timezoneId: "Asia/Shanghai"),
            tier: 0,
            workingCount: 2,
            awakeCount: 0,
            sleepingCount: 0
        )
        let busy = MeetingBusyInterval(
            id: "busy",
            startDate: date(hour: 16, minute: 30, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 17, timezoneId: "Asia/Shanghai")
        )

        let starts = MeetingPlannerService.startTimes(
            in: window,
            durationMinutes: 60,
            localTimezoneId: "Asia/Shanghai",
            busyIntervals: [busy]
        )

        XCTAssertEqual(starts, [date(hour: 17, timezoneId: "Asia/Shanghai")])
    }

    func testBusyIntervalTouchingWindowEdgeIsNotConflict() {
        let window = MeetingAvailabilityWindow(
            startDate: date(hour: 16, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 18, timezoneId: "Asia/Shanghai"),
            tier: 0,
            workingCount: 2,
            awakeCount: 0,
            sleepingCount: 0
        )
        let busyIntervals = [
            MeetingBusyInterval(
                id: "before",
                startDate: date(hour: 15, timezoneId: "Asia/Shanghai"),
                endDate: date(hour: 16, timezoneId: "Asia/Shanghai")
            ),
            MeetingBusyInterval(
                id: "after",
                startDate: date(hour: 18, timezoneId: "Asia/Shanghai"),
                endDate: date(hour: 19, timezoneId: "Asia/Shanghai")
            )
        ]

        XCTAssertEqual(
            MeetingPlannerService.availableMinutes(
                in: window,
                localTimezoneId: "Asia/Shanghai",
                busyIntervals: busyIntervals
            ),
            120
        )
        XCTAssertEqual(
            MeetingPlannerService.endTimes(
                from: date(hour: 16, timezoneId: "Asia/Shanghai"),
                in: window,
                localTimezoneId: "Asia/Shanghai",
                busyIntervals: busyIntervals
            ).last,
            date(hour: 18, timezoneId: "Asia/Shanghai")
        )
    }

    func testAvailableMinutesOnlyCountsAlignedFreeTime() {
        let window = MeetingAvailabilityWindow(
            startDate: date(hour: 16, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 18, timezoneId: "Asia/Shanghai"),
            tier: 0,
            workingCount: 2,
            awakeCount: 0,
            sleepingCount: 0
        )
        let busy = MeetingBusyInterval(
            id: "busy",
            startDate: date(hour: 16, minute: 7, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 16, minute: 37, timezoneId: "Asia/Shanghai")
        )

        XCTAssertEqual(
            MeetingPlannerService.availableMinutes(
                in: window,
                localTimezoneId: "Asia/Shanghai",
                busyIntervals: [busy]
            ),
            60
        )
    }

    func testEndTimesStopBeforeFirstBusyConflict() {
        let window = MeetingAvailabilityWindow(
            startDate: date(hour: 16, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 18, timezoneId: "Asia/Shanghai"),
            tier: 0,
            workingCount: 2,
            awakeCount: 0,
            sleepingCount: 0
        )
        let busy = MeetingBusyInterval(
            id: "busy",
            startDate: date(hour: 16, minute: 45, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 17, minute: 30, timezoneId: "Asia/Shanghai")
        )

        let ends = MeetingPlannerService.endTimes(
            from: date(hour: 16, timezoneId: "Asia/Shanghai"),
            in: window,
            localTimezoneId: "Asia/Shanghai",
            busyIntervals: [busy]
        )

        XCTAssertEqual(
            ends,
            [date(hour: 16, minute: 30, timezoneId: "Asia/Shanghai")]
        )
    }

    // MARK: - 已有日程冲突计算与缓存

    func testBusyIntervalCalculatorBuildsRecurringIntervalsAndClipsToRange() {
        let sourceID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let baseStart = date(hour: 16, timezoneId: "Asia/Shanghai")
        let queryStart = baseStart.addingTimeInterval(30 * 60)
        let queryEnd = baseStart.addingTimeInterval(14 * 24 * 60 * 60 + 45 * 60)
        let source = MeetingBusyScheduleSource(
            id: sourceID,
            startDate: baseStart.addingTimeInterval(-28 * 24 * 60 * 60),
            durationMinutes: 90,
            recurrence: MeetingRecurrence(
                frequency: .weekly,
                anchorTimezoneId: "Asia/Shanghai"
            )
        )

        let intervals = MeetingBusyIntervalCalculator.intervals(
            for: source,
            from: queryStart,
            to: queryEnd
        )

        XCTAssertEqual(intervals.count, 3)
        XCTAssertEqual(intervals[0].startDate, queryStart)
        XCTAssertEqual(
            intervals[0].endDate,
            baseStart.addingTimeInterval(90 * 60)
        )
        XCTAssertEqual(
            intervals[1].startDate,
            baseStart.addingTimeInterval(7 * 24 * 60 * 60)
        )
        XCTAssertEqual(
            intervals[1].endDate,
            baseStart.addingTimeInterval(7 * 24 * 60 * 60 + 90 * 60)
        )
        XCTAssertEqual(
            intervals[2].startDate,
            baseStart.addingTimeInterval(14 * 24 * 60 * 60)
        )
        XCTAssertEqual(intervals[2].endDate, queryEnd)
        XCTAssertTrue(
            intervals.allSatisfy { $0.id.hasPrefix(sourceID.uuidString) }
        )
    }

    func testBusyIntervalCalculatorReturnsFirstOverlappingSourceID() {
        let candidateID = UUID()
        let nonOverlappingID = UUID()
        let firstConflictID = UUID()
        let laterConflictID = UUID()
        let candidate = MeetingBusyScheduleSource(
            id: candidateID,
            startDate: date(hour: 16, timezoneId: "Asia/Shanghai"),
            durationMinutes: 60,
            recurrence: nil
        )
        let nonOverlapping = MeetingBusyScheduleSource(
            id: nonOverlappingID,
            startDate: date(hour: 14, timezoneId: "Asia/Shanghai"),
            durationMinutes: 60,
            recurrence: nil
        )
        let firstConflict = MeetingBusyScheduleSource(
            id: firstConflictID,
            startDate: date(
                hour: 16,
                minute: 30,
                timezoneId: "Asia/Shanghai"
            ),
            durationMinutes: 30,
            recurrence: nil
        )
        let laterConflict = MeetingBusyScheduleSource(
            id: laterConflictID,
            startDate: date(
                hour: 16,
                minute: 45,
                timezoneId: "Asia/Shanghai"
            ),
            durationMinutes: 30,
            recurrence: nil
        )
        let dayStart = date(hour: 0, timezoneId: "Asia/Shanghai")

        let evaluation = MeetingBusyIntervalCalculator.evaluate(
            candidate: candidate,
            against: [nonOverlapping, firstConflict, laterConflict],
            from: dayStart,
            to: dayStart.addingTimeInterval(24 * 60 * 60)
        )

        XCTAssertEqual(evaluation.candidateIntervals.count, 1)
        XCTAssertEqual(evaluation.firstOverlappingSourceID, firstConflictID)
    }

    func testBusyIntervalOverlapRequiresPositiveIntersection() {
        let first = MeetingBusyInterval(
            id: "first",
            startDate: date(hour: 16, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 17, timezoneId: "Asia/Shanghai")
        )
        let touching = MeetingBusyInterval(
            id: "touching",
            startDate: date(hour: 17, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 18, timezoneId: "Asia/Shanghai")
        )
        let overlapping = MeetingBusyInterval(
            id: "overlapping",
            startDate: date(
                hour: 16,
                minute: 30,
                timezoneId: "Asia/Shanghai"
            ),
            endDate: date(
                hour: 17,
                minute: 30,
                timezoneId: "Asia/Shanghai"
            )
        )

        XCTAssertFalse(
            MeetingBusyIntervalCalculator.overlaps([first], [touching])
        )
        XCTAssertTrue(
            MeetingBusyIntervalCalculator.overlaps([first], [overlapping])
        )
    }

    func testBusyIntervalCacheReusesCoveringSnapshotAndClipsResult() async {
        let recorder = MeetingCalendarBusyIntervalQueryRecorder()
        let dayStart = date(hour: 0, timezoneId: "Asia/Shanghai")
        let wideEnd = dayStart.addingTimeInterval(24 * 60 * 60)
        let narrowStart = dayStart.addingTimeInterval(6 * 60 * 60)
        let narrowEnd = dayStart.addingTimeInterval(12 * 60 * 60)
        let cache = MeetingCalendarBusyIntervalCache { start, _ in
            recorder.record(start)
            return [
                MeetingBusyInterval(
                    id: "early",
                    startDate: dayStart.addingTimeInterval(60 * 60),
                    endDate: dayStart.addingTimeInterval(8 * 60 * 60)
                ),
                MeetingBusyInterval(
                    id: "middle",
                    startDate: dayStart.addingTimeInterval(10 * 60 * 60),
                    endDate: dayStart.addingTimeInterval(12 * 60 * 60)
                ),
                MeetingBusyInterval(
                    id: "late",
                    startDate: dayStart.addingTimeInterval(20 * 60 * 60),
                    endDate: dayStart.addingTimeInterval(24 * 60 * 60)
                )
            ]
        }

        let wide = await cache.intervals(from: dayStart, to: wideEnd)
        let narrow = await cache.intervals(from: narrowStart, to: narrowEnd)

        XCTAssertEqual(wide.count, 3)
        XCTAssertEqual(narrow.map(\.id), ["early", "middle"])
        XCTAssertEqual(narrow[0].startDate, narrowStart)
        XCTAssertEqual(
            narrow[0].endDate,
            dayStart.addingTimeInterval(8 * 60 * 60)
        )
        XCTAssertEqual(recorder.queryCount, 1)

        let shiftedStart = dayStart.addingTimeInterval(12 * 60 * 60)
        let shiftedEnd = wideEnd.addingTimeInterval(12 * 60 * 60)
        let shifted = await cache.intervals(from: shiftedStart, to: shiftedEnd)

        XCTAssertEqual(recorder.queryCount, 2)
        XCTAssertEqual(shifted.map(\.id), ["late"])
    }

    func testBusyIntervalCacheForceRefreshReplacesSnapshot() async {
        let recorder = MeetingCalendarBusyIntervalQueryRecorder()
        let rangeStart = date(hour: 0, timezoneId: "Asia/Shanghai")
        let rangeEnd = rangeStart.addingTimeInterval(4 * 60 * 60)
        let cache = MeetingCalendarBusyIntervalCache { start, _ in
            let call = recorder.record(start)
            let offset = call == 1 ? 60 * 60 : 2 * 60 * 60
            return [
                MeetingBusyInterval(
                    id: call == 1 ? "old" : "new",
                    startDate: start.addingTimeInterval(Double(offset)),
                    endDate: start.addingTimeInterval(Double(offset + 1_800))
                )
            ]
        }

        let initial = await cache.intervals(from: rangeStart, to: rangeEnd)
        let cached = await cache.intervals(from: rangeStart, to: rangeEnd)
        let refreshed = await cache.intervals(
            from: rangeStart,
            to: rangeEnd,
            refreshing: true
        )
        let refreshedCacheHit = await cache.intervals(
            from: rangeStart,
            to: rangeEnd
        )

        XCTAssertEqual(initial.map(\.id), ["old"])
        XCTAssertEqual(cached.map(\.id), ["old"])
        XCTAssertEqual(refreshed.map(\.id), ["new"])
        XCTAssertEqual(refreshedCacheHit.map(\.id), ["new"])
        XCTAssertEqual(recorder.queryCount, 2)
    }

    func testBusyIntervalCacheEvictsLeastRecentlyUsedSnapshot() async {
        let recorder = MeetingCalendarBusyIntervalQueryRecorder()
        let baseStart = date(hour: 0, timezoneId: "Asia/Shanghai")
        let ranges = (0..<7).map { index in
            let start = baseStart.addingTimeInterval(
                Double(index) * 24 * 60 * 60
            )
            return (start, start.addingTimeInterval(60 * 60))
        }
        let cache = MeetingCalendarBusyIntervalCache { start, _ in
            recorder.record(start)
            return []
        }

        for range in ranges.prefix(6) {
            _ = await cache.intervals(from: range.0, to: range.1)
        }
        XCTAssertEqual(recorder.queryCount, 6)

        _ = await cache.intervals(from: ranges[0].0, to: ranges[0].1)
        XCTAssertEqual(recorder.queryCount, 6)

        _ = await cache.intervals(from: ranges[6].0, to: ranges[6].1)
        XCTAssertEqual(recorder.queryCount, 7)

        _ = await cache.intervals(from: ranges[1].0, to: ranges[1].1)
        XCTAssertEqual(recorder.queryCount, 8)

        _ = await cache.intervals(from: ranges[0].0, to: ranges[0].1)
        XCTAssertEqual(recorder.queryCount, 8)
    }

    // MARK: - 重叠不足指标

    func testMaxOverlapMinutesAcrossDateRange() {
        // 上海+伦敦：16:00–18:00 全员工作 = 120 分钟
        let minutes = MeetingPlannerService.maxOverlapMinutes(
            participants: [shanghai, london],
            localTimezoneId: "Asia/Shanghai",
            startDate: date(hour: 0, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 0, timezoneId: "Asia/Shanghai"),
            date: date(hour: 12, timezoneId: "Asia/Shanghai")
        )
        XCTAssertEqual(minutes, 120)
    }

    func testMaxOverlapMinutesOnlyCountsFuture() {
        // 16:30 时，16:00–16:30 已过；剩余未来重叠 17:00–18:00 = 60 分钟
        let minutes = MeetingPlannerService.maxOverlapMinutes(
            participants: [shanghai, london],
            localTimezoneId: "Asia/Shanghai",
            startDate: date(hour: 0, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 0, timezoneId: "Asia/Shanghai"),
            date: date(hour: 16, minute: 30, timezoneId: "Asia/Shanghai")
        )
        XCTAssertEqual(minutes, 60)
    }

    func testMaxOverlapMinutesZeroWhenNoOverlap() {
        // 上海+洛杉矶+伦敦当日无全员交集
        let minutes = MeetingPlannerService.maxOverlapMinutes(
            participants: [shanghai, losAngeles, london],
            localTimezoneId: "Asia/Shanghai",
            startDate: date(hour: 0, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 0, timezoneId: "Asia/Shanghai"),
            date: date(hour: 12, timezoneId: "Asia/Shanghai")
        )
        XCTAssertEqual(minutes, 0)
    }

    func testConstraintParticipantsIdentifiesBoundaryCities() {
        // 上海 9–18、伦敦（上海轴 16–次日 1）→ 最长重叠 16–18：
        // 伦敦 16:00 上班限制开始，上海 18:00 下班限制结束
        let constraints = MeetingPlannerService.constraintParticipants(
            participants: [shanghai, london],
            localTimezoneId: "Asia/Shanghai",
            startDate: date(hour: 0, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 0, timezoneId: "Asia/Shanghai"),
            date: date(hour: 12, timezoneId: "Asia/Shanghai")
        )

        XCTAssertEqual(constraints.count, 2)
        XCTAssertEqual(constraints.first { $0.participant.id == london.id }?.kind, .start)
        XCTAssertEqual(constraints.first { $0.participant.id == shanghai.id }?.kind, .end)
    }

    func testConstraintParticipantsEmptyWhenNoOverlap() {
        let constraints = MeetingPlannerService.constraintParticipants(
            participants: [shanghai, losAngeles, london],
            localTimezoneId: "Asia/Shanghai",
            startDate: date(hour: 0, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 0, timezoneId: "Asia/Shanghai"),
            date: date(hour: 12, timezoneId: "Asia/Shanghai")
        )
        XCTAssertTrue(constraints.isEmpty)
    }

    // MARK: - 档期合并

    func testSlotGroupsMergeAdjacentSameProfile() {
        let d0 = date(hour: 16, timezoneId: "Asia/Shanghai")
        let d1 = date(hour: 16, minute: 30, timezoneId: "Asia/Shanghai")
        let d2 = date(hour: 17, timezoneId: "Asia/Shanghai")
        let slots = [
            MeetingSlot(startDate: d0, segmentStart: d0, segmentEnd: date(hour: 17, minute: 30, timezoneId: "Asia/Shanghai"), durationMinutes: 30, workingCount: 2, awakeCount: 0, sleepingCount: 0, tier: 0),
            MeetingSlot(startDate: d1, segmentStart: d0, segmentEnd: date(hour: 17, minute: 30, timezoneId: "Asia/Shanghai"), durationMinutes: 30, workingCount: 2, awakeCount: 0, sleepingCount: 0, tier: 0),
            MeetingSlot(startDate: d2, segmentStart: d0, segmentEnd: date(hour: 17, minute: 30, timezoneId: "Asia/Shanghai"), durationMinutes: 30, workingCount: 2, awakeCount: 0, sleepingCount: 0, tier: 0)
        ]

        let groups = MeetingPlannerService.slotGroups(from: slots)

        XCTAssertEqual(groups.count, 1)
        let group = try! XCTUnwrap(groups.first)
        XCTAssertEqual(group.startDate, d0)
        XCTAssertEqual(group.endDate, date(hour: 17, minute: 30, timezoneId: "Asia/Shanghai"))
        XCTAssertEqual(group.durationMinutes, 30)
        XCTAssertEqual(group.tier, 0)
        XCTAssertEqual(group.optionStartDates, [d0, d1, d2])
    }

    func testSlotGroupsSplitByDifferentProfile() {
        let d0 = date(hour: 16, timezoneId: "Asia/Shanghai")
        let d1 = date(hour: 16, minute: 30, timezoneId: "Asia/Shanghai")
        let slots = [
            MeetingSlot(startDate: d0, segmentStart: d0, segmentEnd: d1, durationMinutes: 30, workingCount: 2, awakeCount: 0, sleepingCount: 0, tier: 0),
            MeetingSlot(startDate: d1, segmentStart: d0, segmentEnd: d1, durationMinutes: 30, workingCount: 1, awakeCount: 1, sleepingCount: 0, tier: 1)
        ]

        let groups = MeetingPlannerService.slotGroups(from: slots)

        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].tier, 0)
        XCTAssertEqual(groups[0].optionStartDates, [d0])
        XCTAssertEqual(groups[1].tier, 1)
        XCTAssertEqual(groups[1].optionStartDates, [d1])
    }

    func testSlotGroupsMergeAdjacentStatusSegmentsWithSameCounts() {
        let d0 = date(hour: 13, timezoneId: "Asia/Shanghai")
        let d1 = date(hour: 14, timezoneId: "Asia/Shanghai")
        let slots = [
            MeetingSlot(startDate: d0, segmentStart: d0, segmentEnd: d1, durationMinutes: 60, workingCount: 1, awakeCount: 0, sleepingCount: 1, tier: 2),
            MeetingSlot(startDate: d1, segmentStart: d1, segmentEnd: date(hour: 18, timezoneId: "Asia/Shanghai"), durationMinutes: 60, workingCount: 1, awakeCount: 0, sleepingCount: 1, tier: 2)
        ]

        let groups = MeetingPlannerService.slotGroups(from: slots)

        XCTAssertEqual(groups.count, 1)
        let group = try! XCTUnwrap(groups.first)
        XCTAssertEqual(group.startDate, d0)
        XCTAssertEqual(group.endDate, date(hour: 18, timezoneId: "Asia/Shanghai"))
        XCTAssertEqual(group.optionStartDates, [d0, d1])
    }

    func testSlotGroupsMergeAdjacentSleepSegmentsRegardlessOfCounts() {
        let d0 = date(hour: 13, timezoneId: "Asia/Shanghai")
        let d1 = date(hour: 14, timezoneId: "Asia/Shanghai")
        let slots = [
            MeetingSlot(startDate: d0, segmentStart: d0, segmentEnd: d1, durationMinutes: 60, workingCount: 1, awakeCount: 0, sleepingCount: 1, tier: 2),
            MeetingSlot(startDate: d1, segmentStart: d1, segmentEnd: date(hour: 18, timezoneId: "Asia/Shanghai"), durationMinutes: 60, workingCount: 0, awakeCount: 0, sleepingCount: 2, tier: 2)
        ]

        let groups = MeetingPlannerService.slotGroups(from: slots)

        XCTAssertEqual(groups.count, 1)
        let group = try! XCTUnwrap(groups.first)
        XCTAssertEqual(group.startDate, d0)
        XCTAssertEqual(group.endDate, date(hour: 18, timezoneId: "Asia/Shanghai"))
        XCTAssertEqual(group.sleepingCount, 2)
        XCTAssertEqual(group.optionStartDates, [d0, d1])
    }

    func testSlotGroupsDoNotMergeAcrossGap() {
        let d0 = date(hour: 16, timezoneId: "Asia/Shanghai")
        let d1 = date(hour: 17, timezoneId: "Asia/Shanghai")
        let slots = [
            MeetingSlot(startDate: d0, segmentStart: d0, segmentEnd: date(hour: 16, minute: 30, timezoneId: "Asia/Shanghai"), durationMinutes: 30, workingCount: 2, awakeCount: 0, sleepingCount: 0, tier: 0),
            MeetingSlot(startDate: d1, segmentStart: d1, segmentEnd: date(hour: 17, minute: 30, timezoneId: "Asia/Shanghai"), durationMinutes: 30, workingCount: 2, awakeCount: 0, sleepingCount: 0, tier: 0)
        ]

        let groups = MeetingPlannerService.slotGroups(from: slots)

        XCTAssertEqual(groups.count, 2)
    }

    func testSlotGroupsEmptyInputReturnsEmpty() {
        XCTAssertTrue(MeetingPlannerService.slotGroups(from: []).isEmpty)
    }

    func testSlotGroupsUseNonOverlappingStartRanges() {
        let d0 = date(hour: 7, timezoneId: "Asia/Shanghai")
        let d1 = date(hour: 7, minute: 30, timezoneId: "Asia/Shanghai")
        let d2 = date(hour: 8, timezoneId: "Asia/Shanghai")
        let d3 = date(hour: 8, minute: 30, timezoneId: "Asia/Shanghai")
        let d4 = date(hour: 9, timezoneId: "Asia/Shanghai")
        let slots = [
            MeetingSlot(startDate: d0, segmentStart: d0, segmentEnd: date(hour: 9, minute: 30, timezoneId: "Asia/Shanghai"), durationMinutes: 60, workingCount: 2, awakeCount: 0, sleepingCount: 0, tier: 0),
            MeetingSlot(startDate: d1, segmentStart: d0, segmentEnd: date(hour: 9, minute: 30, timezoneId: "Asia/Shanghai"), durationMinutes: 60, workingCount: 2, awakeCount: 0, sleepingCount: 0, tier: 0),
            MeetingSlot(startDate: d2, segmentStart: d0, segmentEnd: date(hour: 9, minute: 30, timezoneId: "Asia/Shanghai"), durationMinutes: 60, workingCount: 2, awakeCount: 0, sleepingCount: 0, tier: 0),
            MeetingSlot(startDate: d3, segmentStart: d0, segmentEnd: date(hour: 9, minute: 30, timezoneId: "Asia/Shanghai"), durationMinutes: 60, workingCount: 2, awakeCount: 0, sleepingCount: 0, tier: 0),
            MeetingSlot(startDate: d4, segmentStart: d4, segmentEnd: date(hour: 10, timezoneId: "Asia/Shanghai"), durationMinutes: 60, workingCount: 1, awakeCount: 1, sleepingCount: 0, tier: 1)
        ]

        let groups = MeetingPlannerService.slotGroups(from: slots)

        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups[0].startDate, d0)
        XCTAssertEqual(groups[0].endDate, date(hour: 9, minute: 30, timezoneId: "Asia/Shanghai"))
        XCTAssertEqual(groups[1].startDate, d4)
        XCTAssertEqual(groups[1].endDate, date(hour: 10, timezoneId: "Asia/Shanghai"))
    }

    // MARK: - 整段会议区间状态

    func testStateOverIntervalEndingAfterWorkHoursIsOffWork() {
        let seoul = MeetingParticipant(
            id: "sel",
            cityName: "Seoul",
            cityEn: "Seoul",
            timezoneId: "Asia/Seoul",
            workStartHour: 9,
            workEndHour: 18,
            isLocal: false
        )
        // 17:30–18:30：开始在工作时间内，但 18:00–18:30 已下班 → 非工作时间
        let start = date(hour: 17, minute: 30, timezoneId: "Asia/Seoul")
        let end = date(hour: 18, minute: 30, timezoneId: "Asia/Seoul")
        XCTAssertEqual(
            MeetingPlannerService.state(of: seoul, from: start, to: end),
            .awake
        )
    }

    func testStateOverIntervalFullyWithinWorkHoursIsWorking() {
        let seoul = MeetingParticipant(
            id: "sel",
            cityName: "Seoul",
            cityEn: "Seoul",
            timezoneId: "Asia/Seoul",
            workStartHour: 9,
            workEndHour: 18,
            isLocal: false
        )
        let start = date(hour: 14, timezoneId: "Asia/Seoul")
        let end = date(hour: 15, timezoneId: "Asia/Seoul")
        XCTAssertEqual(
            MeetingPlannerService.state(of: seoul, from: start, to: end),
            .working
        )
    }

    func testStateOverIntervalTouchingOffWorkIsOffWork() {
        let seoul = MeetingParticipant(
            id: "sel",
            cityName: "Seoul",
            cityEn: "Seoul",
            timezoneId: "Asia/Seoul",
            workStartHour: 9,
            workEndHour: 18,
            isLocal: false
        )
        // 06:30–07:30：跨过 07:00 起床点 → 非工作时间
        let start = date(hour: 6, minute: 30, timezoneId: "Asia/Seoul")
        let end = date(hour: 7, minute: 30, timezoneId: "Asia/Seoul")
        XCTAssertEqual(
            MeetingPlannerService.state(of: seoul, from: start, to: end),
            .sleeping
        )
    }

    func testRecommendedSlotsSplitsAtWorkBoundary() {
        let beijing = MeetingParticipant(
            id: "bj",
            cityName: "Beijing",
            cityEn: "Beijing",
            timezoneId: "Asia/Shanghai",
            workStartHour: 9,
            workEndHour: 18,
            isLocal: true
        )
        let seoul = MeetingParticipant(
            id: "sel",
            cityName: "Seoul",
            cityEn: "Seoul",
            timezoneId: "Asia/Seoul",
            workStartHour: 9,
            workEndHour: 18,
            isLocal: false
        )
        let slots = MeetingPlannerService.recommendedSlots(
            participants: [beijing, seoul],
            localTimezoneId: "Asia/Shanghai",
            durationMinutes: 60,
            startDate: date(hour: 0, timezoneId: "Asia/Shanghai"),
            endDate: date(hour: 0, timezoneId: "Asia/Shanghai"),
            date: date(hour: 0, timezoneId: "Asia/Shanghai")
        )

        // 09:00 北京 = 10:00 首尔；共同工作时段到北京 17:00 结束
        let allWorking = slots.first { $0.tier == 0 }
        XCTAssertEqual(allWorking?.startDate, date(hour: 9, timezoneId: "Asia/Shanghai"))
        // 17:00 北京 = 18:00 首尔下班后的状态时段 → 不算全员工作
        let lateSlot = slots.first { $0.startDate == date(hour: 17, timezoneId: "Asia/Shanghai") }
        XCTAssertEqual(lateSlot?.tier, 1)
        XCTAssertEqual(lateSlot?.awakeCount, 1)
    }

    @MainActor
    func testSlotDetailDayPrefixUsesCalendarDay() {
        let beijing = MeetingParticipant(
            id: "bj",
            cityName: "Beijing",
            cityEn: "Beijing",
            timezoneId: "Asia/Shanghai",
            workStartHour: 9,
            workEndHour: 18,
            isLocal: true
        )
        let calgary = MeetingParticipant(
            id: "yyc",
            cityName: "Calgary",
            cityEn: "Calgary",
            timezoneId: "America/Edmonton",
            workStartHour: 9,
            workEndHour: 18,
            isLocal: false
        )
        let seoul = MeetingParticipant(
            id: "sel",
            cityName: "Seoul",
            cityEn: "Seoul",
            timezoneId: "Asia/Seoul",
            workStartHour: 9,
            workEndHour: 18,
            isLocal: false
        )
        let suiteName = "offtime-meeting-slot-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }
        let viewModel = MeetingViewModel(defaults: defaults)
        viewModel.participants = [beijing, calgary, seoul]
        viewModel.selectedIDs = ["bj", "yyc", "sel"]
        viewModel.localTimezoneId = "Asia/Shanghai"

        let start = date(hour: 16, minute: 30, timezoneId: "Asia/Shanghai")
        viewModel.meetingDate = start
        let detail = viewModel.slotDetail(startDate: start, durationMinutes: 60, use24Hour: true)

        // 北京 16:30 时：卡尔加里同日 02:30、首尔同日 17:30，均不应出现「昨日/次日」前缀
        XCTAssertEqual(detail.rows.first { $0.id == "bj" }?.timeText, "16:30–17:30")
        XCTAssertEqual(detail.rows.first { $0.id == "yyc" }?.timeText, "02:30–03:30")
        XCTAssertEqual(detail.rows.first { $0.id == "sel" }?.timeText, "17:30–18:30")
        // 首尔 17:30–18:30 已跨过 18:00 下班时间 → 非工作时间
        XCTAssertEqual(detail.rows.first { $0.id == "sel" }?.state, .awake)
    }

    @MainActor
    func testMeetingDateWindowMarksCustomWorkdayAvailability() {
        let local = MeetingParticipant(
            id: "local",
            cityName: "上海市",
            cityEn: "Shanghai",
            timezoneId: "Asia/Shanghai",
            workStartHour: 9,
            workEndHour: 18,
            workdays: .mondayToFriday,
            isLocal: true
        )
        let target = MeetingParticipant(
            id: "target",
            cityName: "迪拜",
            cityEn: "Dubai",
            timezoneId: "Asia/Shanghai",
            workStartHour: 9,
            workEndHour: 18,
            workdays: .sundayToThursday,
            isLocal: false
        )
        let suiteName = "offtime-meeting-date-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }
        let viewModel = MeetingViewModel(defaults: defaults)
        let fridayNoon = date(hour: 12, timezoneId: "Asia/Shanghai")
        viewModel.localTimezoneId = "Asia/Shanghai"
        viewModel.currentDate = fridayNoon
        viewModel.meetingDate = fridayNoon
        viewModel.participants = [local, target]
        viewModel.selectedIDs = [local.id, target.id]

        let availability = viewModel.dateAvailability

        XCTAssertEqual(availability.count, 14)
        // 周五目标城市休息，周日本地城市休息；周一双方都进入共同工作日。
        XCTAssertEqual(availability[0].status, .needsCoordination)
        XCTAssertEqual(availability[2].status, .needsCoordination)
        XCTAssertEqual(availability[3].status, .allContactable)
        XCTAssertGreaterThan(availability[3].allContactableWindowCount, 0)

        guard case .next(let nextDate) = viewModel.currentContactStatus else {
            return XCTFail("Expected the next shared contactable time")
        }
        XCTAssertEqual(shanghaiCalendar().component(.day, from: nextDate), 24)
        XCTAssertEqual(shanghaiCalendar().component(.hour, from: nextDate), 9)
    }

    @MainActor
    func testMeetingDateWindowIncludesFourteenNaturalDays() {
        let suiteName = "offtime-meeting-window-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }
        let viewModel = MeetingViewModel(defaults: defaults)
        viewModel.localTimezoneId = "Asia/Shanghai"
        viewModel.currentDate = date(hour: 12, timezoneId: "Asia/Shanghai")

        XCTAssertEqual(viewModel.dateAvailability.count, 14)
        XCTAssertEqual(
            viewModel.dateAvailability.map(\.date),
            viewModel.dateOptions
        )
    }

    func testMeetingSlotsUseWallClockAcrossDST() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let participant = MeetingParticipant(
            id: "ny",
            cityName: "New York",
            cityEn: "New York",
            timezoneId: "America/New_York",
            workStartMinutes: 7 * 60,
            workEndMinutes: 23 * 60,
            workdays: .everyDay,
            isLocal: true
        )

        for (month, day, expectedCount) in [
            (3, 8, MinuteTime.slotCount - 2),
            (11, 1, MinuteTime.slotCount)
        ] {
            let dayStart = try XCTUnwrap(
                calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 0))
            )
            let slots = MeetingPlannerService.recommendedSlots(
                participants: [participant],
                localTimezoneId: "America/New_York",
                durationMinutes: 30,
                startDate: dayStart,
                endDate: dayStart,
                date: dayStart.addingTimeInterval(-1)
            )

            XCTAssertEqual(slots.count, expectedCount)
            XCTAssertEqual(Set(slots.map(\.startDate)).count, slots.count)
            XCTAssertTrue(slots.allSatisfy {
                calendar.component(.minute, from: $0.startDate).isMultiple(of: MinuteTime.stepMinutes)
            })

            let maxOverlap = MeetingPlannerService.maxOverlapMinutes(
                participants: [participant],
                localTimezoneId: "America/New_York",
                startDate: dayStart,
                endDate: dayStart,
                date: dayStart.addingTimeInterval(-1)
            )
            XCTAssertEqual(maxOverlap, 16 * MinuteTime.minutesPerHour)
        }
    }
}

private final class MeetingCalendarBusyIntervalQueryRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var starts: [Date] = []

    @discardableResult
    func record(_ startDate: Date) -> Int {
        lock.lock()
        defer { lock.unlock() }
        starts.append(startDate)
        return starts.count
    }

    var queryCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return starts.count
    }
}
