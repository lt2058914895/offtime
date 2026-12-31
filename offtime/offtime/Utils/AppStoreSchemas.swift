import Foundation
import SwiftData

/// 1.x 的持久化结构。实例字段必须与旧版本完全一致，供真实旧库迁移测试创建 V1 store。
enum AppStoreSchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [CityModel.self, MeetingModel.self, ReminderModel.self]
    }

    @Model
    final class CityModel {
        var id: UUID
        var cityName: String
        var cityEn: String
        var timezoneId: String
        var country: String = ""
        var sortIndex: Int
        var workStartHour: Int = 9
        var workEndHour: Int = 18
        var localWorkStart: Int = 9
        var localWorkEnd: Int = 18
        var workStartMinutes: Int?
        var workEndMinutes: Int?
        var localWorkStartMinutes: Int?
        var localWorkEndMinutes: Int?

        init(
            id: UUID = UUID(),
            cityName: String,
            cityEn: String,
            timezoneId: String,
            country: String = "",
            sortIndex: Int = 0,
            workStartHour: Int = 9,
            workEndHour: Int = 18,
            localWorkStart: Int = 9,
            localWorkEnd: Int = 18,
            workStartMinutes: Int? = nil,
            workEndMinutes: Int? = nil,
            localWorkStartMinutes: Int? = nil,
            localWorkEndMinutes: Int? = nil
        ) {
            self.id = id
            self.cityName = cityName
            self.cityEn = cityEn
            self.timezoneId = timezoneId
            self.country = country
            self.sortIndex = sortIndex
            self.workStartHour = workStartHour
            self.workEndHour = workEndHour
            self.localWorkStart = localWorkStart
            self.localWorkEnd = localWorkEnd
            self.workStartMinutes = workStartMinutes
            self.workEndMinutes = workEndMinutes
            self.localWorkStartMinutes = localWorkStartMinutes
            self.localWorkEndMinutes = localWorkEndMinutes
        }
    }

    @Model
    final class MeetingModel {
        var id: UUID
        var startDate: Date
        var durationMinutes: Int
        var localTimezoneId: String
        var participantNames: [String]
        var participantEnNames: [String]
        var participantTimezoneIds: [String]?
        var createdAt: Date
        var title: String?
        var notes: String?
        var reminderLeadTimeMinutes: Int?
        var scheduleSourceRaw: String?
        var notificationIdentifier: String?
        var calendarIntegrationKey: String?

        init(
            id: UUID = UUID(),
            startDate: Date,
            durationMinutes: Int,
            localTimezoneId: String,
            participantNames: [String],
            participantEnNames: [String] = [],
            participantTimezoneIds: [String]? = nil,
            createdAt: Date = Date(),
            title: String? = nil,
            notes: String? = nil,
            reminderLeadTimeMinutes: Int? = nil,
            scheduleSourceRaw: String? = "inAppReminder",
            notificationIdentifier: String? = nil,
            calendarIntegrationKey: String? = nil
        ) {
            self.id = id
            self.startDate = startDate
            self.durationMinutes = durationMinutes
            self.localTimezoneId = localTimezoneId
            self.participantNames = participantNames
            self.participantEnNames = participantEnNames
            self.participantTimezoneIds = participantTimezoneIds
            self.createdAt = createdAt
            self.title = title
            self.notes = notes
            self.reminderLeadTimeMinutes = reminderLeadTimeMinutes
            self.scheduleSourceRaw = scheduleSourceRaw
            self.notificationIdentifier = notificationIdentifier
            self.calendarIntegrationKey = calendarIntegrationKey
        }
    }

    @Model
    final class ReminderModel {
        var id: UUID
        var cityID: UUID
        var cityName: String
        var timezoneId: String
        var hour: Int
        var minute: Int
        var weekdaysOnly: Bool
        var weekdayPolicyRaw: String?
        var targetTimezoneId: String
        var targetHour: Int
        var targetMinute: Int
        var isPaused: Bool = false
        var triggerCityName: String?
        var triggerCityEn: String?
        var createdAt: Date

        init(
            id: UUID = UUID(),
            cityID: UUID,
            cityName: String,
            timezoneId: String,
            hour: Int,
            minute: Int,
            weekdaysOnly: Bool,
            weekdayPolicyRaw: String?,
            targetTimezoneId: String,
            targetHour: Int,
            targetMinute: Int,
            isPaused: Bool = false,
            triggerCityName: String? = nil,
            triggerCityEn: String? = nil,
            createdAt: Date = Date()
        ) {
            self.id = id
            self.cityID = cityID
            self.cityName = cityName
            self.timezoneId = timezoneId
            self.hour = hour
            self.minute = minute
            self.weekdaysOnly = weekdaysOnly
            self.weekdayPolicyRaw = weekdayPolicyRaw
            self.targetTimezoneId = targetTimezoneId
            self.targetHour = targetHour
            self.targetMinute = targetMinute
            self.isPaused = isPaused
            self.triggerCityName = triggerCityName
            self.triggerCityEn = triggerCityEn
            self.createdAt = createdAt
        }
    }
}

