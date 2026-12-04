# 推荐内容偏老：Ani 源码与 Banmaku 对照

核查日期：2026-12-01。用户反馈首页推荐和发现内容偏老，要求查明 Ani 的做法。

## Ani 可确认的实现

核查 open-ani/animeko main 提交 `5bc9006ba4aea2b4ebc9e25899755bc51153fdc0`。

- 探索页热门轮播、追番记录、下方推荐是三条独立数据流。热门轮播从服务端取列表，客户端取前 10 项。
- 热门轮播由 `TrendsRepository` 请求 `GET /v1/trends`。
- 完整热度榜请求 `GET /v2/trends/subjects`。`TrendsInfo.kt` 与生成的 `AniTrendingRankingItem.kt` 均明确说明 `heat` 是最近 30 天在 Bangumi 标记为在看的人数，区别于评分排名。
- 推荐列表由 `RecommendationRepository` 分页请求 `GET /v2/home/recommendations`。客户端做字段映射、无效 ID 过滤与分页，没有在本地计算推荐分。
- 已检查的公开客户端与接口定义未包含推荐服务端的排序公式。不能据此断言其使用协同过滤、AI、某种固定权重，或把热门轮播的生成规则直接等同于完整热度榜。
- 搜索另有相关性、评分、收藏量、上映日期四种排序，并支持上映日期、标签等过滤。这与探索页推荐列表是不同入口。

主要源码：

