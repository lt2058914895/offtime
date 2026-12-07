# 改造清单：2.0 自定义工作日与全局工作时间

- 目标版本：2.0
- 优先级：P0
- 更新日期：2026-12-07
- 关联 PRD：`docs/PRD-2.0-workdays.md`
- 预估：开发 6–8 人日，测试 1.5–2 人日
- 状态：Phase 1–6 主要实现已完成，核心自动化测试通过；未勾选项待手工回归

## 1. 实施原则

- 新用户默认可联系日为每天，默认可联系时间为 08:00–22:00。
- 目标城市工作日按城市保存，当前城市的每周工作日与每天工作时间全局保存。
- 工作日判断只在共享规则层实现一次，禁止在 View 或 ViewModel 复制星期判断。
- 内部计算 API 显式接收工作日参数，避免默认参数掩盖漏传。
- “今日可联系”和“可联系提醒模板”分开处理。
- 先完成数据兼容与核心规则，再接 UI 和提醒重建。

## 2. 文件级改造

### 2.1 新增文件

| 文件 | 内容 |
| --- | --- |
| `offtime/Shared/Models/Workweek.swift` | 7 位工作日掩码、预设、ISO 星期转换、当地日期判断 |
| `offtime/offtime/Views/WorkweekInlineEditor.swift` | 详情页内联的周一至周日选择器 |
| `offtime/offtime/Views/WorkHoursInlineEditor.swift` | 全局设置与目标城市详情共用的开始/结束时间编辑器 |
| `offtime/offtime/Views/LocalWorkHoursSettingsView.swift` | 全局“我的工作时间”设置页 |
| `offtime/offtimeTests/WorkweekTests.swift` | 掩码、预设、周日映射、空值回退测试 |
| `offtime/offtimeTests/WorkdayIntegrationTests.swift` | 跨时区、下一个可联系、会议和提醒集成测试 |

### 2.2 数据与持久化

| 文件 | 改造 |
| --- | --- |
| `offtime/offtime/Models/SwiftDataModels.swift` | `CityModel` 新增 `workdayMaskRaw: Int?`、`workdays`、`updateWorkdays`；`AppSettings` 新增 `localWorkdayMask`、`localWorkStartMinutes`、`localWorkEndMinutes`；`CitySuggestion` 新增可选工作日默认值 |
| `offtime/offtime/Services/CityService.swift` | 新城市默认每天；旧城市缺失工作日时补写每天；增加按城市身份读取默认工作周的方法 |
| `offtime/offtime/Utils/AppEnvironment.swift` | 读取和保存全局本地工作日与工作时间；首次升级执行一次性本地时间迁移；不再自动把当前城市加入目标城市列表 |
| `offtime/offtime/Resources/cities.json` | 当前版本不配置特殊工作周，未声明城市默认每天 |

实现要求：

- `workdayMaskRaw` 使用 bit 0 = 周一，bit 6 = 周日。
- 缺失、非法或 0 时读取为每天。
- 全局本地开始/结束时间写入 `settings_localWorkStartMinutes`、`settings_localWorkEndMinutes`。
- 首次升级优先迁移设置页当前城市的 `localWorkHours`，其次城市列表首项，最后回退 08:00–22:00。
- `CityModel.localWorkHours` 保留用于旧库兼容和迁移，不再作为运行时本地工作时间来源。
- 旧用户已有城市不套用目录特殊默认值，避免升级后行为突变。
- 已引入 V2 schema 和 V1→V2 lightweight migration stage，并保留自动备份恢复能力。

### 2.3 共享工作时段规则

| 文件 | 改造 |
| --- | --- |
| `offtime/Shared/Services/TimezoneService+WorkingHours.swift` | 接收本地与目标工作日；逐半小时槽判断各自当地星期；`nextOverlapDate` 至少扫描 8 天 |
| `offtime/Shared/Protocols/TimezoneServiceProviding.swift` | 更新共享协议签名 |
| `offtime/Shared/Models/WorkingHoursModels.swift` | 更新语义注释；如需展示休息日，可增加明确的只读状态而不是复用“无重叠” |
| `offtime/Shared/Utils/DateDisplayFormat.swift` | 提供“今天 / 明天 / 周X + 时间”的本地化格式化，供时钟列表和城市详情共用 |

实现要求：

