# 二进制服务

::: danger 事先申明
本页二进制服务文件多为来源自 GitHub 仓库，或从其他可信渠道下载相关资源。本篇配置仅供学习参考，请自行斟酌文件及配置安全性后按需配置，对自己配置和操作结果负责。
:::

## 通用约定
- **配置相关**
    - 配置导入入口：WebUI -> 服务配置 -> 添加服务 -> 底部导入按钮 -> 粘贴并
    - 服务命令默认在工作目录 `/data/media/0/Server` 运行，即外部存储目录 `/storage/emulated/0/Server`。使用相对路径 `cd` 进入服务目录，不依赖绝对路径。
    - 手动下载后把文件解压到 `/storage/emulated/0/Server/xxx`，`xxx` 是你创建的文件夹，通常与服务同名。可在文件管理器中把 `/data/media/0/Server/xxx` 下的二进制文件权限改为 `755`，这样服务命令里就可以去掉 `chmod +x ./二进制文件`。
    - `--port`、`--data` 等参数并非对所有服务有效。具体查看对应项目文档。
    - 端口字段仅用于标识。实际监听端口由服务自身配置决定，并非所有端口都是 Web 页。
- **补充说明**
    - 部分服务需要 DNS 解析，安装 SvcHub 时按需挂载开启。二进制服务已默认使用系统内置 CA 证书；若仍遇到证书校验失败，可安装 Termux 的 CA 证书作为备选：`pkg update && pkg install ca-certificates -y`，并在服务命令前加 `export SSL_CERT_FILE=/data/data/com.termux/files/usr/etc/tls/cert.pem`。也可自行获取可信证书。
    - 部分服务配置可能会随版本更新而改变，配置因此可能会有时效性、兼容性问题，以对应项目实际情况为准，本文为基础配置仅作参考。
- 下载文件前往对应仓库的 Releases 中下载
- 若觉得服务好用，可以为对应仓库点 Star，支持作者继续发版


## AI 工具

### Magpie 本地 AI 网关路由

