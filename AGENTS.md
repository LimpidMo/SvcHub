# AGENTS.md - SvcHub

KernelSU / Magisk / APatch 通用模块：开机自启 + 保活两类服务（Termux 服务 + 二进制服务），`webroot/index.html` 单页 WebUI（管理器内 JS API + busybox httpd 外部直连双通道）。POSIX shell + 单文件前端，无构建系统、无包管理器、无 CI。

**事实源优先**：配置 schema 看 `lib/config.sh`（`SETTING_KEYS`/`load_web_conf` 默认值）、错误文案看 `lib/i18n.sh`、冒烟用例看 `tools/smoke.js` 头注释、打包清单看 `tools/pack.py` 的 `REQUIRED_FILES`。本文档只记跨文件事实、约定与坑，凡与代码冲突以代码为准。

**目录**：[文件地图](#文件地图) · [配置](#配置) · [运行时路径](#运行时路径设备上) · [执行流](#执行流) · [校验与自动化测试](#校验与自动化测试) · [文档站](#文档站vitepress--github-pages) · [CHANGELOG 规则](#changelog-编写规则) · [沙盒调试](#沙盒调试) · [约定与坑](#约定与坑)

## 文件地图

| 文件 | 职责 |
|---|---|
| `lib.sh` | 公共库 facade：调用方先设 `MODDIR=${0%/*}` 再 source，否则 `exit 1`；按固定顺序 source `lib/` 八模块（只被它 source，不单独执行） |
| `lib/core.sh` | 路径/常量、Termux 环境、su 探测、日志与轮转、`run_lines`、校验/集合判断、`enc_js`/`dec_js`、JSON 助手 |
| `lib/i18n.sh` | `ui_msg`/`ui_fill` 双语文案表 |
| `lib/config.sh` | `SETTING_KEYS` schema、设置/服务/更新条目读写与版本字段回写、`load_web_conf` |
| `lib/proc.sh` | pid 判定、启停、收尾命令、`stop_all`/`compute_runset` |
| `lib/policy.sh` | 定时窗、亮屏/锁屏、Wi-Fi 策略与启动门控、唤醒锁、巡检轮（周期与 Action 手动共用，带互斥锁） |
| `lib/webui.sh` | 会话、失败计数、密码/Token、端口与 busybox |
| `lib/download.sh` | 通用下载（curl/busybox 超时、进度日志）、sha256 校验、归档识别与解包 |
| `lib/github.sh` | GitHub release 探测、资产模板匹配、代理回退、`source.json` 拉取与版本比较 |
| `customize.sh` | 安装入口（`ASH_STANDALONE=1`）：保留旧 `config/` 三文件与 `run/session/tsess_*` → 音量键选语言（升级沿用旧值，5 秒超时默认中文）→ 选 DNS 挂载（不选写 `skip_mount`）→ chmod 补 exec 位 → Termux 检测 |
| `service.sh` | 开机入口：清残留 → 写 `run/boot_id` → 后台开机命令 → 默认哈希落盘/迁移 → 起 httpd（开关开且哈希就绪，失败不阻塞）→ `nohup supervisor.sh` |
| `supervisor.sh` | 保活守护，单实例（`run/supervisor.pid`），按 `sleep_interval` 分片巡检；`disable` 时停全部服务+httpd 后退出 |
| `action.sh` | WebUI/Manager 子命令 API（`case "$1"` 白名单分发，source 时只定义函数不执行）；`savesettings` 拒 `webui_*` 键 |
| `updater.sh` | 二进制更新 CLI（`check`/`update <name>`/`updateall`）与更新策略：版本探测、本地版本实测、备份回滚；单实例锁 `run/update.pid`，日志每行 `[条目名]` 前缀 |
| `httpd.sh` | 外部访问 httpd 生命周期（`start|stop|status`），supervisor pid+端口双探活保活 |
| `uninstall.sh` | 杀 supervisor、停全部服务与 httpd 后 `rm -rf run/`，只碰自家资源 |
| `webroot/index.html` | 单文件 SPA：有管理器 API 走 `ksuApi.exec`，无 API 走 fetch + 登录页 + `whoami` 静默自检 |
| `webroot/manifest.json` / `sw.js` / `img/` | PWA 清单（相对 `./` 任意端口可装）/ 占位 SW（仅安装资格，`svchub-shell-vN` 改版本触发重装，不缓存请求）/ 图标 |
| `webroot/cgi-bin/api.cgi` | CGI 鉴权网关（同进程 source `action.sh` 透传）；`getsettings` 出站过滤哈希/Token，`webuistart|stop` 只 403 |
| `config/setting.conf` | 23 键 `KEY=value`（多行值 `enc_js` 转义存单行，600 权限），见 [配置](#配置) |
|`config/services.conf`|服务项 8 段 `type|name|port|note|auto|cmd|end_cmd|cfg`，见 [配置](#配置) |
| `config/update.conf` | 更新条目 10 段，见 [配置](#配置) |
| `config/web.conf` | 外部访问 6 项（`WEBUI_LISTEN`/`WEBUI_PORT`/`SESS_TTL`/`TOKEN_DAYS`/`FAIL_MAX`/`FAIL_LOCK`），默认值唯一事实源 `lib/config.sh` 的 `*_DEF` |
| `docs/` | VitePress 文档站，见 [文档站](#文档站vitepress--github-pages) |
| `tools/` | `pack.py` 打包 / `check.sh` 校验 / `test-lib.sh` lib 单测 / `check-i18n.js` 文案检查 / `smoke.js` 冒烟 / `mock-server.js`+`busybox.exe` 沙盒桥 |
| `system/etc/resolv.conf` | 可选 DNS 覆盖，`skip_mount` 控制是否挂载 |
| `META-INF` | Magisk 安装校验 |

## 配置

- **schema 唯一定义在 `lib/config.sh` 的 `SETTING_KEYS`（23 键）**，键语义看代码内注释与该文件；新增键须同步 `setting_var_load` + `setting_var_set` + `action.sh cfg_apply_one` 校验 + 前端字段。23 键：`sleep_interval`（10~86400 默认 60）、`server_dir`（默认 `/data/media/0/Server`）、`boot_commands`、`language`（zh/en）、`wifi_service_enabled`/`wifi_service_names`（连接组）/`wifi_service_names_off`（断开组）/`wifi_ssids`（空=连接即允许，非空=白名单匹配才允许）、`schedule_enabled`/`schedule_stop`/`schedule_start`、`screen_service_enabled`/`screen_service_names`（锁屏停）、`screen_resume_names`（亮屏恢复白名单）、`wake_lock_enabled`（写 `/sys/power/wake_lock`，内核无接口 savesettings 拒绝）、`patrol_enabled`、`termux_root_names`、`webui_enabled`/`webui_password_hash`/`webui_password_default`/`webui_token`、`update_proxy_prefix`（空=直连，仅 http(s)，存时末尾无 `/` 自动补）、`update_check_interval`（仅 0/3600/86400/604800）
- 写入模型：原子替换（`.tmp` → `mv`，600 权限），写后清 `LOAD_CFG_DONE`；`load_cfg_sh` 同进程缓存（`load_settings`+`load_services`），高频只读走 `webui_status_fast`（sed 直读三键免全量 load）
- `webui_*` 四键不走 `savesettings`（专用子命令）；`webui_password_default=1`（仍是默认密码）时外部通道业务接口 403 仅放行登录/改密，管理器 `webuistart` 拒开，改密即清零；空哈希首次生成随机盐 admin 哈希落盘
- `services.conf`：文件 8 段 `type|name|port|note|auto|cmd|end_cmd|cfg`（先全部 termux，`# binary` 后全部 binary）；内存两类统一 7 段（去 type）。`auto` 为 `true`/`false`；`cmd`/`end_cmd` 字段内管道符存为 `\x7c`（`dec_js` 还原，段分隔仍为 `|`）。首行 `# svc-v1.6.1 ...；\x7c 代表管道符` 为格式标记，`load_services` 按标记分档迁移（`# svc-v1.5.4` 重排 end_cmd/cfg、auto 转布尔、末段裸 `|` 转 `\x7c`；`# svc-v1.5.3` note 移到 port 后；`# svc-v1.5.2` 补空 note；`# svc-v1.4.0` 补空 cfg/note；`# svc-v1.3.6` 及无标记逐级补空），写回自动升级——**按标记分档，不用段数判断**。非法行读时跳过记 supervisor.log，写时整单拒绝带行号
- `update.conf`：10 段 `name|repo|asset|target|mode|svc|ins_ver|vercmd|update_ver|auto`；`mode`=unzip（解包并入目标二进制所在目录，只覆盖归档内文件；旧 `file`/`dir` 读时自动迁移为 unzip）/raw（不解包）；`vercmd` 是**版本查询参数**（实际执行 `<目标路径> <参数>`），含 `|` 拒绝；`auto`=1 时检查发现新版本自动更新。非法行读跳过、写整单拒绝带行号；升级时 `customize.sh` 保留
- `web.conf` 由 `load_web_conf` 白名单解析 + 范围钳制（非法回 `*_DEF` 默认，改后开关重开生效）
- 名单类键（`wifi_*`/`screen_*`）换行分隔，`validate_name_list` 校验；改名/删服务须同步清名单免留孤儿

## 运行时路径（设备上）

| 路径 | 用途 |
|---|---|
| `run/*.pid` | 每服务一个（setsid 进程组 leader）+ `supervisor.pid`/`httpd.pid`/`update.pid`（更新单实例锁） |
| `run/boot_id` | `date +%s`，status 返回，前端失配清缓存 |
| `run/session/sess_*` | 密码会话（内容=过期戳，SESS_TTL）；改密清空，过期惰性删除 |
| `run/session/tsess_*` | Token 会话（TOKEN_DAYS）；regen 清空，改密不清，重装未过期保留 |
| `run/webui_fail_*` | 按 IP 失败计数（`次数:解锁时间`），锁定期内不删 |
| `run/update_last_check` / `run/update_tmp/` | 上次周期检查时间戳 / 更新临时文件（结束即清） |
| `run/cache/source.json` / `run/cache/runtime.json` | 服务与运行环境资源清单缓存（在线成功后写；开机与重装清理；在线失败回退） |
| `run/bindl_tmp/` / `run/bindl.pid` / `run/bindl.name` / `run/bindl.kind` | 资源下载临时目录、单实例锁、当前任务名与类型 `service|runtime`（失败/暂停清理） |
| `log/*.log` | 每服务一个 + supervisor/boot_commands/run_test/stop/screen/schedule/webui/update/bindl |
| `disable` | 存在则 supervisor 停全部+退，service.sh 跳过启动 |

## 执行流

1. **保活巡检**：`supervisor.sh` 三阶段等待（boot_completed → ce_available → su_ready，最多 300s 超时仍继续）→ 每轮批量 `detect_running` 启动 `auto=true` 且未被 `starts_blocked_reason` 阻断的服务 → `sleep_slice` 把间隔拆 ≤60s 分片（亮屏启停开启且等待态压 10s）。分片内边沿顺序与优先级：`disable` > 定时窗（全停含白名单）> 熄屏（停非白名单）> 巡检 > Wi-Fi（停无条件、启动受 SSID 门控）。停止路径收敛 `stop_svc`，确认死后执行收尾命令（`run_end_cmd`，与启动 cmd 同模型整段一次 `su -c`，记 `log/stop.log`）
2. **巡检关闭**（`patrol_enabled=0`）只停周期拉起：开机首轮仍放行（`PATROL_BOOT`），出停止窗/亮屏解锁经 `PATROL_RESUME`（sched/screen）放行一次，Wi-Fi 边沿启停照常；httpd 保活/日志轮转/边沿检测不受影响
3. **管理器通道**：`index.html` → `ksuApi.exec("sh $MODDIR/action.sh <subcmd>")` → 白名单分发。注意实机 `ksu.exec` 是同步调用且只保留 stdout 最后一行：action 返回给管理器的结构化数据必须单行，前端先渲染弹窗/加载态再调用。前端：`init` 双预加载，失败各整体重试一次（并发复用同一 promise）；全量保存先 `savesettings` 后 `saveservices`，开关/服务增删走单键；服务弹窗 `modal-svc` 复用，四个名单选择弹窗 `openWifiModal` 复用（互斥组已选置灰）
4. **外部通道**：`api.cgi` 鉴权三轨（Cookie `SVC_SESS` 按 SESS_TTL / Bearer Token 按 TOKEN_DAYS / 业务接口 `?token=`）→ 透传 `action.sh`。会话复用续期不新建；Token 本身永不过期，仅 regen（换 Token 并清 Token 会话）/重装失效；改密只清密码会话；连续错 `FAIL_MAX` 次锁 `FAIL_LOCK` 秒；前端 `httpToken` 内存变量靠 Cookie + `whoami` 静默恢复
5. **二进制更新**：`ins_ver`（已装）与 `update_ver`（检查到的）都落盘，`getupdates` 离线比较出 `has_update`；版本取 release `tag_name`（与资产文件名无关），资产模板 `{ver}`/`{tag}` 占位。`updatecheck`/周期检查都后台拉起 `updater.sh check` 立即返回（manager 通道同步 XHR 不能等下载），前端轮询 `updatestatus`；`check` 逐条目串行，`auto=1` 且有更新直接进完整更新流程。手动/自动共用 `update_entry`：探测 → 比对 → 拼资产名 → 下载（进度写日志）→ sha256 校验 → 解包 → 停关联服务（第 6 段 `svc` 软引用，空则不停）→ 同目录 `.svchub_new` + `mv` 覆盖 → 启服务 → 探活 → 失败回滚，成功写 `ins_ver`

## 校验与自动化测试

无 CI。两个入口：

```powershell
sh tools/check.sh      # 秒级：语法 + 重复函数 + lib 单测 + i18n 一致性 + 打包清单，无设备/桥
node tools/smoke.js    # 端到端冒烟（需 Git Bash，1~2 分钟）：临时隔离沙盒，不碰 .mock-sandbox 与仓库 config/
```

**何时跑 smoke（判据：smoke 只断言后端行为——JSON 成败、落盘内容、cookie/锁定、pid/日志、页面含 ksu 垫片）**：

| 改动 | 跑什么 |
|---|---|
| 纯文档/注释、CSS/布局、图标/manifest、`t()`/`data-i18n` 文案对（不动错误消息原文） | 只 `check.sh` |
| 后端逻辑（`lib/*.sh`、`action.sh`、`api.cgi`、启停/校验/鉴权/更新） | 必跑 smoke |
| 改到 smoke 断言的错误消息原文（`第 N 行`/`不存在`/`拒绝执行`/日志标记） | 必跑 smoke |
| `supervisor.sh`/`service.sh` 逻辑 | smoke 前须 `stop` 再起（reflash 不覆盖这两个） |
| 拿不准 | 跑——比判断便宜 |

打包（`tools/pack.py`，零依赖）：清单唯一事实源 `REQUIRED_FILES`（新增模块文件必须同步）；`config/web.conf` 不入包（不在 `REQUIRED_FILES`，本地手改文件防泄密，缺失/非法项回 `lib/config.sh` 的 `*_DEF` 默认值）；`.sh`/`.cgi` 手写 `ZipInfo.external_attr` 写 755（Windows zipfile 不带 POSIX 位）；版本读 `module.prop`，产物 `dist/SvcHub_v<version>.zip`（同名递增 `_1`），覆盖写 `dist/SHA256.txt`。

## 文档站（VitePress + GitHub Pages）

- `docs/` 部署到 `https://limpidmo.github.io/SvcHub/`：`.github/workflows/deploy-docs.yml` push master 且 `docs/**`/`CHANGELOG.md` 变更时构建；本地 `cd docs && npm run dev`，验证 `npm run build` + `npm run preview`
- 双语 locales：root=中文，`en`=英文（`/en/`）；两侧 `i18nRouting: false`——切语言回各语言首页（changelog 仅中文，按路径推导英文页会 404）；源文件在 `docs/public/`（srcDir），英文镜像 `public/en/` 一一对应
- 页面是 README 超集；功能开发期只写 CHANGELOG.md，**不同步** README/站点；发版前功能定型再统一补齐四处（README 两语言 + 站点两语言）
- 坑：**srcDir 必须指 `public/`**（用 docs 根会扫进 `docs/superpowers/` 的 specs 报缺 end tag）；VitePress 硬编码只复制 `srcDir/public`，`images/` 靠 build 脚本末尾 Node 补拷进 dist；`docs/public/images/` 被站点/README 双方引用勿改名；`.mts` 不能 import png；内联 CHANGELOG 用 `<!--@include: @/../../CHANGELOG.md-->`（`<<<` 是代码片段语法会整页进 pre）；CHANGELOG.md 必须 LF（`.gitattributes` 已管）

## CHANGELOG 编写规则

给用户看的发布记录，不是开发日志。**只写用户可见的变化**（禁函数名/文件名/配置键名/提交号；`Fixed` 写现象不写根因），**不写模块无关内容**（README/docs 站更新不进）。固定三节 `Added`/`Changed`/`Fixed`（无内容的节整省），每条一句话动词开头、中文标点。版本号与 `module.prop` 的 `version` 一致（`## [x.y.z] - YYYY-MM-DD`），未发布变化先放 `[Unreleased]`。不兼容/需手动处理的变化带 `！` 醒目标注。

## 沙盒调试

浏览器级操作走 `$control-browser` 插件技能。脚本级联调用 `tools/mock-server.js`（Node 零依赖，需 Git Bash），在 PC 上跑真实脚本做端到端断言：

| 通道 | 端口 | 性质 |
|---|---|---|
| 管理器 | 8090 | 桥下发 index.html 并注入 ksu 垫片（同步 XHR → `POST /__exec` → bash 真执行 `sh action.sh`） |
| 外部访问 | 5555 | 沙盒自起 busybox httpd，真实 CGI 链路（登录/会话/审计/高危拦截全真） |

```powershell
node tools/mock-server.js          # 启动桥 → http://127.0.0.1:8090
node tools/mock-server.js reflash  # 热更新：只覆盖沙盒脚本（CGI 每请求现读磁盘）
node tools/mock-server.js stop     # 停桥 + 停沙盒服务（同 Ctrl+C）
node tools/mock-server.js reset    # 恢复出厂：删沙盒 config/run/log 重建示例
```

- 沙盒默认 `<repo>/.mock-sandbox/modules/SvcHub`；`--sandbox-root`/`--bridge-port`/`--web-port` 起隔离实例（`stop`/`reflash` 同参数，smoke 即用）。`SVCHUB_MOCK=1` 绕开 dumpsys/su，`SVCHUB_SERVER_DIR` 兜底 PC 无该目录
- 模拟态：`curl "http://127.0.0.1:8090/__wifi?state=on&ssid=Home"`、`__screen?screen=off&lock=lock`——写 mock 文件，supervisor 下一分片生效
- 沙盒 demo 密码 `admin`（首次登录强制改密）；验密码先离线算 `sha256(盐+pw)` 比对，别在登录接口试错烧 `FAIL_MAX` 锁 127.0.0.1
- `node tools/smoke.js` 脚本化全部断言（套件与顺序见 `tools/smoke.js` 头注释）；手工 curl 排查照抄其 `request`/`execSub` 封装

**何时冒烟**：见「校验与自动化测试」的判据表。

**坑**：
- Windows pid 空间错位：busybox httpd 按 shebang exec CGI 会落到自己的 sh（Windows pid），与 Git Bash/MSYS fork 的服务 pid 互不可见 → status 全 stopped、巡检反复重启泄漏进程。沙盒拷 api.cgi 时已把 shebang 重写为 Git Bash 绝对路径（`copyScripts` 内），仅 PC 沙盒存在此问题
- 8090 上访问 `/cgi-bin/api.cgi` 一律 404（桥无该路由，别误判代码问题）；PWA 三路径 `/manifest.json`/`/sw.js`/`/img/*` 桥已直发
- 直接 `sh action.sh <sub>` 不带路径 → `$0` 无斜杠 MODDIR 空 → `exit 1`
- 改完代码桥不自动重启，静态验证后提示用户 `reflash`（`supervisor.sh`/`service.sh`/`mock-server.js` 本身须 `stop` 再启动）

## 约定与坑

| 主题 | 规则（现象 → 规避） |
|---|---|
| LF | `.gitattributes` 强制 `*.sh`/`module.prop`/`*.conf`/`*.cgi`/`*.html`/`*.json` 为 LF——CRLF 破坏 Android shebang |
| POSIX sh | 全脚本兼容 `/system/bin/sh`；函数不定义在 `case` 分支中间（`sh -n` 报错）；字段切分统一 `IFS='|' read -r ... <<EOF`，**禁用 `${var%%\|*}` / `${var#*\|}` 等裸竖线参数展开**（PC shell 正常、设备 shell 会失效导致字段错位，`check.sh` 已静态拦截）；`action.sh` 不 eval、不用 `pkill -f` |
| 服务详情 | 状态页展开走 `svcdetail` 按需取 `cmd`/`end_cmd`/`note`；`find_service_row` 返回 `type|7段`，必须先用 `IFS='|' read -r _kind row` 去 type 再切字段，禁止 `${info#*\|}` |
| 进程管理 | 运行判定唯一走 pid 文件（`pidfile_alive` 布尔判定须 `>/dev/null`），不按进程名匹配；`stop_svc` 先 SIGTERM 等 2s 再 SIGKILL 发进程组；httpd 端口检查精确比对 `/proc/net/tcp` 第 2 列（子串 grep 会 555 误命中 5555） |
| 服务名 | `valid_name` 仅 `[A-Za-z0-9._-]` 非空；前端另禁系统保留名（纯数字已放开） |
| Termux 身份 | su 探测 `command -v su` → `/system/bin/su`；`launch_svc` 按 `termux_root_names` 决定 root 或注入 `TERMUX_ENV` 以 termux 用户跑（PATH 末段**不带反斜杠**，带 `\` 变字面死串命令全 127；`SVCHUB_MOCK=1` 用精简版去掉真机专用三条变量） |
| 配置写入 | `read_kv_b64` 收 `key=BASE64`，白名单+校验（`validate_name_list`/`validate_rows` 唯一实现）→ 覆盖内存全局 → `write_*` → 回读探活；`saveservices` 键为 `termux_services\|binary_services` |
| 日志轮转 | `rotate_log` 截半段 `cat tmp > log` 保 inode；统一阈值 1MB（`LOG_MAX_BYTES`） |
|busybox httpd/CGI|httpd 下 `$0` 只有 basename（MODDIR 经 `SCRIPT_FILENAME` 解析）；CGI 头体间必须空行（LF）否则 body 被吞；`httpd -h` 须绝对路径；exec 位三处同步（pack.py/customize.sh/httpd.sh 自检）；`read` 无尾随换行返回非零但变量有效（`||[ -n "$line" ]` 兜底）；Win busybox `head` 无 `-c`（读 body 用 `cat`）；POST 上限 64KB，413 须主 shell `exit`（`$(...)` 拦不住）；`httpd.sh` 的 `start`/`stop` 全程持 `run/httpd.lock` 互斥并在锁内 `load_web_conf`，supervisor 保活只调 `httpd.sh start` 不在锁外 `kill_by_name httpd`/`rm httpd.pid`；`webuiconfsave`（仅管理器，CGI 403）改监听/端口时先 stop 成功再写 `web.conf` 再 start（防保活按新端口误拉），回滚靠 `run/web.conf.bak.*` 快照而非逐键变量|
| 外部访问安全 | 三重防 CSRF（SameSite=Lax + `X-Requested-With` 头 + Origin 同源；Bearer/`?token=` 不校验）；`cgi_status` 统一带 nosniff/no-store/no-referrer；`webui.log` 全审计（`log_flat` 压行防伪造）；高危命令只拦交互入口（`dangerous_line`），服务 cmd 永不拦 |
| 前端渲染 | 开关先即时渲染保存走后台（失败回滚），忙标志防连点；`localStorage` 只存 `STATUS_BOOT_KEY`（boot_id 失配清缓存）；DOM 渲染一律 `escapeHtml`/`textContent`（CSP `unsafe-inline` 兜不住漏转义）；成对逻辑统一 `parseRows`/`saveService`/`openModal`（type 参数化） |
| 前端 i18n | 静态文本 `data-i18n`，属性 `data-i18n-attr`，动态走 `t('键名', {n:...})`；`TEXTS` 两侧键必须一一对应（漏一边回落中文）；`zh` 值逐字等于改动前中文串（`applyLang('zh')` 恒等=中文零回归判据）；切语言 `applyLang`→`renderAll()` 只重渲染不发请求 |
| 后端 i18n | 所有用户可见文案走 `ui_msg`（中文原文即 zh 值）；**改中文原文=换键，英文表须同步**；英文 `printf` 实参个数须与 `%s` 一致（busybox 少参输出空串）；模板含 `%` 写 `%%`；`%s` 实参必须在 `$(...)` 内部（外层命令拿不到）；`ui_msg 'x %s' "$v"` 占位符不会被替换 |
| cmd 转义 | 服务命令库存恒为字面 `\n` 单行；前端 `normalizeCmd` 不给行尾补 `;`（`do;`/`then;` 会语法错，仅末行去分号防 `;;`）；`launch_svc` 执行前 `dec_js` 还原真换行 |
| awk/模式 | 转义只用逐字符 substr 拼接（busybox `gsub` 反斜杠语义与 gawk 不一致）；取末字段禁 `$5`（cmd 含管道被截断）用 `for(i=6;i<=NF;i++)` 重拼；`case` 双引号内 `*` 是字面量（曾致 `rm -rf /*` 漏拦），多模式用 `grep -m1 -E` |
| 共享助手 | 跨脚本逻辑收敛 `lib/`：`sup_log`/`run_lines`/`compute_runset`/`starts_blocked_reason`（启动禁令唯一门控）/`refresh_screen_gate`（fail-open）/`stop_all`；新增重复逻辑先进 lib 再调用 |
| 二进制更新 | 探测走 `api.github.com` API（`github.com/.../releases/latest` 代理 302 返 403）；未认证配额 60 次/时/IP；归档按 magic bytes 识别不靠扩展名；替换必须同目录写 `.svchub_new` 再 `mv`（`/data/media/0/Server` 是 FUSE，跨目录 mv 不原子）；设备下载靠 busybox wget（toybox 不支持 HTTPS），curl 存在则优先但 4xx/5xx 不重试；**周期只探测不替换**（上游坏 release 是常态）；`cmd_check` 的 `check_entry` 把资产列表写 `run/update_tmp/latest.assets`，自动更新直接复用；本地版本靠「目标路径+查询参数」实测，字段只填参数 |
| 管理器 exec 输出 | **实机 `ksu.exec` 只保留 stdout 最后一行（libsu fastCmd）**：多行 JSON 前端只剩 `]`，`JSON.parse` 失败并显示“获取资源列表失败”，但外部 5555 CGI 正常；遇到“管理器不行、外部可以”先查这里。`action.sh` 返回结构化数据必须压成单行（`binlist` 用 `tr -d '\n\r'`），错误细节写 `log/bindl.log` 或返回单行 JSON，不依赖 stderr；同步调用会卡住首屏，先渲染弹窗/加载态再调用 |
| 资源清单 | `source.json` / `runtime.json` 采用缓存优先 + 后台刷新：`binlist` 只读 `run/cache/{source,runtime}.json`；`binlistrefresh` 立即返回并拉起 `action.sh binlistjob`，同类型单任务；`binliststatus` 只读状态文件，前端仅在任务运行期间轮询，关闭弹窗停止轮询但后台继续。后台拉取仍代理优先（5 秒）回退直连（10 秒），在线成功用 `cmp -s` 比较内容，相同不重写、不同才临时文件 `mv` 原子替换（**不要按 mtime/hash 判断**）；失败回退旧缓存并记 `log/bindl.log`；缓存上限 256KB 且首行首字符必须 `[`；开机清理 `run/cache` |
| 运行环境 | `runtime.json` 条目走 `bindl.sh download-runtime`；落 `SERVER_DIR/runtime/<name>`，声明的 `bins` 在 `SERVER_DIR/bin` 生成包装脚本并仅对这些文件 `chmod +x`（服务下载仍不自动 chmod）；`launch_svc` 与 `run_end_cmd` 仅二进制服务将 `SERVER_DIR/bin` 注入 PATH，Termux 服务不注入；GitHub 探测资产允许 `digest: null`（输出 `name||size`，跳过校验） |
| 下载与解包 | busybox `wget` 无内置超时参数，必须用系统或 busybox `timeout` 包装，并清理 `http_proxy`/`https_proxy` 等环境变量；`tar` 验真看自身退出码且列表非空，**禁止把 `tar -tzf` 输出管道交给 `grep`**（管道只看 grep 退出码，裸 `.gz` 会误判成 tar 后解出 `payload`）；裸 gz 优先用 gzip 头内嵌 FNAME，兜底资产名去压缩后缀再兜底 `payload`；下载失败/暂停清 `run/bindl_tmp` |
| 构建产物 | `*.zip`/`run/`/`log/`/`dist/`/`.mock-sandbox/` 已 gitignore，勿新增入库 |