- 每个时间槽按绝对时刻换算双方当地日期，不能用页面日期统一判断。
- 工作日判断与工作时段判断必须同时满足。
- 下一个可联系时间的扫描范围覆盖两个 7 天周期。
- 禁止保留“未来有跨天就显示明日”的旧逻辑。

### 2.4 会议规划

| 文件 | 改造 |
| --- | --- |
| `offtime/Shared/Models/MeetingModels.swift` | `MeetingParticipant` 新增工作日；新旧初始化器默认每天 |
| `offtime/Shared/Services/MeetingPlannerService.swift` | `isWorking` 同时检查工作日和工作时段；确认 `halfHourlyWorkingHours`、状态区间和约束计算全部生效 |
| `offtime/Shared/Protocols/MeetingPlannerProviding.swift` | 核对签名；如参与者已携带工作日，尽量不扩大协议 |
| `offtime/offtime/ViewModels/MeetingViewModel.swift` | 本地参与者从全局设置读取工作日与工作时间；目标城市参与者从 `CityModel` 读取 |
| `offtime/offtime/Views/MeetingView.swift` | 日期说明增加休息日提示；现有档期等级和状态样式继续复用 |

实现要求：

- `MeetingParticipantState.awake` 已可表达“非工作时间”，本次不新增 ParticipantState。
- 休息日仍可生成非工作时段档期，不按星期直接过滤整日。
- 会议保存、记录列表、提醒和日历导出不修改工作时间字段。
- 已保存会议不回写工作日，避免历史记录随设置变化。

### 2.5 城市提醒

| 文件 | 改造 |
| --- | --- |
| `offtime/offtime/Services/CityReminderService.swift` | 调度器接收本地与目标工作日；用休息日判断替换固定周末判断；升级 `scheduleVersion`；新增受影响提醒重建入口 |
| `offtime/offtime/Views/ReminderListView.swift` | “周末跳过”改为“休息日跳过”；使用新规则计算跳过城市和星期 |
| `offtime/offtime/ViewModels/ReminderListViewModel.swift` | 核对策略更新流程，必要时增加重建失败提示 |

实现要求：

- `CityReminderScheduler.isWeekend` 改为基于工作周的 `isRestDay`；不要保留两套周末逻辑。
- `isAllowedOccurrence` 和 `repeatWeekdays` 必须接收当前城市、目标城市工作日。
- 当前城市规则读取全局本地工作日；目标城市规则读取对应 `CityModel`。
- `scheduleVersion` 从 7 提升到 8，确保升级后旧通知被刷新。
- 修改目标城市工作日后，重建该城市相关提醒。
- 修改全局本地工作日后，重建所有使用“当前城市工作日”或“两地工作日”的提醒。
- 重建失败时保留原持久化提醒，并向用户展示可恢复错误。

### 2.6 城市详情与时钟列表

| 文件 | 改造 |
| --- | --- |
| `offtime/offtime/ViewModels/CityDetailViewModel.swift` | 从全局设置同步本地工作日与工作时间；只保存目标城市作息；休息日状态；提醒模板与今日状态分离 |
| `offtime/offtime/Views/CityDetailView.swift` | 按“结果 → 规则 → 提醒”分层；目标城市保留原位工作日选择器；我的可联系时间独立成摘要卡；提醒卡固定在底部原位设置 |
| `offtime/offtime/ViewModels/ClockListViewModel.swift` | 计算重叠时传入全局本地工作时间与工作日 |
| `offtime/offtime/Views/ClockListView.swift` | 调用重叠计算时传入全局本地工作时间与工作日 |
| `offtime/offtime/Views/SettingsView.swift` | 在“我的城市与工作时间”分组中增加“我的工作时间”入口和摘要行 |
| `offtime/offtime/Views/WorkingHoursBar.swift` | 使用共享格式化显示真实下一个可联系日期 |

实现要求：

- 工作日编辑摘要使用本地化星期，不直接显示掩码。
- 当前城市工作日变更后，所有城市详情页应立即读取到同一个全局值。
- 目标城市详情中的本地作息只显示一行摘要，不重复开始/结束步进控件或本地工作日选择器。
- 详情页提醒卡固定在页面底部，直接在卡内展示可提醒时段；长列表随页面滚动，不夹在结果与目标城市设置之间。
- “修改”与设置页入口都进入同一个 `LocalWorkHoursSettingsView`。
- 本地工作时间变更后，详情交集、时钟列表、会议本地参与者和 Widget 本地城市行同步更新。
- `contactableSlots` 保持“每天时间模板”语义；新增 `weeklyContactableSlots` 供提醒入口使用。
- `orphanedReminders` 只判断提醒时间是否仍落在双方工作时段交集，不因今天休息批量标记过期。
- 休息日优先显示“今日休息”，不要显示“无可联系时段，调整工作时段试试”。
- “无共同工作日”使用独立空状态；“有共同工作日但时间无交集”保留警告区和标题，由副标题引导用户在下方调整，不展示时间结果、重复修改入口或可添加的提醒行。
- 目标城市工作日保存后发布城市变更通知；如工作日发生变化，再触发提醒重建。