/// 2.0 的持久化结构。字段必须与已发布版本保持一致，不能直接引用会继续演进的运行时模型。
enum AppStoreSchemaV2: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [CityModel.self, MeetingModel.self, ReminderModel.self]
    }

    @Model
    final class CityModel {
        var id: UUID
        var cityName: String
        var cityEn: String
        var timezoneId: String
        var country: String = ""
        var sortIndex: Int
        var workStartHour: Int = 8
        var workEndHour: Int = 22
        var localWorkStart: Int = 8
        var localWorkEnd: Int = 22
        var workStartMinutes: Int?
        var workEndMinutes: Int?
        var localWorkStartMinutes: Int?
        var localWorkEndMinutes: Int?
        var workdayMaskRaw: Int?

        init(
            id: UUID = UUID(),
            cityName: String,
            cityEn: String,
            timezoneId: String,
            country: String = "",
            sortIndex: Int = 0,
            workStartHour: Int = 8,
            workEndHour: Int = 22,
            localWorkStart: Int = 8,
            localWorkEnd: Int = 22,
            workStartMinutes: Int? = nil,
            workEndMinutes: Int? = nil,
            localWorkStartMinutes: Int? = nil,
            localWorkEndMinutes: Int? = nil,
            workdayMaskRaw: Int? = nil
        ) {
            self.id = id
            self.cityName = cityName
            self.cityEn = cityEn
            self.timezoneId = timezoneId
            self.country = country
            self.sortIndex = sortIndex
            self.workStartHour = workStartHour
            self.workEndHour = workEndHour
            self.localWorkStart = localWorkStart
            self.localWorkEnd = localWorkEnd
            self.workStartMinutes = workStartMinutes
            self.workEndMinutes = workEndMinutes
            self.localWorkStartMinutes = localWorkStartMinutes
            self.localWorkEndMinutes = localWorkEndMinutes
            self.workdayMaskRaw = workdayMaskRaw
        }
    }

    @Model
    final class MeetingModel {
        var id: UUID
        var startDate: Date
        var durationMinutes: Int
        var localTimezoneId: String
        var participantNames: [String]
        var participantEnNames: [String]
        var participantTimezoneIds: [String]?
        var createdAt: Date
        var title: String?
        var notes: String?
        var reminderLeadTimeMinutes: Int?
        var scheduleSourceRaw: String?
        var notificationIdentifier: String?
        var calendarIntegrationKey: String?

        init(
            id: UUID = UUID(),
            startDate: Date,
            durationMinutes: Int,
            localTimezoneId: String,
            participantNames: [String],
            participantEnNames: [String] = [],
            participantTimezoneIds: [String]? = nil,
            createdAt: Date = Date(),
            title: String? = nil,
            notes: String? = nil,
            reminderLeadTimeMinutes: Int? = nil,
            scheduleSourceRaw: String? = "inAppReminder",
            notificationIdentifier: String? = nil,
            calendarIntegrationKey: String? = nil
        ) {
            self.id = id
            self.startDate = startDate
            self.durationMinutes = durationMinutes
            self.localTimezoneId = localTimezoneId
            self.participantNames = participantNames
            self.participantEnNames = participantEnNames
            self.participantTimezoneIds = participantTimezoneIds
            self.createdAt = createdAt
            self.title = title
            self.notes = notes
            self.reminderLeadTimeMinutes = reminderLeadTimeMinutes
            self.scheduleSourceRaw = scheduleSourceRaw
            self.notificationIdentifier = notificationIdentifier
            self.calendarIntegrationKey = calendarIntegrationKey
        }
    }

    @Model
    final class ReminderModel {
        var id: UUID
        var cityID: UUID
        var cityName: String
        var timezoneId: String
        var hour: Int
        var minute: Int
        var weekdaysOnly: Bool
        var weekdayPolicyRaw: String?
        var targetTimezoneId: String
        var targetHour: Int
        var targetMinute: Int
        var isPaused: Bool = false
        var triggerCityName: String?
        var triggerCityEn: String?
        var createdAt: Date

        init(
            id: UUID = UUID(),
            cityID: UUID,
            cityName: String,
            timezoneId: String,
            hour: Int,
            minute: Int,
            weekdaysOnly: Bool,
            weekdayPolicyRaw: String?,
            targetTimezoneId: String,
            targetHour: Int,
            targetMinute: Int,
            isPaused: Bool = false,
            triggerCityName: String? = nil,
            triggerCityEn: String? = nil,
            createdAt: Date = Date()
        ) {
            self.id = id
            self.cityID = cityID
            self.cityName = cityName
            self.timezoneId = timezoneId
            self.hour = hour
            self.minute = minute
            self.weekdaysOnly = weekdaysOnly
            self.weekdayPolicyRaw = weekdayPolicyRaw
            self.targetTimezoneId = targetTimezoneId
            self.targetHour = targetHour
            self.targetMinute = targetMinute
            self.isPaused = isPaused
            self.triggerCityName = triggerCityName
            self.triggerCityEn = triggerCityEn
            self.createdAt = createdAt
        }
    }
}

