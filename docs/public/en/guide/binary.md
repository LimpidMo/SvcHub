# Binary Service

::: danger Disclaimer
Most binary service files on this page come from GitHub repositories or other trusted sources. These configurations are reference material. Check the safety of the files and configurations before use. You are responsible for the results.
:::

## General conventions

- **Configuration**
  - Import path: WebUI, then Service Config, then Add Service, then the Import button at the bottom, then paste the config.
  - Service commands run in the working directory `/data/media/0/Server`, which is the external storage folder `/storage/emulated/0/Server`. Use a relative `cd` path into the service folder. Do not rely on absolute paths.
  - After downloading, extract the files into `/storage/emulated/0/Server/xxx`. Create `xxx` yourself, usually with the service name. You can set the binary's permission to `755` in a file manager under `/data/media/0/Server/xxx`. If you do, drop `chmod +x ./binary` from the service command.
  - Flags like `--port` or `--data` do not work for every service. Check the project's own documentation.
  - The port field is only a label. The service's own configuration decides the listening port. Not every port serves a web page.
- **Additional notes**
  - Some services need DNS resolution. Mount the DNS resolver config during SvcHub installation as needed. Binary services use the system CA certificates by default. If a service still fails certificate checks, install Termux's CA bundle as a fallback with `pkg update && pkg install ca-certificates -y` and prepend `export SSL_CERT_FILE=/data/data/com.termux/files/usr/etc/tls/cert.pem` to the service command. You can also obtain a trusted certificate yourself.
  - Service configurations change between versions, so these examples can become outdated or incompatible. Trust the live project documentation. This page covers basic configurations only.
- Download files from the corresponding repository's Releases.
- If you find a service useful, star its repository to support its releases.


## AI Tools

### Magpie local AI gateway