### 2.7 文案与无障碍

| 文件 | 改造 |
| --- | --- |
| `offtime/offtime/Resources/zh-Hans.lproj/Localizable.strings` | 新增并调整 PRD 第 10 节文案 |
| `offtime/offtime/Resources/en.lproj/Localizable.strings` | 同步英文文案 |

实现要求：

- 周一到周日使用当前语言缩写。
- 自定义按钮支持 VoiceOver 选中状态。
- 动态字体下允许星期按钮换行，但不得截断关键词。
- 深色模式和色盲场景不能只靠颜色区分工作日与休息日。

### 2.8 明确不改

| 文件 / 功能 | 原因 |
| --- | --- |
| `offtime/Shared/Models/WidgetModels.swift` | Widget 当前不展示工作状态，不需要新增快照字段 |
| `offtime/offtime/Services/WidgetSnapshotService.swift` | Widget 快照格式不变；本地城市行的开始/结束时间改为读取全局设置 |
| `offtime/offtime/Services/MeetingCalendarExportService.swift` | 日历导出只使用绝对时间，不展示工作日 |
| `offtime/offtime/Services/MeetingCalendarService.swift` | 系统日历写入不依赖工作日 |
| `offtime/offtime/Models/SwiftDataModels.swift` 中的 `MeetingModel` | 历史会议不随工作日设置变化 |

## 3. 实施顺序

### Phase 0：规则确认

- [x] 确认 bit 0 = 周一，周日使用 bit 6。
- [x] 确认当前城市工作日全局生效，目标城市工作日按城市保存。
- [x] 确认缺失城市工作日默认每天。
- [x] 确认休息日仍可手动安排会议。
- [x] 确认本次不做节假日和调休。
- [x] 确认本地开始/结束时间也全局化，目标城市详情只保留一行摘要与全局入口。

### Phase 1：模型与迁移

- [x] 新增 `Workweek` 值类型和预设。
- [x] 为 `CityModel` 增加工作日字段和兼容读取。
- [x] 为 `AppSettings` 增加全局本地工作日。
- [x] 为 `AppSettings` 增加全局本地开始/结束时间。
- [x] 首次升级从当前城市迁移本地工作时间，并写入一次性迁移标记。
- [x] 运行时停止把 `CityModel.localWorkHours` 作为本地工作时间来源。
- [x] 为 `CitySuggestion` 增加可选目录默认值。
- [x] 新城市和迁移城市写入正确默认值；当前城市不作为目标城市自动加入列表。
- [x] 增加真实 V1 SwiftData store 升级到 V2 的测试，并验证城市、会议和提醒数据可读取。

### Phase 2：共享规则

- [x] 更新 `TimezoneService+WorkingHours` 的输入与计算。
- [x] 逐槽使用各城市当地日期判断工作日。
- [x] 将下一个可联系扫描扩展到至少 8 天。
- [x] 更新共享格式化工具，显示真实日期或星期。
- [x] 更新 `TimezoneServiceProviding` 和相关测试。

### Phase 3：会议规划

- [x] 为 `MeetingParticipant` 增加工作日。
- [x] 会议本地参与者读取全局本地工作日。
- [x] 会议本地参与者读取全局本地工作时间。
- [x] 会议目标城市读取城市工作日。
- [x] `isWorking`、状态区间、最长重叠和约束全部生效。
- [x] 周末和自定义休息日不再产生“全员工作”档期。
- [ ] 休息日手动安排会议链路回归通过。

### Phase 4：提醒

- [x] 用工作日规则替换固定周末判断。
- [x] 四种提醒策略传入正确的本地/目标工作日。
- [x] `repeatWeekdays` 跨时区映射正确。
- [x] `scheduleVersion` 升级，旧提醒自动重建。
- [x] 工作周变化后定向重建提醒。
- [ ] “休息日跳过”文案和城市星期展示正确。
- [x] 休息日不清空提醒模板，不批量标记过期。