/// 3.0 的持久化结构：周期会议字段。字段必须冻结，不能引用继续演进的运行时模型。
enum AppStoreSchemaV3: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(3, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [CityModel.self, MeetingModel.self, ReminderModel.self]
    }

    @Model
    final class CityModel {
        var id: UUID
        var cityName: String
        var cityEn: String
        var timezoneId: String
        var country: String = ""
        var sortIndex: Int
        var workStartHour: Int = 8
        var workEndHour: Int = 22
        var localWorkStart: Int = 8
        var localWorkEnd: Int = 22
        var workStartMinutes: Int?
        var workEndMinutes: Int?
        var localWorkStartMinutes: Int?
        var localWorkEndMinutes: Int?
        var workdayMaskRaw: Int?

        init(
            id: UUID = UUID(),
            cityName: String,
            cityEn: String,
            timezoneId: String,
            country: String = "",
            sortIndex: Int = 0,
            workStartHour: Int = 8,
            workEndHour: Int = 22,
            localWorkStart: Int = 8,
            localWorkEnd: Int = 22,
            workStartMinutes: Int? = nil,
            workEndMinutes: Int? = nil,
            localWorkStartMinutes: Int? = nil,
            localWorkEndMinutes: Int? = nil,
            workdayMaskRaw: Int? = nil
        ) {
            self.id = id
            self.cityName = cityName
            self.cityEn = cityEn
            self.timezoneId = timezoneId
            self.country = country
            self.sortIndex = sortIndex
            self.workStartHour = workStartHour
            self.workEndHour = workEndHour
            self.localWorkStart = localWorkStart
            self.localWorkEnd = localWorkEnd
            self.workStartMinutes = workStartMinutes
            self.workEndMinutes = workEndMinutes
            self.localWorkStartMinutes = localWorkStartMinutes
            self.localWorkEndMinutes = localWorkEndMinutes
            self.workdayMaskRaw = workdayMaskRaw
        }
    }

    @Model
    final class MeetingModel {
        var id: UUID
        var startDate: Date
        var durationMinutes: Int
        var localTimezoneId: String
        var participantNames: [String]
        var participantEnNames: [String]
        var participantTimezoneIds: [String]?
        var createdAt: Date
        var title: String?
        var notes: String?
        var reminderLeadTimeMinutes: Int?
        var scheduleSourceRaw: String?
        var notificationIdentifier: String?
        var calendarIntegrationKey: String?
        var recurrenceFrequencyRaw: String?
        var recurrenceAnchorTimezoneId: String?
        var recurrenceEndDate: Date?

        init(
            id: UUID = UUID(),
            startDate: Date,
            durationMinutes: Int,
            localTimezoneId: String,
            participantNames: [String],
            participantEnNames: [String] = [],
            participantTimezoneIds: [String]? = nil,
            createdAt: Date = Date(),
            title: String? = nil,
            notes: String? = nil,
            reminderLeadTimeMinutes: Int? = nil,
            scheduleSourceRaw: String? = "inAppReminder",
            notificationIdentifier: String? = nil,
            calendarIntegrationKey: String? = nil,
            recurrenceFrequencyRaw: String? = nil,
            recurrenceAnchorTimezoneId: String? = nil,
            recurrenceEndDate: Date? = nil
        ) {
            self.id = id
            self.startDate = startDate
            self.durationMinutes = durationMinutes
            self.localTimezoneId = localTimezoneId
            self.participantNames = participantNames
            self.participantEnNames = participantEnNames
            self.participantTimezoneIds = participantTimezoneIds
            self.createdAt = createdAt
            self.title = title
            self.notes = notes
            self.reminderLeadTimeMinutes = reminderLeadTimeMinutes
            self.scheduleSourceRaw = scheduleSourceRaw
            self.notificationIdentifier = notificationIdentifier
            self.calendarIntegrationKey = calendarIntegrationKey
            self.recurrenceFrequencyRaw = recurrenceFrequencyRaw
            self.recurrenceAnchorTimezoneId = recurrenceAnchorTimezoneId
            self.recurrenceEndDate = recurrenceEndDate
        }
    }

    @Model
    final class ReminderModel {
        var id: UUID
        var cityID: UUID
        var cityName: String
        var timezoneId: String
        var hour: Int
        var minute: Int
        var weekdaysOnly: Bool
        var weekdayPolicyRaw: String?
        var targetTimezoneId: String
        var targetHour: Int
        var targetMinute: Int
        var isPaused: Bool = false
        var triggerCityName: String?
        var triggerCityEn: String?
        var createdAt: Date

        init(
            id: UUID = UUID(),
            cityID: UUID,
            cityName: String,
            timezoneId: String,
            hour: Int,
            minute: Int,
            weekdaysOnly: Bool,
            weekdayPolicyRaw: String?,
            targetTimezoneId: String,
            targetHour: Int,
            targetMinute: Int,
            isPaused: Bool = false,
            triggerCityName: String? = nil,
            triggerCityEn: String? = nil,
            createdAt: Date = Date()
        ) {
            self.id = id
            self.cityID = cityID
            self.cityName = cityName
            self.timezoneId = timezoneId
            self.hour = hour
            self.minute = minute
            self.weekdaysOnly = weekdaysOnly
            self.weekdayPolicyRaw = weekdayPolicyRaw
            self.targetTimezoneId = targetTimezoneId
            self.targetHour = targetHour
            self.targetMinute = targetMinute
            self.isPaused = isPaused
            self.triggerCityName = triggerCityName
            self.triggerCityEn = triggerCityEn
            self.createdAt = createdAt
        }
    }
}

