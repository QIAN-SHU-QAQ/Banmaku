# 自有公开作品与图片服务模板

状态：2026-12-02 已准备模板，renderer 自检通过；本机没有 nginx 或 Docker，尚未执行 `nginx -t`、上线或运营商验收。这不是已部署服务。对应方案阶段 D；现有客户端可分别填写 API 与图片 HTTPS origin。

## 路由和边界

用于独立 Linux nginx 1.26+ 实例。`nginx.conf.template` 是完整主配置，不能直接作为现有 `http` 块内的 include。需要服务器能访问 `api.bgm.tv:443`、`lain.bgm.tv:443`；两者地址固定，不接受客户端指定上游。

| 公共域名 | 允许路径 | 方法 | 缓存 |
| --- | --- | --- | --- |
| API_DOMAIN | `/v0/search/subjects` | POST，application/json，至多 64 KiB | 200 默认 10 分钟 |
| API_DOMAIN | `/v0/subjects/<正整数>` 和其 `/characters` | GET / HEAD | 200 默认 6 小时 |
| IMAGE_DOMAIN | 已列出的 cover / crt / person 图片路径，可带 `/r/<尺寸>/` | GET / HEAD | 遵循上游缓存头，未给时 1 天 |
| 两者 | `/healthz` | 返回本机 ready | 仅进程探活，不代表上游可达 |
| 任意其他路径 | 拒绝 | 404 / 405 | 不缓存 |

搜索键包含请求方法、路径、完整分页 query 和完整请求体；不同关键词、排序或页码不会共用缓存。JSON 按原始字节参与键，等价的空格/键顺序会降低命中率，客户端应保持固定 JSON 序列化；模板不声称在 nginx 内完成 JSON 规范化。请求大小低于内存缓冲，避免 `$request_body` 因落盘为空。上游 Cache-Control/Expires/Set-Cookie 仍按 nginx 标准规则决定能否缓存及实际 TTL，不缓存错误响应。

只处理匿名资料：携带 Authorization 或 Cookie 的请求直接拒绝，其他来访头也不透传；上游只接收指定 Host、Accept、Content-Type、User-Agent 和 nginx 必要请求体头。账号接口不在路由内，Set-Cookie 不回传。上游启用证书校验、系统 CA、SNI；不关闭 TLS 验证。JSON 中的原站图片地址保持原样，客户端共享图片组件负责根据所配图片 origin 回退。访问日志不含查询参数、请求体、凭据或客户端 IP；错误日志仍应遵守服务器的访问权限和保留期限。

## 生成配置

提供两个已解析到服务器的域名及对应证书，准备系统 CA 文件。以下仅生成文件，不启动/部署服务：

```sh
export API_DOMAIN=catalog.example.com
export IMAGE_DOMAIN=images.example.com
export API_CERT=/etc/letsencrypt/live/catalog.example.com/fullchain.pem
export API_KEY=/etc/letsencrypt/live/catalog.example.com/privkey.pem
export IMAGE_CERT=/etc/letsencrypt/live/images.example.com/fullchain.pem
export IMAGE_KEY=/etc/letsencrypt/live/images.example.com/privkey.pem
export CA_BUNDLE=/etc/ssl/certs/ca-certificates.crt
python3 deploy/catalog-proxy/render.py --self-test
python3 deploy/catalog-proxy/render.py --output /tmp/banmaku-nginx.conf
```

renderer 仅替换上述七个变量，保留 nginx 的 `$request_body` 等变量，拒绝配置注入、相同域名及不安全路径。不要用不限变量范围的 envsubst。证书和私钥不要提交仓库。缓存目录 `/var/cache/nginx/catalog`、`/var/cache/nginx/images` 和 nginx 临时目录必须由安装包实际配置的 worker 用户可写；先核对该用户及服务启动参数。模板以 root master 和 nginx 编译默认 worker 身份运行，生产机器可按包配置补 `user` 指令。

## 上线前验证

在目标服务器运行 `nginx -t -c /tmp/banmaku-nginx.conf`，实际部署位置再单独 `nginx -t`，两次成功后才能重载。若尚无真实域名，用本地可信测试证书和 `curl --resolve` 验证；不以关闭证书验证代替验收。证书路径、worker 权限、DNS 和发行版 nginx 模块只有目标机器能最终确认。

```sh
curl -i "https://$API_DOMAIN/healthz"
curl -i "https://$API_DOMAIN/v0/search/subjects?limit=1&offset=0" \
  -H 'Content-Type: application/json' \
  --data '{"keyword":"孤独摇滚","filter":{"type":[2],"nsfw":false}}'
curl -i "https://$API_DOMAIN/v0/subjects/328609"
curl -I "https://$IMAGE_DOMAIN/r/400/pic/cover/l/e2/e7/328609_2EHLJ.jpg"
```

依次记录：同一搜索重发后的 `X-Catalog-Cache`、换关键词/offset/请求体后的响应隔离、有效空结果、错误不缓存、图片解码。上游允许缓存时同键从 MISS 变 HIT；若不允许，记录缓存头并保持其语义，不强制忽略。另测 `/v0/me`、任意外站 URL 路径应 404，搜索 GET 和图片 POST 应 405，Authorization/Cookie 应 400，非 JSON 应 415，过大 body 应 413。轮换证书、断开上游及恢复后再次验证；状态码及流量限制不能代替实际图片解码。

客户端“作品与图片服务”填写两个 origin，在无系统代理、空缓存的 Windows 候选包上检查搜索、封面、详情；再由两家运营商记录网络、日期、延迟、缓存状态、失败范围。服务无法到达时客户端仍需保留公共镜像和原站回退。运营方还需确定带宽/磁盘预算、日志保留、域名/证书续期、备份与报警，以及公开 API 上游的服务条款和流量许可。

## 本机验证记录

- 2026-12-02：`python deploy/catalog-proxy/render.py --self-test` 通过，包括变量保留和注入输入拒绝。
- 初查未发现 nginx、Docker。随后在临时目录下载官方 nginx/Windows 1.30.8，使用一天有效的本地测试证书，渲染模板并仅替换日志、缓存和证书的本地路径。实际执行 nginx -t 返回 syntax is ok、test is successful，退出码为 0。该过程只检查配置，未启动服务。
- Linux 服务器的路径、权限、DNS 和真实证书仍需在部署环境验证。
- 待资源：Linux 服务器、两个域名 DNS、证书和可管理的部署身份。模板与检查命令已就绪，拿到资源后继续语法检查和端到端验收。

依据：[nginx proxy 模块](https://nginx.org/en/docs/http/ngx_http_proxy_module.html)（缓存方法、键、TLS、请求头），[nginx HTTP 核心模块](https://nginx.org/en/docs/http/ngx_http_core_module.html)（body 缓冲与变量）。