### Phase 5：界面

- [x] 新增详情页原位展开的工作日选择器。
- [x] 目标城市详情接入原位工作日选择器。
- [x] 本地完整编辑区替换为独立摘要卡和全局入口。
- [x] 详情页按“结果 → 规则 → 提醒”重整，目标城市设置紧跟结果。
- [x] 提醒保留在详情页底部原位设置，避免长列表占据结果与目标城市设置之间的位置。
- [x] 新增全局“我的工作时间”设置页。
- [x] 设置页增加“我的工作时间”入口。
- [x] 时钟列表接入工作日重叠。
- [x] 时钟列表、城市详情、会议和 Widget 本地城市行接入全局本地工作时间。
- [x] 城市详情休息日状态和下一个可联系时间接入。
- [x] 会议页休息日提示接入。
- [ ] 中英文、动态字体和 VoiceOver 完成。

### Phase 6：回归与发布

- [x] 1.9 旧库升级后城市、提醒、会议均可读取。
- [x] 新用户默认每天、08:00–22:00 无需配置即可使用。
- [x] 周日至周四、周一至周六、自定义单日工作周可用。
- [x] 跨时区周五/周六、周日/周一边界正确。
- [x] 夏令时切换日无异常。
- [x] 修改工作日后的提醒重建无重复通知。
- [ ] Widget、`.ics`、系统日历、分享图片无回归。
- [x] App 与 Widget 版本号统一为 2.0。

## 4. 测试矩阵

| 场景 | 当前城市工作日 | 目标城市工作日 | 期望 |
| --- | --- | --- | --- |
| 默认 | 每天 | 每天 | 默认可联系时间为 08:00–22:00 |
| 全局本地时间 | 08:00–22:00 | 任意 | 所有目标城市详情摘要与交集使用同一组本地时间 |
| 全局时间修改 | 改为 10:00–19:00 | 08:00–22:00 | 时钟列表、详情交集、会议本地参与者和 Widget 本地行同步更新 |
| 目标城市详情 | 全局摘要 | 可独立编辑 | 虚线下方仍可修改目标城市时间与工作日 |
| 中东工作周 | 周一至周五 | 周日至周四 | 周五、周六目标城市休息 |
| 六天工作制 | 周一至周六 | 周一至周五 | 当前城市周六可工作，但目标城市决定交集 |
| 自定义单日 | 周三 | 周三 | 下一个可联系时间最多跨 8 天找到 |
| 跨日边界 | 周一 | 周五至周六 | 上海周一上午对应纽约周日时，不能算共同工作 |
| 提醒两地工作日 | 周一至周五 | 周日至周四 | 只有周一至周四允许触发 |
| 每天提醒 | 任意 | 任意 | 休息日照常触发 |
| 休息日详情 | 任一城市休息 | 任一城市休息 | 显示“今日休息”，已有提醒仍显示 |
| 自定义非法值 | 0 或缺失 | 任意 | 读取回退每天，编辑和保存 API 禁止写入 0 |
| 旧数据升级 | 无字段 | 无字段 | 读取每天；已明确保存的工作日继续生效 |

## 5. 风险与回滚

- 新默认值改为每天、08:00–22:00，因此不需要功能开关；已明确保存的配置不得被默认值覆盖。
- 全局本地时间迁移失败或没有城市数据时回退 08:00–22:00；迁移完成后不得每次启动重新覆盖用户设置。
- 旧 `CityModel.localWorkHours` 字段暂时保留以支持回滚，但新增逻辑不得再读取它作为本地事实来源。
- 旧 store 升级失败时必须依赖现有自动备份恢复，不能隔离正常用户数据。
- 提醒重建是高风险点：先保存工作日，再重建通知；重建失败时保留原提醒并提示，不删除用户数据。
- 目录默认工作周属于数据内容，错误会影响新用户。首发只加入产品确认过的地区，并保留完整测试。
- 当前城市工作日为全局设置，若后续需要多套本地作息，应单独设计，不在本版本扩展。

## 6. 完成定义

- PRD 第 11 节全部验收通过。
- 自动化测试覆盖掩码、跨时区、下一可联系、会议和提醒。
- 旧数据升级、默认行为、休息日手动会议和提醒重建四类高风险场景完成手工回归。
- 中英文文案、VoiceOver、深色模式和大字体检查通过。
- 改造清单中的 Phase 0–6 全部勾选。