/// 4.0 的持久化结构：城市自定义称呼、日程参与者称呼和本地参与者标记。
/// 字段必须冻结，不能引用继续演进的运行时模型。
enum AppStoreSchemaV4: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(4, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [
            AppStoreSchemaV4.CityModel.self,
            AppStoreSchemaV4.MeetingModel.self,
            AppStoreSchemaV4.ReminderModel.self
        ]
    }

    @Model
    final class CityModel {
        var id: UUID
        var cityName: String
        var cityEn: String
        var customName: String?
        var timezoneId: String
        var country: String = ""
        var sortIndex: Int
        var workStartHour: Int = 8
        var workEndHour: Int = 22
        var localWorkStart: Int = 8
        var localWorkEnd: Int = 22
        var workStartMinutes: Int?
        var workEndMinutes: Int?
        var localWorkStartMinutes: Int?
        var localWorkEndMinutes: Int?
        var workdayMaskRaw: Int?

        init(
            id: UUID = UUID(),
            cityName: String,
            cityEn: String,
            customName: String? = nil,
            timezoneId: String,
            country: String = "",
            sortIndex: Int = 0,
            workStartHour: Int = 8,
            workEndHour: Int = 22,
            localWorkStart: Int = 8,
            localWorkEnd: Int = 22,
            workStartMinutes: Int? = nil,
            workEndMinutes: Int? = nil,
            localWorkStartMinutes: Int? = nil,
            localWorkEndMinutes: Int? = nil,
            workdayMaskRaw: Int? = nil
        ) {
            self.id = id
            self.cityName = cityName
            self.cityEn = cityEn
            self.customName = customName
            self.timezoneId = timezoneId
            self.country = country
            self.sortIndex = sortIndex
            self.workStartHour = workStartHour
            self.workEndHour = workEndHour
            self.localWorkStart = localWorkStart
            self.localWorkEnd = localWorkEnd
            self.workStartMinutes = workStartMinutes
            self.workEndMinutes = workEndMinutes
            self.localWorkStartMinutes = localWorkStartMinutes
            self.localWorkEndMinutes = localWorkEndMinutes
            self.workdayMaskRaw = workdayMaskRaw
        }
    }

    @Model
    final class MeetingModel {
        var id: UUID
        var startDate: Date
        var durationMinutes: Int
        var localTimezoneId: String
        var participantNames: [String]
        var participantEnNames: [String]
        var participantTimezoneIds: [String]?
        var participantCustomNames: [String]?
        var participantLocalFlags: [Bool]?
        var createdAt: Date
        var title: String?
        var notes: String?
        var reminderLeadTimeMinutes: Int?
        var scheduleSourceRaw: String?
        var notificationIdentifier: String?
        var calendarIntegrationKey: String?
        var recurrenceFrequencyRaw: String?
        var recurrenceAnchorTimezoneId: String?
        var recurrenceEndDate: Date?

        init(
            id: UUID = UUID(),
            startDate: Date,
            durationMinutes: Int,
            localTimezoneId: String,
            participantNames: [String],
            participantEnNames: [String] = [],
            participantTimezoneIds: [String]? = nil,
            participantCustomNames: [String]? = nil,
            participantLocalFlags: [Bool]? = nil,
            createdAt: Date = Date(),
            title: String? = nil,
            notes: String? = nil,
            reminderLeadTimeMinutes: Int? = nil,
            scheduleSourceRaw: String? = "inAppReminder",
            notificationIdentifier: String? = nil,
            calendarIntegrationKey: String? = nil,
            recurrenceFrequencyRaw: String? = nil,
            recurrenceAnchorTimezoneId: String? = nil,
            recurrenceEndDate: Date? = nil
        ) {
            self.id = id
            self.startDate = startDate
            self.durationMinutes = durationMinutes
            self.localTimezoneId = localTimezoneId
            self.participantNames = participantNames
            self.participantEnNames = participantEnNames
            self.participantTimezoneIds = participantTimezoneIds
            self.participantCustomNames = participantCustomNames
            self.participantLocalFlags = participantLocalFlags
            self.createdAt = createdAt
            self.title = title
            self.notes = notes
            self.reminderLeadTimeMinutes = reminderLeadTimeMinutes
            self.scheduleSourceRaw = scheduleSourceRaw
            self.notificationIdentifier = notificationIdentifier
            self.calendarIntegrationKey = calendarIntegrationKey
            self.recurrenceFrequencyRaw = recurrenceFrequencyRaw
            self.recurrenceAnchorTimezoneId = recurrenceAnchorTimezoneId
            self.recurrenceEndDate = recurrenceEndDate
        }
    }

    @Model
    final class ReminderModel {
        var id: UUID
        var cityID: UUID
        var cityName: String
        var timezoneId: String
        var hour: Int
        var minute: Int
        var weekdaysOnly: Bool
        var weekdayPolicyRaw: String?
        var targetTimezoneId: String
        var targetHour: Int
        var targetMinute: Int
        var isPaused: Bool = false
        var triggerCityName: String?
        var triggerCityEn: String?
        var createdAt: Date

        init(
            id: UUID = UUID(),
            cityID: UUID,
            cityName: String,
            timezoneId: String,
            hour: Int,
            minute: Int,
            weekdaysOnly: Bool,
            weekdayPolicyRaw: String?,
            targetTimezoneId: String,
            targetHour: Int,
            targetMinute: Int,
            isPaused: Bool = false,
            triggerCityName: String? = nil,
            triggerCityEn: String? = nil,
            createdAt: Date = Date()
        ) {
            self.id = id
            self.cityID = cityID
            self.cityName = cityName
            self.timezoneId = timezoneId
            self.hour = hour
            self.minute = minute
            self.weekdaysOnly = weekdaysOnly
            self.weekdayPolicyRaw = weekdayPolicyRaw
            self.targetTimezoneId = targetTimezoneId
            self.targetHour = targetHour
            self.targetMinute = targetMinute
            self.isPaused = isPaused
            self.triggerCityName = triggerCityName
            self.triggerCityEn = triggerCityEn
            self.createdAt = createdAt
        }
    }
}