- **About**: a local AI gateway for centrally managing and seamlessly switching the underlying models of various AI agents, with plugin and auto check-in support.
- **Download**: [yetone/magpie](https://github.com/yetone/magpie). Get the latest `magpie-cli-android-arm64`. No extraction needed.
  - The plugin service requires bun: install it from the Runtime tab of the resource downloads page, or download the latest `bun-linux-aarch64.zip` from [oven-sh/bun](https://github.com/oven-sh/bun) and put the extracted `bun` in the magpie folder
- **Name**: `magpie`
- **Port**: `3430`
- **Service command**:

```shell
# uses bun installed from the Runtime tab of the resource downloads page (under the service directory bin) by default
export MAGPIE_BUN="$PWD/bin/bun"
# if you manually downloaded bun into the magpie folder, comment out the line above and uncomment the line below
#export MAGPIE_BUN="$PWD/magpie/bun"
cd magpie
chmod +x ./magpie-cli-android-arm64
# set environment variables (write the config into the current folder)
export HOME=$PWD
export XDG_CONFIG_HOME=$PWD/.config
export XDG_DATA_HOME=$PWD/.local/share
export XDG_CACHE_HOME=$PWD/.cache
# if this variable is unset, the program generates a key; check the run log to find it
export MAGPIE_WEB_KEY="your-16-char-web-login-password"
# uncomment when using a manually downloaded bun
#chmod +x ./bun
# for LAN use add --lan and configure the certificate yourself
./magpie-cli-android-arm64 web --no-open
```

### moepie local AI gateway

- **About**: a maintained fork of [yetone/magpie](https://github.com/yetone/magpie). It removes built-in sponsor promotions, uses Cat-Pie branding, adds a portable data directory, and stays compatible with magpie plugins.
- **Download**: get `moepie-cli-android-arm64` from the Releases of [lingqiqi5211/moepie](https://github.com/lingqiqi5211/moepie). No extraction needed.
  - Plugins run on Bun. Install it from the Runtime tab of the resource downloads page.
- **Name**: `moepie`
- **Port**: `3430`
- **Service command**:

```shell
# uses bun installed from the Runtime tab of the resource downloads page (under the service directory bin)
export MAGPIE_BUN="$PWD/bin/bun"
cd moepie
chmod +x ./moepie-cli-android-arm64
# set environment variables (write the config into the current folder)
export HOME=$PWD
export XDG_CONFIG_HOME=$PWD/.config
export XDG_DATA_HOME=$PWD/.local/share
export XDG_CACHE_HOME=$PWD/.cache
# if this variable is unset, the program generates a key; check the run log to find it
export MAGPIE_WEB_KEY="your-16-char-web-login-password"
# for LAN use add --lan and configure the certificate yourself
./moepie-cli-android-arm64 web --no-open
```

### WorkBuddy2API account gateway

- **About**: wraps the AI service behind WorkBuddy accounts into an OpenAI-compatible multi-account API gateway, with a built-in web panel
- **Download**: [misakano7545/workbuddy2api-panel](https://github.com/misakano7545/workbuddy2api-panel). Get the latest `wb2api-panel-X.X.X-linux-arm64.tar.gz`, which contains the `wb2api` binary and `config.example.json`.
- **Name**: `wb2api`
- **Port**: `7863`
- **Service command**:

```shell
cd wb2api
chmod +x ./wb2api
./wb2api
```

::: warning
**Note**: WorkBuddy2API is a reverse proxy for an unofficial client. The account may be risk-controlled or banned. Evaluate the risk before use. The first launch generates `config.json` in the same folder with a random `api_key`, also shown in the log. The service needs DNS. Choose to mount the DNS resolver config during SvcHub installation.
:::


## Network Tools

### Mihomo proxy core

- **About**: the Clash Meta core with multi-protocol proxying and rule-based routing, driven by config files
- **Download**: [MetaCubeX/mihomo](https://github.com/MetaCubeX/mihomo). Get the latest `mihomo-android-arm64-v8-vX.X.X.gz`, extract it and rename the file to `mihomo`. `mihomo-linux-arm64-vX.X.X.gz` also works.
- **Name**: `mihomo`
- **Port**: `9090` (external controller; the proxy port follows `mixed-port` in `config.yaml`)
- **Service command**:

```shell
cd mihomo
chmod +x ./mihomo
# use the current directory as mihomo's working dir, auto-discovering config.yaml, cache, etc.
./mihomo -d ./ 
# alternatively use -f to specify a config file
# mihomo -f config.yaml
```

### Sing-box proxy core

- **About**: a high-performance universal proxy core supporting multiple protocols and rule-based routing, driven by config files
- **Download**: [SagerNet/sing-box](https://github.com/SagerNet/sing-box). Get the latest `sing-box-X.X.X-android-arm64.tar.gz`.
- **Name**: `sing-box`
- **Port**: `9090` (as configured for the dashboard)
- **Service command**:

```shell
cd sing-box
chmod +x ./sing-box
# put your config at config.json in the current folder; validate it first if you like
# ./sing-box check -c config.json
./sing-box run -c config.json
```

### EasyTier mesh network

- **About**: a decentralized mesh networking core with P2P hole punching, multi-protocol and public relay node support
- **Download**: [EasyTier/EasyTier](https://github.com/EasyTier/EasyTier). Get the latest `easytier-linux-aarch64-vX.X.X.zip`. It contains the `easytier-core` core and the `easytier-cli` admin tool.
- **Name**: `easytier`
- **Port**: `11010` (TCP/UDP listener, no web page; the port is only a label and can be left empty)
- **Service command**:

Start command:

```shell
cd easytier
chmod +x ./easytier-core
# generate a config at https://gen.qtet.cn/ , or save the defaults the program generates
./easytier-core -c config.toml && sh easytier-core.sh route
```

End command:

```shell
sh easytier-core.sh clear
```

If the remote device enables subnet proxy, fill the `EXTRA_ROUTES` field in the script.

::: details Put easytier-core.sh in the same folder. Click to view the full script.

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

### Cloudflared tunnel

- **About**: the Cloudflare Tunnel client. It exposes a local service port to the internet without a public IP.
- **Download**: get `cloudflared-linux-arm64` from the Releases of [cloudflare/cloudflared](https://github.com/cloudflare/cloudflared). No extraction needed.
- **Name**: `cloudflared`
- **Port**: leave empty
- **Service command**:

```shell
cd cloudflared
chmod +x ./cloudflared-linux-arm64
# create a text file token.txt inside the cloudflared folder and paste your token into it
./cloudflared-linux-arm64 tunnel run --protocol http2 --token-file ./token.txt
```

### DDNS-Go dynamic DNS

- **About**: automatically updates dynamic public IP changes into DNS records, supporting Alibaba Cloud, Tencent Cloud, Cloudflare and more
- **Download**: [jeessy2/ddns-go](https://github.com/jeessy2/ddns-go). Get the latest `ddns-go_X.X.X_linux_arm64.tar.gz`.
- **Name**: `ddns-go`
- **Port**: `9876` (web configuration UI)
- **Service command**:

```shell
cd ddns-go
chmod +x ./ddns-go
if [ ! -f ddns_go_config.yaml ]; then touch ddns_go_config.yaml; fi
# add -skipVerify to skip certificate verification
./ddns-go -c ddns_go_config.yaml -dns 223.5.5.5
```


## File Storage

### Syncthing file sync

- **About**: open-source multi-device file sync over P2P with no public IP and a built-in web UI. A Termux version is also available in [Termux Service](/en/guide/termux).
- **Download**: [syncthing/syncthing](https://github.com/syncthing/syncthing). Get the latest `syncthing-linux-arm64-vX.X.X.tar.gz`.
- **Name**: `syncthing`
- **Port**: `8384` (web management UI)
- **Service command**:

```shell
cd syncthing
chmod +x ./syncthing
./syncthing --home ./
```

### OpenList file listing service

- **About**: a fork of AList that aggregates cloud drives and local storage into one file listing service. A Termux version is also available in [Termux Service](/en/guide/termux).
- **Download**: [OpenListTeam/OpenList](https://github.com/OpenListTeam/OpenList). Get the latest `openlist-android-arm64.tar.gz`, an Android build. Extract it to get `openlist`.
- **Name**: `openlist`
- **Port**: `5244`
- **Service command**:

```shell
cd openlist
chmod +x ./openlist
./openlist server
```

### gosamba SMB file server

- **About**: an SMB2/SMB3 file server written in pure Go. One static binary supports NTLMv2 authentication, SMB3 encryption and mDNS discovery. Share phone storage with Windows, macOS and iOS clients.
- **Download**: get `gosamba-v<version>-linux-arm64` from the Releases of [ahmetozer/gosamba](https://github.com/ahmetozer/gosamba). It is a single file, no extraction needed.
- **Name**: `gosamba`
- **Port**: `445`
- **Service command**:

```shell
cd gosamba
# If the downloaded version is v.X.Y.Z, replace 1.3.8 in the filenames below with that version
chmod +x ./gosamba-v1.3.8-linux-arm64
# Replace admin:password with your own username and password
./gosamba-v1.3.8-linux-arm64 -l :445 -s /storage/emulated/0=public -u admin:password
```

::: warning
**Note**: `-s <path>=<share-name>` sets a share folder and can be repeated. `-u <user>:<password>` defines an account. Add `--no-encryption` for older clients that do not handle encryption. On Windows, open `\\<phone-ip>\public`. On macOS, open `smb://<phone-ip>/public`.
:::

### rssmb SMB file server

- **About**: an SMB2/3 file server written in pure Rust. One static binary of about 8 MB with no C library dependencies, AES-128-GCM encryption, NTLMv2 authentication, per-share read/write access lists and SIGHUP config reload.
- **Download**: get `rssmb-v<version>-aarch64-unknown-linux-musl.tar.gz` from the Releases of [treeol/rssmb](https://github.com/treeol/rssmb) and extract `rssmb`.
- **Name**: `rssmb`
- **Port**: `445`
- **Service command**: after extracting, copy the sample config and set its permissions before starting the server:

```shell
cd rssmb
cp rssmb.example.toml rssmb.toml
chmod 640 rssmb.toml
chmod +x ./rssmb
./rssmb --config ./rssmb.toml
```

::: details You can overwrite the initial rssmb.toml with the configuration below

```toml
# Bind address
listen_addr = "0.0.0.0"
# SMB port
port = 445
# Message signing. Windows 11 24H2 requires "required" by default.
signing = "required"
# Encryption. Set to "disabled" for older clients that do not handle encryption.
encryption = "desired"
# Allow anonymous guest logons
guest_access = false
# HTTP port for health checks and metrics
health_port = 8080

# Share name. "public" is an example.
[shares.public]
# Share display name
name = "public"
# Shared directory path
path = "/storage/emulated/0"
# Read-only
read_only = false
# Show in the share list
browseable = true
# Allow guest access
guest_ok = false

# Replace the values below with your own username and password
[[users]]
username = "admin"
password = "password"
```

:::

::: warning
**Note**: run `./rssmb hash-password <password>` to generate an NT hash and put it in `nt_hash` instead of plaintext `password`. Set `encryption = "disabled"` for older clients that do not handle encryption. On Windows, open `\\<phone-ip>\public`. On macOS, open `smb://<phone-ip>/public`.
:::


## Media Management

### Stash personal media library

- **About**: a local media content management server with thumbnail generation, video preview, organization, tagging and metadata scraping
- **Download**: [stashapp/stash](https://github.com/stashapp/stash). Get the latest `stash-linux-arm64v8`, a raw binary of about 87 MB. No extraction needed.
  - [ffbinaries/ffbinaries-prebuilt](https://github.com/ffbinaries/ffbinaries-prebuilt). Download `ffmpeg-6.1-linux-arm-64.zip` and `ffprobe-6.1-linux-arm-64.zip`, then extract them into the stash folder.
- **Name**: `stash`
- **Port**: `9999`
- **Service command**:

```shell
# comment out the next line when using ffmpeg installed from the resource downloads page; keep it for manually extracted ffmpeg
export PATH=$PWD
cd stash
chmod +x ./stash-linux-arm64v8 ./ffmpeg ./ffprobe
./stash-linux-arm64v8
```


## Utilities

### Memos notes app

- **About**: an open-source, lightweight, self-hostable notes / memo tool
- **Download**: [usememos/memos](https://github.com/usememos/memos). Get the latest `memos_xxx_linux_arm64.tar.gz`.
- **Name**: `memos`
- **Port**: `5230`
- **Service command**:

```shell
cd memos
chmod +x ./memos
# defaults to 8081 without --port
./memos --port 5230
```

### Fast Note Sync sync server

- **About**: the self-hosted server for the Obsidian multi-device realtime sync plugin Fast Note Sync, with history, backups and REST/MCP APIs
- **Download**: [haierkeys/fast-note-sync-service](https://github.com/haierkeys/fast-note-sync-service) (a separate server repository; on the Obsidian side install the `fast-note-sync-vX.X.X.zip` plugin from [haierkeys/obsidian-fast-note-sync](https://github.com/haierkeys/obsidian-fast-note-sync), also available in the plugin marketplace). Get the latest `fast-note-sync-service-vX.X.X-linux-arm64.tar.gz`.
- **Name**: `fast-note-sync-service`
- **Port**: `9000`
- **Service command**:

```shell
cd fast-note-sync-service
chmod +x ./fast-note-sync-service
./fast-note-sync-service run
```

### Daidai Panel scheduled-task panel

- **About**: Daidai Panel, a lightweight scheduled-task panel built on Go and Vue3. It hosts multi-language scripts, subscriptions and environment variables, and is compatible with Qinglong.
- **Download**: [linzixuanzz/daidai-panel](https://github.com/linzixuanzz/daidai-panel). Get the latest `daidai-linux-arm64.tar.gz` and extract it.
  - Use the Termux environment to supply python and nodejs
  - nodejs: `pkg update && pkg install nodejs`
  - python 3.12 stable: `pkg update && pkg install tur-repo -y` then `pkg update && pkg install python3.12 -y`
- **Name**: `daidai-panel`
- **Port**: `5701`
- **Service command**:

```shell
# use the python / nodejs provided by Termux
export PATH=/data/data/com.termux/files/usr/bin;
cd daidai-panel
chmod +x ./daidai-panel-arm64
./daidai-panel-arm64
```

### Beszel lightweight monitoring

- **About**: an extremely lightweight server monitoring panel (CPU / memory / disk / network), single-file deployment, with agents for multi-machine monitoring
- **Download**: [henrygd/beszel](https://github.com/henrygd/beszel). Get the latest `beszel_X.X.X_linux_arm64.tar.gz`.
- **Name**: `beszel`
- **Port**: `8090`
- **Service command**:

```shell
cd beszel
chmod +x ./beszel
# if needed
./beszel serve
```

### Aria2 Next downloader

- **About**: a modern rebuild of aria2 that keeps aria2's command line, config files, session files and JSON-RPC compatibility while replacing the engine with mature libraries (libcurl / libtorrent and more); supports HTTP(S), SFTP, BitTorrent, ED2K, Metalink and HLS/DASH
- **Download**: [AnInsomniacy/aria2-next](https://github.com/AnInsomniacy/aria2-next). Get the latest `aria2-next-X.X.X-android-arm64`, an Android 7.0+ ARM64 build. No extraction needed. Rename it to `aria2-next`.
- **Name**: `aria2-next`
- **Port**: `6800` for RPC. It has no web page, so pair it with a frontend such as AriaNg.
- **Service command**:

```shell
cd aria2-next
chmod +x ./aria2-next
./aria2-next --enable-rpc --rpc-listen-port=6800 --rpc-secret=replace-with-your-own-strong-secret --dir=/storage/emulated/0/Download --state-dir=./state
```

::: warning
**Note**: replace the sample secret with your own strong secret. Do not copy it as-is. RPC listens on localhost only by default. Add `--rpc-listen-all=true` for LAN access, and always pair public exposure with a strong secret. The `--state-dir` folder holds task state. Switching folders loses unfinished tasks. Keep `--dir` and the state folder fixed so tasks survive restarts.
:::

### OpenTodo task manager

- **About**: an open-source, local-first task manager. One Go binary serves the web app, and one SQLite file holds the data. Idle memory use is about 20 MB.
- **Download**: get `opentodo-linux-arm64` from the Releases of [OpenTodoApp/OpenTodo](https://github.com/OpenTodoApp/OpenTodo). It is a single file, no extraction needed.
- **Name**: `opentodo`
- **Port**: `8080`
- **Service command**:

```shell
cd opentodo
chmod +x ./opentodo-linux-arm64
./opentodo-linux-arm64
```

::: warning
**Note**: the first visit to `http://127.0.0.1:8080` creates an account. On a public deployment, finish setup immediately or set `OPENTODO_SETUP_CODE=required`. Data lives in the `data/` folder under the working directory. Moving to another folder loses tasks.
:::

### Sub-Store subscription manager

- **About**: a subscription manager that merges, filters, deduplicates, sorts and converts subscriptions from multiple sources (Clash, Surge, Loon, etc.). It has a built-in web UI and stores data locally.
- **Download**:
  - bun: download from the Runtime tab of the resource downloads page, or manually download from [oven-sh/bun](https://github.com/oven-sh/bun) and extract into the same folder
  - Automatic: uncomment the `sh upgrade.sh` line and run once to download and update.
  - Manual: get `sub-store.bundle.js` from [sub-store-org/Sub-Store](https://github.com/sub-store-org/Sub-Store), and the frontend `dist.zip` from [sub-store-org/Sub-Store-Front-End](https://github.com/sub-store-org/Sub-Store-Front-End), extract it as `frontend`. Put both in the same `sub-store` folder, or download and extract from the resource downloads page.
- **Name**: `sub-store`
- **Port**: `3001` (web frontend; backend API defaults to 3000)
- **Service command**:

```shell
cd sub-store
# update usage: sh upgrade.sh [proxy]
# uncomment the next line to update
# sh upgrade.sh

export SUB_STORE_DATA_BASE_PATH="$PWD"
export SUB_STORE_FRONTEND_PATH="$SUB_STORE_DATA_BASE_PATH/frontend"

# for LAN access, change 127.0.0.1 below to 0.0.0.0
export SUB_STORE_BACKEND_API_HOST="127.0.0.1"
export SUB_STORE_BACKEND_API_PORT="3000"
export SUB_STORE_FRONTEND_HOST="$SUB_STORE_BACKEND_API_HOST"
export SUB_STORE_FRONTEND_PORT="3001"

export SUB_STORE_PUSH_SERVICE=""
# if the frontend is not installed, the official UI also works; clear this to keep the default or use "*" to fix access issues
export SUB_STORE_CORS_ALLOWED_ORIGINS="https://sub-store.vercel.app,http://127.0.0.1:3001"
export SUB_STORE_FRONTEND_BACKEND_PATH="/"
# download from the resource page or extract a manual download into the same folder
bun sub-store.bundle.js
```

::: details Put upgrade.sh in the same folder. Click to view the full script.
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

## Coming soon
