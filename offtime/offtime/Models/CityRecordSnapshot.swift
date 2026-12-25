import Foundation

/// SwiftData 模型不能跨 Actor 传递；后台读取时转换为纯值快照，再回到主线程重建展示模型。
nonisolated struct CityRecordSnapshot: Sendable, Identifiable, Equatable {
    let id: UUID
    let cityName: String
    let cityEn: String
    let customName: String?
    let timezoneId: String
    let country: String
    let sortIndex: Int
    let workStartMinutes: Int
    let workEndMinutes: Int
    let localWorkStartMinutes: Int
    let localWorkEndMinutes: Int
    let workdayMaskRaw: Int?

    init(city: CityModel) {
        let workHours = city.workHours
        let localWorkHours = city.localWorkHours
        id = city.id
        cityName = city.cityName
        cityEn = city.cityEn
        customName = CityDisplay.normalizedCustomName(city.customName)
        timezoneId = city.timezoneId
        country = city.country
        sortIndex = city.sortIndex
        workStartMinutes = workHours.startMinutes
        workEndMinutes = workHours.endMinutes
        localWorkStartMinutes = localWorkHours.startMinutes
        localWorkEndMinutes = localWorkHours.endMinutes
        workdayMaskRaw = city.workdayMaskRaw
    }

    var workHours: WorkHours {
        WorkHours(
            startMinutes: workStartMinutes,
            endMinutes: workEndMinutes
        ).sanitized()
    }

    var localWorkHours: WorkHours {
        WorkHours(
            startMinutes: localWorkStartMinutes,
            endMinutes: localWorkEndMinutes
        ).sanitized()
    }

    var workdays: Workweek {
        Workweek(storedRawValue: workdayMaskRaw)
    }

    @MainActor
    func makeModel() -> CityModel {
        CityModel(
            id: id,
            cityName: cityName,
            cityEn: cityEn,
            customName: customName,
            timezoneId: timezoneId,
            country: country,
            sortIndex: sortIndex,
            workStartMinutes: workStartMinutes,
            workEndMinutes: workEndMinutes,
            localWorkStartMinutes: localWorkStartMinutes,
            localWorkEndMinutes: localWorkEndMinutes,
            workdayMaskRaw: workdayMaskRaw
        )
    }
}