/// 5.0 的持久化结构：新增常用参与者组合。
/// 字段必须冻结，不能引用继续演进的运行时模型。
enum AppStoreSchemaV5: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(5, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [
            AppStoreSchemaV5.CityModel.self,
            AppStoreSchemaV5.MeetingModel.self,
            AppStoreSchemaV5.ReminderModel.self,
            AppStoreSchemaV5.MeetingParticipantGroupModel.self
        ]
    }

    @Model
    final class CityModel {
        var id: UUID
        var cityName: String
        var cityEn: String
        var customName: String?
        var timezoneId: String
        var country: String = ""
        var sortIndex: Int
        var workStartHour: Int = 8
        var workEndHour: Int = 22
        var localWorkStart: Int = 8
        var localWorkEnd: Int = 22
        var workStartMinutes: Int?
        var workEndMinutes: Int?
        var localWorkStartMinutes: Int?
        var localWorkEndMinutes: Int?
        var workdayMaskRaw: Int?

        init(
            id: UUID = UUID(),
            cityName: String,
            cityEn: String,
            customName: String? = nil,
            timezoneId: String,
            country: String = "",
            sortIndex: Int = 0,
            workStartHour: Int = 8,
            workEndHour: Int = 22,
            localWorkStart: Int = 8,
            localWorkEnd: Int = 22,
            workStartMinutes: Int? = nil,
            workEndMinutes: Int? = nil,
            localWorkStartMinutes: Int? = nil,
            localWorkEndMinutes: Int? = nil,
            workdayMaskRaw: Int? = nil
        ) {
            self.id = id
            self.cityName = cityName
            self.cityEn = cityEn
            self.customName = customName
            self.timezoneId = timezoneId
            self.country = country
            self.sortIndex = sortIndex
            self.workStartHour = workStartHour
            self.workEndHour = workEndHour
            self.localWorkStart = localWorkStart
            self.localWorkEnd = localWorkEnd
            self.workStartMinutes = workStartMinutes
            self.workEndMinutes = workEndMinutes
            self.localWorkStartMinutes = localWorkStartMinutes
            self.localWorkEndMinutes = localWorkEndMinutes
            self.workdayMaskRaw = workdayMaskRaw
        }
    }

    @Model
    final class MeetingModel {
        var id: UUID
        var startDate: Date
        var durationMinutes: Int
        var localTimezoneId: String
        var participantNames: [String]
        var participantEnNames: [String]
        var participantTimezoneIds: [String]?
        var participantCustomNames: [String]?
        var participantLocalFlags: [Bool]?
        var createdAt: Date
        var title: String?
        var notes: String?
        var reminderLeadTimeMinutes: Int?
        var scheduleSourceRaw: String?
        var notificationIdentifier: String?
        var calendarIntegrationKey: String?
        var recurrenceFrequencyRaw: String?
        var recurrenceAnchorTimezoneId: String?
        var recurrenceEndDate: Date?

        init(
            id: UUID = UUID(),
            startDate: Date,
            durationMinutes: Int,
            localTimezoneId: String,
            participantNames: [String],
            participantEnNames: [String] = [],
            participantTimezoneIds: [String]? = nil,
            participantCustomNames: [String]? = nil,
            participantLocalFlags: [Bool]? = nil,
            createdAt: Date = Date(),
            title: String? = nil,
            notes: String? = nil,
            reminderLeadTimeMinutes: Int? = nil,
            scheduleSourceRaw: String? = "inAppReminder",
            notificationIdentifier: String? = nil,
            calendarIntegrationKey: String? = nil,
            recurrenceFrequencyRaw: String? = nil,
            recurrenceAnchorTimezoneId: String? = nil,
            recurrenceEndDate: Date? = nil
        ) {
            self.id = id
            self.startDate = startDate
            self.durationMinutes = durationMinutes
            self.localTimezoneId = localTimezoneId
            self.participantNames = participantNames
            self.participantEnNames = participantEnNames
            self.participantTimezoneIds = participantTimezoneIds
            self.participantCustomNames = participantCustomNames
            self.participantLocalFlags = participantLocalFlags
            self.createdAt = createdAt
            self.title = title
            self.notes = notes
            self.reminderLeadTimeMinutes = reminderLeadTimeMinutes
            self.scheduleSourceRaw = scheduleSourceRaw
            self.notificationIdentifier = notificationIdentifier
            self.calendarIntegrationKey = calendarIntegrationKey
            self.recurrenceFrequencyRaw = recurrenceFrequencyRaw
            self.recurrenceAnchorTimezoneId = recurrenceAnchorTimezoneId
            self.recurrenceEndDate = recurrenceEndDate
        }
    }

    @Model
    final class ReminderModel {
        var id: UUID
        var cityID: UUID
        var cityName: String
        var timezoneId: String
        var hour: Int
        var minute: Int
        var weekdaysOnly: Bool
        var weekdayPolicyRaw: String?
        var targetTimezoneId: String
        var targetHour: Int
        var targetMinute: Int
        var isPaused: Bool = false
        var triggerCityName: String?
        var triggerCityEn: String?
        var createdAt: Date

        init(
            id: UUID = UUID(),
            cityID: UUID,
            cityName: String,
            timezoneId: String,
            hour: Int,
            minute: Int,
            weekdaysOnly: Bool,
            weekdayPolicyRaw: String?,
            targetTimezoneId: String,
            targetHour: Int,
            targetMinute: Int,
            isPaused: Bool = false,
            triggerCityName: String? = nil,
            triggerCityEn: String? = nil,
            createdAt: Date = Date()
        ) {
            self.id = id
            self.cityID = cityID
            self.cityName = cityName
            self.timezoneId = timezoneId
            self.hour = hour
            self.minute = minute
            self.weekdaysOnly = weekdaysOnly
            self.weekdayPolicyRaw = weekdayPolicyRaw
            self.targetTimezoneId = targetTimezoneId
            self.targetHour = targetHour
            self.targetMinute = targetMinute
            self.isPaused = isPaused
            self.triggerCityName = triggerCityName
            self.triggerCityEn = triggerCityEn
            self.createdAt = createdAt
        }
    }

    @Model
    final class MeetingParticipantGroupModel {
        var id: UUID
        var name: String
        var memberIDs: [String]
        var sortIndex: Int
        var createdAt: Date
        var updatedAt: Date

        init(
            id: UUID = UUID(),
            name: String,
            memberIDs: [String],
            sortIndex: Int = 0,
            createdAt: Date = Date(),
            updatedAt: Date = Date()
        ) {
            self.id = id
            self.name = name
            self.memberIDs = memberIDs
            self.sortIndex = sortIndex
            self.createdAt = createdAt
            self.updatedAt = updatedAt
        }
    }
}