- **介绍**：一个本地 AI 网关，用于集中管理和无缝切换各类 AI Agent 的底层模型，且支持插件、自动签到。
- **下载**：[yetone/magpie](https://github.com/yetone/magpie)，下载最新 `magpie-cli-android-arm64`，无需解压
  - 插件服务需要 bun：可在资源下载页「运行环境」安装，或从 [oven-sh/bun](https://github.com/oven-sh/bun) 下载最新 `bun-linux-aarch64.zip`，解压后将 `bun` 放入 magpie 文件夹
- **名称**：`magpie`
- **端口**：`3430`
- **服务命令**：

```shell
# 默认使用资源下载页安装的 bun（位于服务目录 bin 下）
export MAGPIE_BUN="$PWD/bin/bun"
# 手动下载 bun 解压放入 magpie 文件夹时，注释掉上行并取消注释下行
#export MAGPIE_BUN="$PWD/magpie/bun"
cd magpie
chmod +x ./magpie-cli-android-arm64
# 设置环境变量（把配置写到当前目录下的）
export HOME=$PWD
export XDG_CONFIG_HOME=$PWD/.config
export XDG_DATA_HOME=$PWD/.local/share
export XDG_CACHE_HOME=$PWD/.cache
# 取消该环境变量则由程序生成 key，自行查看运行日志获取
export MAGPIE_WEB_KEY="你的16位网页登录长密码"
# 手动下载 bun 时取消下行注释
#chmod +x ./bun
# 若需局域网使用加 --lan 参数并自行配置证书
./magpie-cli-android-arm64 web --no-open
```

### moepie 本地 AI 网关

- **介绍**：[yetone/magpie](https://github.com/yetone/magpie) 的维护分支，去掉默认内置推广，使用猫派图标，加入便携数据目录，兼容 magpie 插件生态
- **下载**：[lingqiqi5211/moepie](https://github.com/lingqiqi5211/moepie) 的 Releases，下载 `moepie-cli-android-arm64`，无需解压
  - 插件运行在 Bun 上，可在资源下载页「运行环境」安装
- **名称**：`moepie`
- **端口**：`3430`
- **服务命令**：

```shell
# 默认使用资源下载页安装的 bun（位于服务目录 bin 下）
export MAGPIE_BUN="$PWD/bin/bun"
cd moepie
chmod +x ./moepie-cli-android-arm64
# 设置环境变量（把配置写到当前目录下的）
export HOME=$PWD
export XDG_CONFIG_HOME=$PWD/.config
export XDG_DATA_HOME=$PWD/.local/share
export XDG_CACHE_HOME=$PWD/.cache
# 取消该环境变量则由程序生成 key，自行查看运行日志获取
export MAGPIE_WEB_KEY="你的16位网页登录长密码"
# 若需局域网使用加 --lan 参数并自行配置证书
./moepie-cli-android-arm64 web --no-open
```

### WorkBuddy2API 网关面板

- **介绍**：把 WorkBuddy 账号提供的 AI 服务包装为 OpenAI 兼容 API 的多账号网关，自带 Web 管理面板
- **下载**：[misakano7545/workbuddy2api-panel](https://github.com/misakano7545/workbuddy2api-panel)，下载最新 `wb2api-panel-X.X.X-linux-arm64.tar.gz`（内含 `wb2api` 二进制与 `config.example.json`）
- **名称**：`wb2api`
- **端口**：`7863`
- **服务命令**：

```shell
cd wb2api
chmod +x ./wb2api
./wb2api
```

::: warning
**注意**：WorkBuddy2API 所属反代，因使用非官方客户端肯可能导致账号风控 / 封禁 ！！！请自行评估风险使用。首次启动会在同目录自动生成 `config.json`（含随机 `api_key`）日志中亦会展示。服务所需DNS配置，SvcHub 安装选择挂载 dns 解析配置
:::


## 网络工具

### Mihomo 代理内核

- **介绍**：Clash Meta 内核，支持多协议代理与规则路由，配置文件驱动
- **下载**：[MetaCubeX/mihomo](https://github.com/MetaCubeX/mihomo)，下载最新 `mihomo-android-arm64-v8-vX.X.X.gz`（gzip 压缩，解压后重命名为 `mihomo`；另有 `mihomo-linux-arm64-vX.X.X.gz` 可用）
- **名称**：`mihomo`
- **端口**：`9090`（外部控制器；代理端口以 `config.yaml` 的 `mixed-port` 为准）
- **服务命令**：

```shell
cd mihomo
chmod +x ./mihomo
# 设置当前为mihomo的工作目录，自动查找 config.yaml、缓存等文件
./mihomo -d ./ 
# 亦可使用 -f 指定配置文件
# mihomo -f config.yaml
```

### Sing-box 代理内核

- **介绍**：高性能通用代理内核，支持多种协议与规则路由，配置文件驱动
- **下载**：[SagerNet/sing-box](https://github.com/SagerNet/sing-box)，下载最新 `sing-box-X.X.X-android-arm64.tar.gz`
- **名称**：`sing-box`
- **端口**：`9090`（以配置文件 dashboard 端口为准）
- **服务命令**：

```shell
cd sing-box
chmod +x ./sing-box
# 先把配置文件放到当前目录 config.json，可先校验语法
# ./sing-box check -c config.json
./sing-box run -c config.json
```

### EasyTier 异地组网

- **介绍**：去中心化 Mesh 组网内核，P2P 打洞组建虚拟局域网，支持多协议与公共中继节点
- **下载**：[EasyTier/EasyTier](https://github.com/EasyTier/EasyTier)，下载最新 `easytier-linux-aarch64-vX.X.X.zip`（内含 `easytier-core` 内核与 `easytier-cli` 管理工具）
- **名称**：`easytier`
- **端口**：`11010`（TCP/UDP 监听，无 Web 页，端口仅作标识，也可不填）
- **服务命令**：

启动命令填

```shell
cd easytier
chmod +x ./easytier-core
# 配置文件生成可用 https://gen.qtet.cn/ ，或使用程序默认生成再保存
./easytier-core -c config.toml && sh easytier-core.sh route
```

结尾命令填

```shell
sh easytier-core.sh clear
```

若运程设备开启子网代理在在脚本中填写`EXTRA_ROUTES`字段

::: details easytier-core.sh 放同文件夹下，点击查看完整脚本代码

```shell
#!/system/bin/sh

# 用法：
# ./easytier-core.sh add     启动 easytier-core 并添加路由，然后脚本退出
# ./easytier-core.sh route    只添加路由，不启动进程
# ./easytier-core.sh clear    只清理本脚本添加的规则，不停进程
# ./easytier-core.sh stop     停止 easytier-core 并清理规则
# ./easytier-core.sh status   查看状态

ACTION="${1:-add}"

MODDIR=$(pwd)

EASYTIER="${MODDIR}/easytier-core"
CONFIG_FILE="${MODDIR}/config/public_config.toml"
LOG_FILE="${MODDIR}/easytier.log"

# 自定义路由表编号
TABLE=9001

# 远端设备开启的子网代理。192.168.31.0/24，则 EXTRA_ROUTES="192.168.31.0/24"
# 如果手机当前就在 192.168.31.0/24，脚本添加时会自动跳过，避免破坏本地局域网。
EXTRA_ROUTES=""

[ "$(id -u)" = "0" ] || {
    echo "需要 root 运行"
    exit 1
}

[ -f "$EASYTIER" ] || {
    echo "找不到：$EASYTIER"
    exit 1
}

[ -f "$CONFIG_FILE" ] || {
    echo "找不到：$CONFIG_FILE"
    exit 1
}

chmod +x "$EASYTIER" 2>/dev/null

if [ ! -e /dev/net/tun ]; then
    mkdir -p /dev/net 2>/dev/null
    ln -s /dev/tun /dev/net/tun 2>/dev/null
fi

log() {
    echo "[easytier] $(date '+%F %T') $*" >> "$LOG_FILE"
}

get_et_iface() {
    sed -n 's/^[[:space:]]*dev_name[[:space:]]*=[[:space:]]*"\{0,1\}\([^",[:space:]]*\)"\{0,1\}.*/\1/p' \
        "$CONFIG_FILE" 2>/dev/null | head -n1
}

detect_tun_iface() {
    ip -o link show 2>/dev/null | awk -F': ' '$2 ~ /^tun[0-9A-Za-z_]+$/ {print $2; exit}'
}

get_config_cidr() {
    sed -n 's/^[[:space:]]*ipv4[[:space:]]*=[[:space:]]*"\{0,1\}\([^",[:space:]]*\)"\{0,1\}.*/\1/p' \
        "$CONFIG_FILE" 2>/dev/null | head -n1
}

cidr_to_subnet() {
    CIDR="$1"
    [ -n "$CIDR" ] || return 1

    case "$CIDR" in
        */*)
            ;;
        *)
            CIDR="${CIDR}/24"
            ;;
    esac

    case "$CIDR" in
        */24)
            echo "${CIDR%.*}.0/24"
            ;;
        */16)
            echo "${CIDR%%.*}.0.0.0/16"
            ;;
        */8)
            echo "${CIDR%%.*}.0.0.0/8"
            ;;
        */32)
            echo "${CIDR%/*}/32"
            ;;
        *)
            return 1
            ;;
    esac
}

is_local_subnet() {
    SUBNET="$1"

    case "$SUBNET" in
        */24)
            PREFIX="${SUBNET%.*}"

            for addr in $(ip -4 -o addr show 2>/dev/null | awk '{print $4}'); do
                case "$addr" in
                    ${PREFIX}.*)
                        return 0
                        ;;
                esac
            done

            return 1
            ;;
        *)
            return 1
            ;;
    esac
}

add_route_rule() {
    SUBNET="$1"
    DEV="$2"

    [ -n "$SUBNET" ] || return 0
    [ -n "$DEV" ] || return 0

    if ! ip rule show 2>/dev/null | grep -q "to ${SUBNET} lookup ${TABLE}"; then
        ip rule add to "${SUBNET}" lookup "${TABLE}" priority 100 2>/dev/null
        log "add rule: to ${SUBNET} lookup ${TABLE}"
    fi

    if ! ip route show table "${TABLE}" 2>/dev/null | grep -q "${SUBNET} dev ${DEV}"; then
        ip route replace "${SUBNET}" dev "${DEV}" table "${TABLE}" 2>/dev/null
        log "add route: ${SUBNET} dev ${DEV} table ${TABLE}"
    fi
}

ensure_routes() {
    ET_IFACE=$(get_et_iface)
    [ -n "$ET_IFACE" ] || ET_IFACE=$(detect_tun_iface)
    [ -n "$ET_IFACE" ] || return 1

    ip link show "$ET_IFACE" >/dev/null 2>&1 || return 1
    ip link set "$ET_IFACE" up 2>/dev/null

    CIDR=$(ip -4 -o addr show dev "$ET_IFACE" 2>/dev/null | awk '{print $4; exit}')
    [ -z "$CIDR" ] && CIDR=$(get_config_cidr)

    VIRTUAL_NET=$(cidr_to_subnet "$CIDR")
    if [ -n "$VIRTUAL_NET" ]; then
        add_route_rule "$VIRTUAL_NET" "$ET_IFACE"
    fi

    for r in $EXTRA_ROUTES; do
        if is_local_subnet "$r"; then
            continue
        fi
        add_route_rule "$r" "$ET_IFACE"
    done

    return 0
}

wait_and_add_routes() {
    i=0
    while [ $i -lt 20 ]; do
        if ensure_routes; then
            return 0
        fi
        sleep 1
        i=$((i+1))
    done

    return 1
}

ensure_easytier_running() {
    if pgrep -f "$EASYTIER" >/dev/null 2>&1; then
        return 0
    fi

    log "starting: $EASYTIER -c $CONFIG_FILE"

    if command -v nohup >/dev/null 2>&1; then
        nohup "$EASYTIER" -c "$CONFIG_FILE" >> "$LOG_FILE" 2>&1 &
    elif command -v setsid >/dev/null 2>&1; then
        setsid "$EASYTIER" -c "$CONFIG_FILE" >> "$LOG_FILE" 2>&1 &
    else
        "$EASYTIER" -c "$CONFIG_FILE" >> "$LOG_FILE" 2>&1 &
    fi

    sleep 2
}

get_managed_routes() {
    ROUTES=""

    ET_IFACE=$(get_et_iface)
    [ -n "$ET_IFACE" ] || ET_IFACE=$(detect_tun_iface)

    CIDR=""
    if [ -n "$ET_IFACE" ]; then
        CIDR=$(ip -4 -o addr show dev "$ET_IFACE" 2>/dev/null | awk '{print $4; exit}')
    fi

    [ -z "$CIDR" ] && CIDR=$(get_config_cidr)

    VIRTUAL_NET=$(cidr_to_subnet "$CIDR")
    [ -n "$VIRTUAL_NET" ] && ROUTES="$VIRTUAL_NET"

    for r in $EXTRA_ROUTES; do
        ROUTES="$ROUTES $r"
    done

    echo "$ROUTES"
}

clear_rules() {
    while ip rule del lookup "$TABLE" >/dev/null 2>&1; do
        :
    done

    for r in $(get_managed_routes); do
        while ip rule del to "$r" lookup "$TABLE" >/dev/null 2>&1; do
            :
        done
        ip route del "$r" table "$TABLE" >/dev/null 2>&1
    done

    ip route flush table "$TABLE" >/dev/null 2>&1

    log "rules cleared"
}

case "$ACTION" in
    add|start)
        ensure_easytier_running

        if wait_and_add_routes; then
            echo "EasyTier 已启动，规则已添加。"
            ip route show table "$TABLE" 2>/dev/null
            exit 0
        else
            echo "规则添加失败，请检查：$LOG_FILE"
            exit 1
        fi
        ;;

    route)
        if wait_and_add_routes; then
            echo "规则已添加。"
            ip route show table "$TABLE" 2>/dev/null
            exit 0
        else
            echo "规则添加失败。"
            exit 1
        fi
        ;;

    clear)
        clear_rules
        echo "规则已清理。"
        exit 0
        ;;

    stop)
        pkill -f "$EASYTIER" 2>/dev/null
        clear_rules
        echo "EasyTier 已停止，规则已清理。"
        exit 0
        ;;

    status)
        if pgrep -f "$EASYTIER" >/dev/null 2>&1; then
            echo "easytier-core: 运行中"
        else
            echo "easytier-core: 未运行"
        fi

        echo "rules:"
        ip rule show 2>/dev/null | grep "lookup ${TABLE}" || echo "  无"

        echo "routes table ${TABLE}:"
        ip route show table "$TABLE" 2>/dev/null || echo "  无"
        exit 0
        ;;

    *)
        echo "Usage: $0 [add|route|clear|stop|status]"
        exit 1
        ;;
esac
```
:::



### Cloudflared 内网穿透

- **介绍**：Cloudflare Tunnel 客户端，无需公网 IP 即可把本机服务端口暴露到公网
- **下载**：[cloudflare/cloudflared](https://github.com/cloudflare/cloudflared) 的 Releases，下载 `cloudflared-linux-arm64`，无需解压
- **名称**：`cloudflared`
- **端口**：留空
- **服务命令**：

```shell
cd cloudflared
chmod +x ./cloudflared-linux-arm64
# 在 cloudflared 文件夹创建 token.txt 并填入你的 token
./cloudflared-linux-arm64 tunnel run --protocol http2 --token-file ./token.txt
```

### DDNS-Go 动态域名

- **介绍**：自动把动态公网 IP 更新到域名解析记录，支持阿里云、腾讯云、Cloudflare 等多家服务商
- **下载**：[jeessy2/ddns-go](https://github.com/jeessy2/ddns-go)，下载最新 `ddns-go_X.X.X_linux_arm64.tar.gz`
- **名称**：`ddns-go`
- **端口**：`9876`（Web 配置界面）
- **服务命令**：

```shell
cd ddns-go
chmod +x ./ddns-go
if [ ! -f ddns_go_config.yaml ]; then touch ddns_go_config.yaml; fi
# 若需跳过证书验证添加 -skipVerify 参数
./ddns-go -c ddns_go_config.yaml -dns 223.5.5.5
```


## 文件存储

### Syncthing 文件同步

- **介绍**：开源多端文件实时同步，P2P 直连、无需公网 IP，自带 Web 管理界面 （也可用 Termux 版，见 [Termux 服务](/guide/termux)）
- **下载**：[syncthing/syncthing](https://github.com/syncthing/syncthing)，下载最新 `syncthing-linux-arm64-vX.X.X.tar.gz`
- **名称**：`syncthing`
- **端口**：`8384`（Web 管理界面）
- **服务命令**：

```shell
cd syncthing
chmod +x ./syncthing
./syncthing --home ./
```

### OpenList 网盘服务

- **介绍**：AList 的分支，把多家网盘与本地存储聚合为一个统一文件列表服务（也可用 Termux 版，见 [Termux 服务](/guide/termux)）
- **下载**：[OpenListTeam/OpenList](https://github.com/OpenListTeam/OpenList)，下载最新 `openlist-android-arm64.tar.gz`（Android 专用构建，解压得 `openlist`）
- **名称**：`openlist`
- **端口**：`5244`
- **服务命令**：

```shell
cd openlist
chmod +x ./openlist
./openlist server
```

### gosamba SMB 文件服务

- **介绍**：纯 Go 编写的 SMB2/SMB3 文件服务端，单个静态二进制，支持 NTLMv2 认证、SMB3 加密与 mDNS 发现，可把手机存储共享给 Windows、macOS、iOS 客户端
- **下载**：[ahmetozer/gosamba](https://github.com/ahmetozer/gosamba) 的 Releases，下载 `gosamba-v<版本>-linux-arm64`（单文件，无需解压）
- **名称**：`gosamba`
- **端口**：`445`
- **服务命令**：

```shell
cd gosamba
# 下载所得版本为 v.X.Y.Z 时，把下方文件名中的 1.3.8 换成对应版本号
chmod +x ./gosamba-v1.3.8-linux-arm64
# admin:password 换成你的账户名密码
./gosamba-v1.3.8-linux-arm64 -l :445 -s /storage/emulated/0=public -u admin:password
```

::: warning
**注意**：`-s <路径>=<共享名>` 指定共享目录，可重复添加；`-u <用户>:<密码>` 定义账号。兼容不支持加密的旧客户端加 `--no-encryption`。Windows 访问 `\\<手机IP>\public`，macOS 访问 `smb://<手机IP>/public`。
:::

### rssmb SMB 文件服务

- **介绍**：纯 Rust 编写的 SMB2/3 文件服务端，单静态二进制约 8 MB，无 C 库依赖，支持 AES-128-GCM 加密、NTLMv2 认证、按共享读写权限控制与 SIGHUP 热重载配置
- **下载**：[treeol/rssmb](https://github.com/treeol/rssmb) 的 Releases，下载 `rssmb-v<版本>-aarch64-unknown-linux-musl.tar.gz`，解压取 `rssmb`
- **名称**：`rssmb`
- **端口**：`445`
- **服务命令**：解压后先在目录内复制配置并设权限，再启动服务：

```shell
cd rssmb
cp rssmb.example.toml rssmb.toml
chmod 640 rssmb.toml
chmod +x ./rssmb
./rssmb --config ./rssmb.toml
```

::: details 可使用如下配置覆盖初始 rssmb.toml

```toml
# 监听地址
listen_addr = "0.0.0.0"
# SMB 端口
port = 445
# 消息签名：required 为 Windows 11 24H2 默认要求
signing = "required"
# 加密：兼容不支持加密的旧客户端改为 disabled
encryption = "desired"
# 允许匿名访客登录
guest_access = false
# 健康检查与指标 HTTP 端口
health_port = 8080

# 共享名，public 为示例
[shares.public]
# 共享显示名称
name = "public"
# 共享目录路径
path = "/storage/emulated/0"
# 只读
read_only = false
# 在共享列表中可见
browseable = true
# 允许访客访问
guest_ok = false

# 修改以下为所需的用户名及密码
[[users]]
username = "admin"
password = "password"
```

:::

::: warning
**注意**：改密码可用 `./rssmb hash-password <密码>` 生成 NT 哈希填入 `nt_hash`，替代明文 `password`。兼容不支持加密的旧客户端把 `encryption` 改为 `disabled`。Windows 访问 `\\<手机IP>\public`，macOS 访问 `smb://<手机IP>/public`。
:::


## 媒体管理

### Stash 个人媒体库

- **介绍**：本地媒体内容管理服务器，支持生成缩略图、视频预览、整理、标记与元数据刮削
- **下载**：[stashapp/stash](https://github.com/stashapp/stash)，下载最新 `stash-linux-arm64v8`（无后缀的原始二进制，约 87MB，无需解压）
  - [ffbinaries/ffbinaries-prebuilt](https://github.com/ffbinaries/ffbinaries-prebuilt)，下载`ffmpeg-6.1-linux-arm-64.zip`和`ffprobe-6.1-linux-arm-64.zip` 解压放入stash文件夹
- **名称**：`stash`
- **端口**：`9999`
- **服务命令**：  

```shell
# 若使用资源下载页安装的 ffmpeg 可注释下行，手动下载解压到 stash 文件夹的则保留
export PATH=$PWD
cd stash
chmod +x ./stash-linux-arm64v8 ./ffmpeg ./ffprobe
./stash-linux-arm64v8
```




## 实用工具

### Memos 备忘录

- **介绍**：一个开源、轻量、可自托管的备忘录/碎片化记录工具
- **下载**：[usememos/memos](https://github.com/usememos/memos)，下载最新 `memos_xxx_linux_arm64.tar.gz`
- **名称**：`memos`
- **端口**：`5230`
- **服务命令**：

```shell
cd memos
chmod +x ./memos
# 无 --port 参数时默认8081
./memos --port 5230
```

### Fast Note Sync 笔记同步服务端

- **介绍**：Obsidian 多端实时同步插件 Fast Note Sync 的私有部署服务端，支持历史版本、备份与 REST/MCP 接口
- **下载**：[haierkeys/fast-note-sync-service](https://github.com/haierkeys/fast-note-sync-service)（服务端独立仓库；Obsidian 端装 [haierkeys/obsidian-fast-note-sync](https://github.com/haierkeys/obsidian-fast-note-sync) 的 `fast-note-sync-vX.X.X.zip` 插件，亦可在插件市场安装），下载最新 `fast-note-sync-service-vX.X.X-linux-arm64.tar.gz`
- **名称**：`fast-note-sync-service`
- **端口**：`9000`
- **服务命令**：

```shell
cd fast-note-sync-service
chmod +x ./fast-note-sync-service
./fast-note-sync-service run
```

### Daidai Panel 定时任务面板

- **介绍**：Go + Vue3 的轻量定时任务管理面板呆呆面板，多语言脚本托管、订阅管理、环境变量，兼容青龙
- **下载**：[linzixuanzz/daidai-panel](https://github.com/linzixuanzz/daidai-panel)，下载最新 `daidai-linux-arm64.tar.gz`；解压
  - 使用 termux 环境补齐 python、nodejs 环境
  - nodejs：`pkg update && pkg install nodejs`
  - python 3.12 稳定版本：`pkg update && pkg install tur-repo -y` 再 `pkg update && pkg install python3.12 -y`
- **名称**：`daidai-panel`
- **端口**：`5701`
- **服务命令**：

```shell
# 使用 Termux 所含的python、nodejs 环境
export PATH=/data/data/com.termux/files/usr/bin;
cd daidai-panel
chmod +x ./daidai-panel-arm64
./daidai-panel-arm64
```

### Beszel 轻量监控面板

- **介绍**：极轻量的服务器监控面板（CPU/内存/磁盘/网络），单文件部署，可配 agent 监控多机
- **下载**：[henrygd/beszel](https://github.com/henrygd/beszel)，下载最新 `beszel_X.X.X_linux_arm64.tar.gz`
- **名称**：`beszel`
- **端口**：`8090`
- **服务命令**：

```shell
cd beszel
chmod +x ./beszel
# 若需
./beszel serve
```

### Aria2 Next 下载器

- **介绍**：aria2 的现代化重制版，保留 aria2 的命令行、配置文件、会话与 JSON-RPC 兼容性，底层引擎换成 libcurl / libtorrent 等成熟库，支持 HTTP(S)、SFTP、BitTorrent、ED2K、Metalink、HLS/DASH
- **下载**：[AnInsomniacy/aria2-next](https://github.com/AnInsomniacy/aria2-next)，下载最新 `aria2-next-X.X.X-android-arm64`（Android 7.0+ ARM64 专用，无需解压），重命名为 `aria2-next`
- **名称**：`aria2-next`
- **端口**：`6800`（RPC；无 Web 页，可配 AriaNg 等前端）
- **服务命令**：

```shell
cd aria2-next
chmod +x ./aria2-next
./aria2-next --enable-rpc --rpc-listen-port=6800 --rpc-secret=请替换为你自己的强密钥 --dir=/storage/emulated/0/Download --state-dir=./state
```

::: warning
**注意**：示例密钥**必须**改成自己的强密钥，不要直接照抄。RPC 默认仅监听本机，需要局域网访问时加 `--rpc-listen-all=true`，公网暴露务必配合强密钥。任务状态保存在 `--state-dir` 指定的目录，换目录会丢失未完成任务；下载目录 `--dir` 与状态目录建议固定，避免重启后任务失联。
:::

### OpenTodo 任务管理

- **介绍**：开源、本地优先的任务管理服务端，单 Go 二进制内置 Web 应用，数据存于单个 SQLite 文件，空闲内存约 20 MB
- **下载**：[OpenTodoApp/OpenTodo](https://github.com/OpenTodoApp/OpenTodo) 的 Releases，下载 `opentodo-linux-arm64`（单文件，无需解压）
- **名称**：`opentodo`
- **端口**：`8080`
- **服务命令**：

```shell
cd opentodo
chmod +x ./opentodo-linux-arm64
./opentodo-linux-arm64
```

::: warning
**注意**：首次访问 `http://127.0.0.1:8080` 会创建账号，公网部署请立即完成初始化或设置 `OPENTODO_SETUP_CODE=required`。数据保存在当前目录的 `data/`，换目录会丢失任务。
:::


### Sub-Store 订阅管理

- **介绍**：高级订阅管理工具，支持多来源订阅的合并、过滤、去重、排序与格式转换（Clash / Surge / Loon 等），自带 Web 管理界面，数据本地保存
- **下载**：
  - bun 下载：使用资源下载的「运行环境」页中下载，或从 [oven-sh/bun](https://github.com/oven-sh/bun) 手动下载解压至同一目录
  - 自动下载：取消 `sh upgrade.sh` 行注释执行一次下载更新
  - 手动下载：[sub-store-org/Sub-Store](https://github.com/sub-store-org/Sub-Store) 下载 `sub-store.bundle.js`；前端从 [sub-store-org/Sub-Store-Front-End](https://github.com/sub-store-org/Sub-Store-Front-End) 下载 `dist.zip` 解压为 `frontend`；两者放入同一 `sub-store` 目录，或在资源下载页下载解压
- **名称**：`sub-store`
- **端口**：`3001`（Web 前端；后端 API 默认 3000）
- **服务命令**：

```shell
cd sub-store
# 更新用法：sh upgrade.sh [proxy]
# 需要更新就取消注释下一行
# sh upgrade.sh

export SUB_STORE_DATA_BASE_PATH="$PWD"
export SUB_STORE_FRONTEND_PATH="$SUB_STORE_DATA_BASE_PATH/frontend"

# 若需局域网访问，将下面的 127.0.0.1 改为 0.0.0.0
export SUB_STORE_BACKEND_API_HOST="127.0.0.1"
export SUB_STORE_BACKEND_API_PORT="3000"
export SUB_STORE_FRONTEND_HOST="$SUB_STORE_BACKEND_API_HOST"
export SUB_STORE_FRONTEND_PORT="3001"

export SUB_STORE_PUSH_SERVICE=""
# 若未安装前端使用官方界面亦可清空保持默认或者 "*" 解决无法访问问题
export SUB_STORE_CORS_ALLOWED_ORIGINS="https://sub-store.vercel.app,http://127.0.0.1:3001"
export SUB_STORE_FRONTEND_BACKEND_PATH="/"
# 使用资源页下载或手动下载解压同一目录下
bun sub-store.bundle.js
```

::: details upgrade.sh 放同文件夹下，点击查看完整脚本代码
```shell
#!/system/bin/sh
set -eu

USE_PROXY=0
case "${1:-}" in
  proxy) USE_PROXY=1 ;;
  ""|upgrade) ;;
  *) echo "用法: sh upgrade.sh [proxy]"; exit 1 ;;
esac

if [ "$USE_PROXY" = 1 ]; then
  PREFIX="https://v6.gh-proxy.org/"
else
  PREFIX=""
fi

BACKEND_URL="${PREFIX}https://github.com/sub-store-org/Sub-Store/releases/latest/download/sub-store.bundle.js"
FRONTEND_URL="${PREFIX}https://github.com/sub-store-org/Sub-Store-Front-End/releases/latest/download/dist.zip"

cd "$(dirname "$0")" || exit 1

command -v curl >/dev/null 2>&1 || { echo "缺少 curl"; exit 1; }
command -v unzip >/dev/null 2>&1 || { echo "缺少 unzip"; exit 1; }

echo "[1/2] 下载后端..."
curl -fL --retry 3 --connect-timeout 15 -o sub-store.bundle.js.tmp "$BACKEND_URL"
[ -s sub-store.bundle.js.tmp ] || { echo "后端下载为空"; rm -f sub-store.bundle.js.tmp; exit 1; }
mv -f sub-store.bundle.js.tmp sub-store.bundle.js

echo "[2/2] 下载并更新前端..."
rm -rf frontend_tmp dist.zip
curl -fL --retry 3 --connect-timeout 15 -o dist.zip "$FRONTEND_URL"
unzip -q -o dist.zip -d frontend_tmp
[ -f frontend_tmp/dist/index.html ] || { echo "前端压缩包结构异常"; rm -rf frontend_tmp dist.zip; exit 1; }

rm -rf frontend
mv frontend_tmp/dist frontend
rm -rf frontend_tmp dist.zip
```
:::

## 敬请期待