- [探索页数据流](https://github.com/open-ani/animeko/blob/5bc9006ba4aea2b4ebc9e25899755bc51153fdc0/app/shared/ui-exploration/src/commonMain/kotlin/ui/exploration/ExplorationPageViewModel.kt)
- [推荐列表](https://github.com/open-ani/animeko/blob/5bc9006ba4aea2b4ebc9e25899755bc51153fdc0/app/shared/app-data/src/commonMain/kotlin/data/network/RecommendationRepository.kt)
- [热门数据请求](https://github.com/open-ani/animeko/blob/5bc9006ba4aea2b4ebc9e25899755bc51153fdc0/app/shared/app-data/src/commonMain/kotlin/data/network/TrendsService.kt)
- [热度统计定义](https://github.com/open-ani/animeko/blob/5bc9006ba4aea2b4ebc9e25899755bc51153fdc0/app/shared/app-data/src/commonMain/kotlin/data/models/trending/TrendsInfo.kt)
- [推荐接口](https://github.com/open-ani/animeko/blob/5bc9006ba4aea2b4ebc9e25899755bc51153fdc0/client/src/commonMain/gen/me/him188/ani/client/apis/HomeAniApi.kt)

## Banmaku 当前根因

1. `BangumiApi.browseCatalog` 按国产、日本标签分别查询 `sort: heat`，未限制上映日期。Bangumi 官方将该排序定义为收藏人数。「全部」将两地结果固定交替，用户首先看到的是各地区积累收藏较多的作品。[Bangumi 搜索接口](https://github.com/bangumi/api/blob/master/open-api/v0.yaml#L14-L101)
2. `HomeScreen` 把同一份片库结果传给 `DiscoveryHero`。后者每批取 4 部，12 秒轮播；换批只是移动索引。横幅推荐没有独立候选池、新鲜度评分或用户偏好计算，因而与下方片库重复。
3. 离线库生成脚本按 `2 × 看过人数 + 在看人数 + 想看人数` 降序排列。该累计值特别有利于经典旧作；本地浏览沿用此顺序。
4. 在线与离线都没有曝光冷却、已看完过滤和新旧内容配额。刷新相同接口自然容易返回同一批作品。
5. 当前展示模型只保留年份；要精确区分当季、已开播、尚未上映，需要保留完整上映日期。最近 30 天在看新增人数也不能由一次累计收藏快照凭空推算。

## 建议的下一步

以下是 Banmaku 的建议方案，不是 Ani 已公开的服务端算法。

- 横幅设独立候选池，优先当前季度已播作品和近期热门，排除无图、未上映及已看完内容。
- 发现页提供当季新番、近期热门、高分经典等入口，国产/日本作为筛选条件，取消强制一比一占位。
- 综合推荐可先试当季 60%、近一年 30%、经典 10% 的配额；这是初始产品配置，需按实际结果调整。
- 当季候选先按完整上映日期筛选，再考虑可获得的热度、评分可信度；不把原始评分与人数未经归一化直接相加。
- 轮播与发现去重，加入最近曝光记录、换批冷却和已看完过滤，避免每次都展示相同前四部。
- 离线索引保留完整日期及必要统计字段，同样应用日期分层；缓存标注更新时间，旧缓存不冒充实时热榜。
- 只有实际拥有最近 30 天统计数据时才标为 30 天热榜；否则准确标为当季热门或近期作品。

本次为源码调研与方案记录，未替换当前运行版的推荐排序。

## 成熟项目对照与实测

2026-12-01 核查了从发现作品到追看下一集的流程。在线数字来自公开 API 对照请求，离线数字来自随包归档，播放错误交互由当前工作区源码核对。

| 样本 | 观察结果 |
| --- | --- |
| Bangumi 现有首页查询 | 按当前代码分别取国产、日本标签前 10 条，按收藏人数排序。20 条中有 1 条缺日期，另 19 条中没有 2025 或 2026 年首播的作品。交错后的前四为《刺客伍六七》《命运石之门》《罗小黑战记》《孤独摇滚！》，与截图中片库开头一致。 |
| 同一 API，加首播日期范围 | 保持标签、排序、每区 10 条及其余条件，只增加 `air_date: [">=2026-10-01", "<2026-12-02"]`。国产返回 9 条，日本返回 10 条，19 条首播日期全部落在区间内。日期反映条目录入的首播安排，具体哪集已有播放资源还需匹配片源。 |
| 断网首装的片库顺序 | 按 2026-11-24 归档和客户端分页逻辑计算。「全部」每页 24 部，首页 22 部有年份，最新为 2023 年。归档中 684 条 2026 年作品归入这两个地区，首个 2026 年条目却在第 92 位，即第 4 页。年份也包含计划条目。 |

- **发现新番。** AniList 首页分别提供本季热门、正在流行、下季预告和历代人气。其 API 的 `trending` 表示过去一小时的相关活动量，`popularity` 表示将作品加入列表的用户数。Banmaku 可以先用现有 Bangumi 接口呈现「本季已开播，按收藏人数」，将跨季仍在放送的作品放进追更栏。保留首播日期和无日期状态，能让联网与断网采用相同的季度边界。[AniList 首页](https://anilist.co/) · [AniList 字段定义](https://docs.anilist.co/reference/object/media)
- **推荐与片库。** Animeko 的热门、追番和推荐各自取数。Banmaku 横幅从下方片库中选有封面的作品，收藏状态只影响按钮。优先分开两个列表，按同一季度作品的稳定 ID 去重，换批跳过本次会话已经展示的候选；候选耗尽再轮回。已看完状态用于发现过滤，保留主动查找经典作品的入口。[Animeko 探索页](https://github.com/open-ani/animeko/blob/5bc9006ba4aea2b4ebc9e25899755bc51153fdc0/app/shared/ui-exploration/src/commonMain/kotlin/ui/exploration/ExplorationPageViewModel.kt#L41-L62) · [Banmaku 首页](../../lib/features/home/home_screen.dart)
- **下一集。** Jellyfin 有按用户和剧集计算下一集的 Next Up 接口。Banmaku 已经有「在看」收藏、播放进度和逐集时间表，时间表查询却没有保留作品 ID，点击条目时只携带标题重新搜索。建议保留稳定标识，映射到对应季度，可信匹配时直接进入该集。分别提示「已播出」和「已找到片源」。[Jellyfin Next Up](https://github.com/jellyfin/jellyfin/blob/master/Jellyfin.Api/Controllers/TvShowsController.cs) · [Banmaku 排期查询](../../lib/features/schedule/airing_schedule.dart) · [时间表点击入口](../../lib/features/schedule/schedule_screen.dart)
- **播放失败后的换源。** Animeko 给当前剧集的资源选择保留剧集范围与匹配依据。Banmaku 在原源续播失败的对话框已有换源，播放中的错误页主要提供重试。建议复用已有片源匹配，在能确认同季同集时就地换源，保留原进度并允许校正不同剪辑的时间差。[Animeko 片源模型](https://github.com/open-ani/animeko/blob/main/docs/contributing/code/media/media-source.md) · [Banmaku 播放错误页](../../lib/features/player/player_screen.dart)

首轮验收可固定测试日期和目录样本，核对当季条目的首播日期、首屏横幅与发现的重复数，以及离线首装时的日期和快照提示。追更另测跨季连载、同名续作、已播但暂无源，以及播放中途换源是否仍在正确的一集。
