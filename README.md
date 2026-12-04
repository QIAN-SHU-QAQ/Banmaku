# Banmaku

Banmaku 是使用 Flutter 和 media_kit 构建的 Windows 动漫聚合播放器。浏览作品、选择片源、在线或离线观看，在同一个窗口中完成。

**Windows x64 · 1.1.0**

[下载便携安装包 EXE](https://github.com/QIAN-SHU-QAQ/Banmaku/releases/download/v1.1.0/Banmaku-1.1.0-windows-x64-portable.exe) · [下载 ZIP](https://github.com/QIAN-SHU-QAQ/Banmaku/releases/download/v1.1.0/Banmaku-1.1.0-windows-x64.zip) · [更新报告与 SHA-256](https://github.com/QIAN-SHU-QAQ/Banmaku/releases/tag/v1.1.0)

[1.1.0 更新报告](docs/releases/1.1.0.md) · [安装与使用](docs/preview-usage.md) · [开发报告](开发报告.md) · [问题反馈](https://github.com/QIAN-SHU-QAQ/Banmaku/issues)

## 1.1.0 新增内容

- **同窗口播放。** 从作品详情、观看历史或下载进入播放器，返回时恢复原页面。选集栏可以收起，音量支持视频区滚轮调节和 0–200% 范围，取消静音恢复原音量。
- **作品发现与详情。** 当季、近期、经典分组，地区筛选，轮换推荐和继续观看。点击作品直接进入详情，在同一页选择播放源；角色图片与制作资料采用新的排版。
- **作品与图片服务回退。** 公开资料镜像、Bangumi 原站、自定义 HTTPS 服务、磁盘缓存及随包离线目录配合使用；不要求用户必须开启代理。片源视频仍取决于相应站点和当前网络是否可达。
- **GPU 超分。** 提供 Anime4K 轻量、ArtCNN 标准与模糊修复三档，以及输出分辨率上限、最大倍率、锐化和减轻色带设置。播放器显示渲染器、实际输入/输出尺寸及着色器输出阶段耗时；条件不足或验证失败时恢复原画。
- **本地追番。** 收藏时选择观看状态，按状态筛选和排序；时间表可以确认对应季度和集号，首页显示已关联的在看更新。
- **下载与本地选集。** 下载设置支持目录、任务并发和限速，任务显示速度。HLS 优先选择可用高清变体；同作品同版本已完成且文件存在的剧集可在本地播放器中切换。
- **源管理与更新提示。** 默认片源扩展为五个，支持逐源返回、启停、自定义源和 HTTPS JSON 订阅；启动时检查新正式版，也可在设置中手动检查。主题支持多种配色。

## 安装与升级

**便携安装包 EXE（推荐）**：下载并核对同名 `.sha256`，双击后选择可写目录。可勾选创建当前用户桌面快捷方式。程序位于 `app\Banmaku.exe`，历史、收藏、设置和下载保存在同级 `UserData`。升级时先退出 Banmaku，再选择原目录；升级保留 `UserData`，上一版程序保存在 `app.previous`。

**ZIP**：解压到新目录，运行 `Banmaku.exe`，保留 DLL 和 `data/`。ZIP 使用 `%APPDATA%\Banmaku\Banmaku` 中的当前用户配置；若需要数据随文件夹移动，使用便携安装包。

两种下载均随包提供所需的 VC++ DLL，目前验收覆盖 Windows 11 x64，安装包未签名。安装和媒体运行不要求管理员权限。不要直接混合覆盖两种发行目录。[详细使用说明](docs/preview-usage.md)

## 播放与续播

搜索作品，打开详情，选择来源和剧集即可播放。启用来源并行查询，部分失败时可以先使用其他已返回的结果。来源检测只抽查清单和媒体样本，不能保证所有剧集始终可用。

播放失败时可使用“换源续播”。应用确认季度与集号后带入已保存时间点，匹配有歧义时手动选集；不同剪辑版本可能需要调整时间轴。详情“继续观看”选择已确认属于同一作品的片源中最新的观看记录。未确认新进度时保留原记录。

快捷键：空格暂停/继续，`←` / `→` 快退快进，`↑` / `↓` 调整音量，`F` 全屏，`Esc` 退出全屏。选集区的滚轮用于滚动剧集，视频区的滚轮用于音量。

## 网络与资源

公开作品资料来自 Bangumi；新配置优先尝试 AniBT 的公开资料镜像，失败时回退，并记录服务健康状态。设置中可以选择直连、系统或手动代理，配置自己的作品和图片 HTTPS 服务，并运行诊断。镜像会接收公开作品查询。[镜像说明](https://catcat.blog/2026/05/bangumi-reverse-proxy)

服务暂时不可用时可使用已有缓存和随包目录；随包目录快照为 2026-11-24，包含 28,986 部非成人动画。尚未缓存的封面和在线视频依然需要网络连接。[目录来源与许可](assets/catalog/NOTICE.txt)

默认 MacCMS 来源包括 LziApi、360zy、魔都、非凡和暴风。也可在设置中添加自己的来源。第三方 API、媒体域名、清晰度和广告内容由上游决定，可能出现超时、403、TLS 故障或临时失效。请切换来源或检查网络，不需要为使用本软件强制安装代理。

“高清下载”通过 AniBT 查询发布资源，可保存种子或交给外部 BT 客户端；**1.1.0 尚未内置 BT 下载引擎**。HLS 下载支持未加密、完整 TS 分片的点播，不支持直播、fMP4、字节范围分片或独立音轨组合。

弹幕为可选功能，需要自行配置弹弹play AppId/AppSecret。缺少凭据不影响播放。[弹弹play 开发者中心](https://dev.dandanplay.com)

## 验证与限制

1.1.0 通过 489 项 Flutter 回归、静态分析和 Windows 构建，安装器通过 D 盘中文路径安装与覆盖升级检查。此前原生实机覆盖同窗口播放、换源后的集号和进度恢复、返回详情、关闭重启、静音恢复、侧栏与全屏、桌面快捷方式及 RTX 4070 Ti 上三种超分算法的实际执行。正式包的最终检查见[1.1.0 更新报告](docs/releases/1.1.0.md)和[开发报告](开发报告.md)。

Windows 10、不同运营商及 AMD/Intel 等其他 GPU 尚未完成全部实机矩阵。GPU 超分采用跨厂商着色器实现，当前验证不代表每张显卡都已测试；计时仅指超分输出阶段，不是完整算法总耗时。**帧生成与 AI 补帧尚未提供。** 自有资料代理的部署模板已提供，但本项目尚未运营自有公共服务器。

已知问题包括部分第三方片源不可用或带上游广告水印，辅助功能进度文本偶尔与实际播放时间不同步。不要将单次成功续播理解为所有来源、所有网络均稳定。

## 从源码运行

需要 Flutter 3.29.3、Dart、Visual Studio C++ 桌面开发组件、Windows SDK 与 CMake。依赖按锁文件安装。

```powershell
flutter pub get --enforce-lockfile
flutter run -d windows
```

构建与检查：

```powershell
dart format --output=none --set-exit-if-changed lib test
flutter analyze --no-pub
flutter test --no-pub
flutter build windows --release --no-pub
pwsh -File scripts/test-scripts.ps1
pwsh -File scripts/package-portable.ps1 -Version 1.1.0 -IncludeInstaller
```

单文件安装器还需要 Inno Setup 6。产物与校验文件位于 `dist/`，不会提交到源码仓库；发行二进制通过 GitHub Releases 提供。[Windows 工作流](.github/workflows/windows-build.yml)

## 许可与反馈

代码采用 [MIT 许可](LICENSE)。Anime4K 与 ArtCNN 的着色器许可保留在 [assets/shaders](assets/shaders)。作品资料、海报和视频权利归相应权利人，仓库不托管视频。

反馈时请提供 Windows 版本、Banmaku 版本、操作步骤，以及涉及的作品、来源、集数和错误信息。请勿提交个人凭据或完整用户配置。