/// 6.0 的持久化结构：兼容默认值与 V5 字段相同，继续使用冻结的 V5 实体定义。
enum AppStoreSchemaV6: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(6, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [
            AppStoreSchemaV5.CityModel.self,
            AppStoreSchemaV5.MeetingModel.self,
            AppStoreSchemaV5.ReminderModel.self,
            AppStoreSchemaV5.MeetingParticipantGroupModel.self
        ]
    }

    typealias CityModel = AppStoreSchemaV5.CityModel
    typealias MeetingModel = AppStoreSchemaV5.MeetingModel
    typealias ReminderModel = AppStoreSchemaV5.ReminderModel
    typealias MeetingParticipantGroupModel =
        AppStoreSchemaV5.MeetingParticipantGroupModel
}

/// 当前版本持久化结构：新增同步合并时间。
enum AppStoreSchemaV7: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(7, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [
            CityModel.self,
            MeetingModel.self,
            ReminderModel.self,
            MeetingParticipantGroupModel.self
        ]
    }
}

enum AppStoreMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [
            AppStoreSchemaV1.self,
            AppStoreSchemaV2.self,
            AppStoreSchemaV3.self,
            AppStoreSchemaV4.self,
            AppStoreSchemaV5.self,
            AppStoreSchemaV6.self,
            AppStoreSchemaV7.self
        ]
    }

    static var stages: [MigrationStage] {
        [
            .lightweight(
                fromVersion: AppStoreSchemaV1.self,
                toVersion: AppStoreSchemaV2.self
            ),
            .lightweight(
                fromVersion: AppStoreSchemaV2.self,
                toVersion: AppStoreSchemaV3.self
            ),
            .lightweight(
                fromVersion: AppStoreSchemaV3.self,
                toVersion: AppStoreSchemaV4.self
            ),
            .lightweight(
                fromVersion: AppStoreSchemaV4.self,
                toVersion: AppStoreSchemaV5.self
            ),
            .lightweight(
                fromVersion: AppStoreSchemaV5.self,
                toVersion: AppStoreSchemaV6.self
            ),
            .lightweight(
                fromVersion: AppStoreSchemaV6.self,
                toVersion: AppStoreSchemaV7.self
            )
        ]
    }
}
