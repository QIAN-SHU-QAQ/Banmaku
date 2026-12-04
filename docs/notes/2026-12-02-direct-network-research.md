# 无代理访问与资源路径调查

核查日期为 2026-12-02。用户反馈关闭代理后几乎无法使用，要求对照成熟项目的实现。

## 公开项目做法

- Animeko 有客户端与独立服务端。架构说明明确服务端承担 Bangumi 信息缓存、热度榜和高级索引，同时列出客户端对 Bangumi 的直接依赖。由此可确认部分查询由维护者服务承担，全部请求的具体路由仍须按版本和端点核对。[项目架构](https://github.com/open-ani/animeko/blob/main/docs/contributing/architecture.md)
- Animeko 支持网页、JSON API、RSS、BT 资源站和 Jellyfin/Emby 等媒体库。资源查询、集号匹配和播放地址解析有各自流程，源配置可随订阅更新。[资源源实现说明](https://github.com/open-ani/animeko/blob/main/docs/contributing/code/media/media-source.md)
- Yuri-NagaSaki/bangumi-proxy 提供 API 与图片反向代理，同时重写 JSON 中的图片域名。运营方公开了 bgmapi.anibt.net 与 bgmimg.anibt.net。用户只需连接这些地址，维护者服务器负责访问上游。[配置仓库](https://github.com/Yuri-NagaSaki/bangumi-proxy) · [运营方说明](https://catcat.blog/2026/05/bangumi-reverse-proxy)
- Animaku 配置将 Bangumi API 与图片分别设为镜像模式。该项目可作为路由配置实例，其默认值无法证明所有地区、运营商均可访问。[配置示例](https://github.com/uerax/Animaku/blob/master/.env.example)

## 本机强制直连抽样

使用 .NET HttpClientHandler.UseProxy=false，未修改系统代理。请求超时设为 6–7 秒。本表只代表当前开发机网络下的公开请求。

| 请求 | 结果 |
| --- | --- |
| api.bgm.tv/v0/subjects/10380 | 6 秒超时 |
| bgmapi.anibt.net/v0/subjects/10380 | 200，约 2.9 秒，图片 URL 指向 bgmimg.anibt.net |
| lain.bgm.tv 上同一作品封面 | 7 秒超时 |
| bgmimg.anibt.net 上同一路径封面 | 200，image/jpeg，171,444 字节 |
| 镜像 POST /v0/search/subjects，关键词 CLANNAD | 200，5 条结果 |
| cj.lziapi.com 的 CLANNAD 搜索 | 6 秒超时 |
| www.mdzyapi.com 的 CLANNAD 搜索 | 200，约 2.1 秒，0 条结果 |

片源 API 返回 200 或搜索有结果都不足以确认视频可播。本轮没有请求实际视频分片、验证解码或跨运营商测试。

## Banmaku 当前缺口

1. BangumiApi 已有原站失败转 AniBT 镜像，原站连接超时 2 秒、镜像 4 秒，并暂避故障原站一分钟。这只是单一公共镜像回退，尚无应用可更新的候选服务列表、节点健康持久化或自有服务保障。
2. 原站成功返回的数据、历史记录和缓存可能仍包含 lain.bgm.tv 图片地址。发现页 cover_url.dart 只规范 URL，未在图片失败后改用镜像。镜像自身返回的改写图片可用，也不能修复所有旧缓存。
3. 本地目录能承接作品搜索与浏览，但不包含完整图片缓存、实时推荐和最新片源。搜索当前优先接受成功加载的本地目录，即使结果为空，也会结束这次查询，片源回退仅在本地目录加载失败时发生。
4. 视频默认来源为五个 MacCMS 接口。部分源可能共用资源上游，域名数量不能代表独立资源覆盖。搜索通过 Future.wait 等所有源结束，单源上限 10 秒，快源结果也需等待慢源终态。
5. AniBT 当前提供发布记录、种子保存和外部磁力打开，视频下载交给外部 BT 客户端。内置 BT 下载、边下边播和与本地选集打通仍缺失。
6. 网络设置提供系统、直连、自定义与仅 Bangumi 使用代理。默认跟随系统，镜像与普通资源请求也受对应全局规则影响。坏的系统代理配置仍可能影响本可直连的请求。

源码核对包括 bangumi_api.dart、home_provider.dart、search_provider.dart、cover_url.dart、source_config.dart、windows_proxy.dart 和 anibt_download_button.dart。

## 建议实施与验收

- 公开作品数据与图片统一支持原站、镜像和缓存路由，先呈现已有数据，后台刷新。持久化最近可用服务及退避时间，失败只影响对应区域。
- 图片统一映射已知 Bangumi 图片域名，并兼容旧记录，缓存原始图片身份与实际请求地址。镜像超时允许回退已有图片。
- 提供可更新的服务配置与健康检查。面向长期发布评估自有公共只读资料和图片缓存服务，明确服务运维及带宽成本。匿名公共镜像只处理公开资料请求，账号授权按其合同走官方或受控服务。
- 搜源按完成顺序展示结果，保留局部失败状态。优先维护经实际播放验证的独立来源，支持源订阅更新，并在同季同集可确认时切源续播。
- 继续以 AniBT 作为高清发布入口，单独评估集成 BT 引擎的磁盘、下载、解码和协议支持。元数据镜像无法替代视频分片的网络可达性。
- 干净配置、关闭代理、清空缓存后，在至少两家运营商验证发现、中文搜索、封面、详情、搜源、连续播放、拖动和下载。断开原站、镜像或单个源时，验证其他区域仍可用。

本次完成调研和公开接口抽样，尚未变更运行版网络实现。
