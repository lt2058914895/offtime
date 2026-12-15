# offtime
跨境沟通、国际出行，时区一目了然

## 城市数据

- 内置 3000+ 个世界城市，覆盖主要国家和 IANA 时区。
- 城市筛选以国家首都、一级行政区首府和重要城市为主，不收录城市内部片区，也不新增新加坡等城邦内部的新镇。
- 当前版本不新增中国城市；中国及中国特别行政区/地区保持原有记录。
- 城市目录支持中文名、英文名、无音调拼音、别名、一级行政区和国家/地区检索。
- `cities.json` 支持可选的 `pinyin`、`regionName`、`regionEn`、`aliases` 字段，旧记录无需迁移。

## 数据来源与许可

内置城市目录在项目原有数据基础上，结合 GeoNames 公开数据整理生成。GeoNames 数据依据 Creative Commons Attribution 4.0 International（CC BY 4.0）许可使用，详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

- GeoNames: <https://www.geonames.org/>
- CC BY 4.0: <https://creativecommons.org/licenses/by/4.0/>
- IANA 时区信息由 iOS 系统提供。

## 文档

- [会议操作 PRD](docs/PRD-1.9-meeting-actions.md)
- [会议时段与 ICS PRD](docs/PRD-meeting-slot-ics.md)
- [自定义工作日 PRD](docs/PRD-2.0-workdays.md)
- [自定义工作日实现说明](docs/IMPL-2.0-workdays.md)
