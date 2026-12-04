# Windows BT 引擎评估与最小验证入口

日期：2026-12-02。对应方案 E：当前 AniBT 是发布信息/磁力入口，应用尚未集成 BT 引擎；本文交付选型和可执行验证步骤，不能作为已支持内置下载或边下边播的验收记录。

## 选择

推荐下一步验证 **libtorrent-rasterbar 的独立 Windows helper**，由 Flutter 经受控 IPC 管理任务。它具有文件选择、piece deadline、恢复资料和异步事件，适合继续验证拖动和播放缓冲。先做小 helper，不直接把 C++ 对象暴露给 Dart FFI。其 BSD 许可有利于当前 MIT 应用分发，但必须附带原许可，并单独清点 Boost、OpenSSL、运行库等实际链接依赖。[项目与许可](https://www.libtorrent.org/)、[构建说明](https://www.libtorrent.org/building.html)。这是工程选择，尚非已完成的集成性能结论。

| 候选 | Windows 与维护证据 | 能力及限制 | 分发关注 |
| --- | --- | --- | --- |
| libtorrent-rasterbar | 官方持续发布，页面可见 Windows wheel；本轮检索见 2.1.3 | 原生库，需自建 x64 helper/事件泵，支持按文件选择和 piece deadline | BSD；固定源版本和构建链，随包许可证及依赖清单 |
| aria2 | 官方跨平台 CLI 与 MinGW 构建资料；文档为 1.37.0 | JSON-RPC 易接入，支持磁力元数据、选文件、停止和恢复；head/tail 优先不能证明任意 seek 的 deadline 调度 | GPL，需落实所分发版本的许可、源代码提供和依赖义务；独立进程不自动免除分发义务 |
| qBittorrent | 官方提供 Windows 10+ x64 安装包、校验值和 PGP 签名 | Web API 支持任务/文件优先级，已有完整 GUI；外部安装和 WebUI 凭据/生命周期不适合作为首个隐式内嵌运行时 | 官方源代码 GPLv2+，二进制 GPLv3+，带链接例外；不能把其许可描述成 BSD |

维护/下载依据：[libtorrent releases](https://github.com/arvidn/libtorrent/releases)、[aria2 仓库](https://github.com/aria2/aria2)、[qBittorrent Windows 下载](https://www.qbittorrent.org/download)。许可依据：[aria2 COPYING](https://github.com/aria2/aria2/blob/master/COPYING)、[qBittorrent COPYING](https://raw.githubusercontent.com/qbittorrent/qBittorrent/master/COPYING)。版本随时间变化，正式验证需固定具体版本和 SHA-256，不使用浮动 latest 构建。

## 本机实际检查

已通过 PATH 查找 `aria2c`、`qbittorrent`、`transmission-daemon`，并检查常见 Program Files 安装目录；均未发现。`python -c "import importlib.util; print(importlib.util.find_spec('libtorrent'))"` 返回 `None`。这里只能说明所查位置未安装，不能推断整台机器绝对不存在其他安装。

初查后，在临时目录下载并安装了 libtorrent 2.1.3 Windows CPython 3.12 wheel，核对包元数据的作者、项目主页和 BSD 许可证。该依赖只用于隔离实验。正式客户端需要独立的原生 helper 构建与分发。

已用 scripts/probe-bt-engine.py 完成本机 loopback 传输实验。两份临时目录分别做种与下载，关闭 DHT、LSD、UPnP、NAT-PMP 和 uTP，仅显式连接 127.0.0.1。生成的 1,048,576 字节测试文件下载后 SHA-256 为 fbbab289f7f94b25736c58be46a994c441fd02552cc6022352e3d86d2fab7c83，与原文件一致。测试观察到 peer，完成暂停与继续。首次实验暴露完成状态早于磁盘缓存完全落盘，脚本增加 flush 与有界校验等待后通过。

实验未验证磁力元数据交换、重启恢复、多文件选集、媒体解码和边下边播。传输期间采样到的引擎 download_rate 未出现正值，本轮不据此宣称速度显示已验证。该脚本未接入 Banmaku 运行版。

## helper 的验证合同

每个任务保存应用 task ID、infohash、选中文件索引、下载目录、作品/季度/集号映射与状态；magnet 必须等待元数据后再确认文件，不能用显示名推断集号。启动时限制元数据大小、文件数和总大小，拒绝绝对路径、`..`、Windows 设备名、ADS 冒号和越出任务目录的路径；可用磁盘空间变化应进入可恢复错误。

第一版命令只需 add-magnet/add-torrent、metadata、select-files、status、pause、resume、remove、shutdown。事件带 request ID 和 generation，旧响应不得推进已取消任务。无公开 TCP RPC；使用命名管道或仅 loopback + 每次启动随机 token，禁止把磁力或本地路径写入公开诊断日志。

取消不是立刻删除目录：先停止 peer/磁盘作业，等待引擎确认和 Windows 文件句柄释放，再按用户选项保留或清除属于该任务的文件。保存 fast-resume 时等待成功/失败事件，恢复后校验状态；退出 helper 后确认没有后台残留进程或写入。以上是实施和验收要求，尚未实现。

播放必须区分“文件已分配”“piece 已验证”“可连续读取”。通过只服务所选文件的 loopback HTTP Range 层给 media_kit 读取；缺失区间应有有界等待/错误，不能把稀疏文件的零字节当视频交给播放器。seek 后撤销过时 deadline，为新读取范围和容器索引附近 piece 排期，并重新建立启动缓冲；退出时关闭 Range 服务和等待者。libtorrent 官方明确指出 sequential 模式不是理想的 streaming 策略，应评估 `set_piece_deadline`；能顺序下载不等于能拖动播放。[streaming 说明](https://www.libtorrent.org/streaming.html)、[piece 与状态 API](https://www.libtorrent.org/single-page-ref.html)。

aria2 备选 POC 可用 `addUri`/`addTorrent`、`tellStatus`、`getFiles`、`changeOption(select-file)`、`pause`、`remove` 和 session 保存验证完整下载链路；RPC 限 loopback、随机 secret，不启用任意来源访问。必须追踪 magnet 元数据任务到实际下载任务的 GID，确认 remove/forceRemove 的停止差异；RPC 删除不等于安全删除用户数据。[官方手册](https://aria2.github.io/manual/en/html/aria2c.html)。qBittorrent 备选仅作为用户明确配置的外部客户端方案，采用匹配版本的 [官方 Web API](https://github.com/qbittorrent/qBittorrent/wiki/WebUI-API-%28qBittorrent-5.0%29)，不修改用户现有任务或 WebUI 配置。

## 第一轮合法 fixture 和验收

用自建小型 MP4 测试图和文本校验文件组成多文件 torrent，记录 fixture 生成方式、SHA-256、piece 大小和文件索引。两份独立临时目录运行本地 seed/leecher；第一轮关闭 DHT/LSD/公共 tracker/UPnP，只显式连接 loopback seed，以免测试依赖公共 swarm。magnet 不带种子完整元数据文件，单独验证元数据交换；下载完整后计算每个选中文件哈希。可再选具有明确再分发许可的公开样本验证真实网络，并归档许可。

| 场景 | 需记录的通过证据 |
| --- | --- |
| 选集/取消 | 仅选中媒体可用；取消确认后句柄释放，无迟到进度污染 |
| 完整下载/重启 | 内容哈希一致，resume 能恢复，保留真实文件与集号映射 |
| 不可信路径/磁盘满 | 未写出任务目录，错误可恢复，未破坏已有下载 |
| 边下边播 | 连续播放至少 5 分钟，记录启动缓冲、峰值内存和实际吞吐 |
| 前后拖动 | 新 range 对应 piece 重新排期；缺片不交零字节；seek 完成才写新进度 |
| 退出/崩溃/再开 | 网络服务停止、恢复资料明确，失败时保留此前观看进度 |

以上运行验收中，loopback 完整文件传输、内容哈希及暂停继续已完成初步实验。其余验收继续保留为集成任务，后续需要原生 helper、Range 服务、许可证分发清单和 Windows 候选包验证。
