#!/bin/sh
# lib 纯函数单测：在临时 MODDIR 中 source lib.sh，不碰仓库 config/。
# 用法：sh tools/test-lib.sh

ROOT=$(cd "$(dirname "$0")/.." && pwd)
# MSYS 下 TMPDIR 常为空而 TMP 是 Windows 路径
TMP=$(mktemp -d "${TMPDIR:-${TMP:-/tmp}}/svchub-lib.XXXXXX") || exit 1
trap 'rm -rf "$TMP"' EXIT INT TERM

mkdir -p "$TMP/config" "$TMP/files/home" "$TMP/files/usr"
cp "$ROOT/lib.sh" "$TMP/lib.sh"
cp "$ROOT/updater.sh" "$TMP/updater.sh"
cp "$ROOT/supervisor.sh" "$TMP/supervisor.sh"
cp -R "$ROOT/lib" "$TMP/lib"
MODDIR="$TMP"
SVCHUB_MOCK=1
SVCHUB_TERMUX_HOME="$TMP/files/home"
export MODDIR SVCHUB_MOCK SVCHUB_TERMUX_HOME
. "$TMP/lib.sh" || { echo "FAIL source lib.sh"; exit 1; }
# updater 支持库模式加载，只取得更新策略函数供单测调用
SVCHUB_UPDATER_LIB=1 . "$TMP/updater.sh" || { echo "FAIL source updater.sh"; exit 1; }

PASS=0
FAIL=0

check() { # name expected actual
	if [ "$2" = "$3" ]; then
		PASS=$((PASS + 1))
	else
		FAIL=$((FAIL + 1))
		printf 'FAIL %s\n  expected: %s\n  actual:   %s\n' "$1" "$2" "$3"
	fi
}

check_true() { # name command...
	local name=$1
	shift
	if "$@" >/dev/null 2>&1; then
		PASS=$((PASS + 1))
	else
		FAIL=$((FAIL + 1))
		printf 'FAIL %s (expected success)\n' "$name"
	fi
}

check_false() { # name command...
	local name=$1
	shift
	if "$@" >/dev/null 2>&1; then
		FAIL=$((FAIL + 1))
		printf 'FAIL %s (expected failure)\n' "$name"
	else
		PASS=$((PASS + 1))
	fi
}

# ---------- 关键回归：多行值不能被“键名行”截断 ----------
BOOT_COMMANDS=$(printf 'echo hi\nwifi_service_enabled=1\necho bye')
write_settings || check "write_settings rc" 0 1
load_settings
check "multiline value not truncated" "$BOOT_COMMANDS" "$(setting_var_get boot_commands)"
check "next key not shifted" "" "$(setting_var_get wifi_service_enabled)"

# ---------- 字符串编解码 ----------
v=$(printf 'a\\b"c\td\re')
check "enc_js escape" 'a\\b\"c\td\re' "$(printf '%s' "$v" | enc_js)"
check "enc_js roundtrip" "$v" "$(printf '%s' "$v" | enc_js | dec_js)"
ml=$(printf 'line1\nline2')
check "enc_js multiline" 'line1\nline2' "$(printf '%s' "$ml" | enc_js)"
check "dec_js multiline" "$ml" "$(printf '%s' "$ml" | enc_js | dec_js)"
rows=$(printf 'k1=a\\nb\nk2=plain')
# dec_js_rows 用 NUL 分隔，转成 | 后按字节比较
out=$(printf '%s\n' "$rows" | dec_js_rows | tr '\0' '|')
check "dec_js_rows bytes" 'k1|a
b|k2|plain|' "$out"

# ---------- 定时窗 ----------
check_true "sched cross-midnight inside" sched_in_window 23:00 07:00 23:30
check_true "sched cross-midnight late" sched_in_window 23:00 07:00 06:59
check_false "sched cross-midnight edge out" sched_in_window 23:00 07:00 07:00
check_false "sched cross-midnight noon out" sched_in_window 23:00 07:00 12:00
check_true "sched same-day inside" sched_in_window 08:00 17:00 12:00
check_false "sched same-day edge out" sched_in_window 08:00 17:00 17:00
check_false "sched stop==start" sched_in_window 08:00 08:00 08:00
check_false "sched invalid time" sched_in_window 24:00 17:00 12:00
check_true "sched full-day start" sched_in_window 00:00 23:59 00:00
check_false "sched full-day end" sched_in_window 00:00 23:59 23:59

# ---------- 名称与集合 ----------
check_true "valid_name ok" valid_name 'svc_a-1.2'
check_false "valid_name empty" valid_name ''
check_false "valid_name space" valid_name 'a b'
check_false "valid_name pipe" valid_name 'a|b'
check_false "valid_name chinese" valid_name '服务'
names=$(printf 'alpha\nbeta\ngamma')
check_true "name_in_set hit" name_in_set beta "$names"
check_false "name_in_set miss" name_in_set delta "$names"
check_false "name_in_set empty" name_in_set '' "$names"
check_true "word_in_set hit" word_in_set beta 'alpha beta gamma'
check_false "word_in_set miss" word_in_set bet 'alpha beta gamma'
check_true "is_int ok" is_int 123
check_false "is_int empty" is_int ''
check_false "is_int sign" is_int -1

# ---------- Wi-Fi SSID 匹配 ----------
check_true "ssid empty list allows any" wifi_ssid_match Home ''
check_false "ssid empty current fails" wifi_ssid_match '' 'Home'
check_true "ssid exact" wifi_ssid_match 'Home' 'Home'
check_true "ssid padded line" wifi_ssid_match 'Home' '  Home  '
check_false "ssid pipe line ignored" wifi_ssid_match 'Home' 'Home|Work'
check_true "ssid unicode" wifi_ssid_match '我家🏠' 'Office
我家🏠'

# ---------- 高危命令 ----------
check "danger rm -rf /" "rm -rf /" "$(dangerous_line 'rm -rf /')"
check "danger rm -rf /*" "rm -rf /*" "$(dangerous_line 'rm -rf /*')"
check "danger mkfs" "mkfs.ext4 /dev/block/x" "$(dangerous_line 'mkfs.ext4 /dev/block/x')"
check "danger block dev" "dd of=/dev/block/sda" "$(dangerous_line 'dd of=/dev/block/sda')"
check "danger fork bomb" ":(){ :|:& };" "$(dangerous_line ':(){ :|:& };')"
check "safe partial rm" "" "$(dangerous_line 'rm -rf /data/local/tmp/x')"
check "safe echo text" "" "$(dangerous_line 'echo ":() { :; }"')"

# ---------- Token / 密码 ----------
tok=$(webui_gen_token)
check "token length" 64 "${#tok}"
hash=$(printf '%s' secret | webui_hash_password salt123)
check_true "password check ok" webui_check_password secret "$hash"
check_false "password check bad" webui_check_password wrong "$hash"
case "$hash" in
salt123\$*) check "password hash format" ok ok ;;
*) check "password hash format" 'salt$hex' "$hash" ;;
esac

# ---------- 会话失效（重启只清密码会话） ----------
now=$(date +%s)
printf '%s' "$((now + 3600))" > "$WEBUI_SESS_DIR/sess_alive"
printf '%s' "$((now + 3600))" > "$WEBUI_SESS_DIR/tsess_alive"
printf '%s' "$((now - 10))" > "$WEBUI_SESS_DIR/sess_dead"
webui_expire_password_sessions
check_false "expire removes valid password session" test -f "$WEBUI_SESS_DIR/sess_alive"
check_true "expire keeps token session" test -f "$WEBUI_SESS_DIR/tsess_alive"
check_true "expire keeps expired file for lazy cleanup" test -f "$WEBUI_SESS_DIR/sess_dead"
rm -f "$WEBUI_SESS_DIR"/sess_* "$WEBUI_SESS_DIR"/tsess_*

# ---------- JSON 助手 ----------
check "json_ok" '{"success":true}' "$(json_ok)"
check "json_fail escape" '{"success":false,"error":"a\"b\\c"}' "$(json_fail 'a"b\c')"

# ---------- i18n：中文恒等 + 占位符 + 英文查表 ----------
UI_LANG=zh
check "ui zh patrol" '巡检完成' "$(ui_msg '巡检完成')"
check "ui zh format" '巡检开始 interval=60s' "$(ui_msg '巡检开始 interval=%ss' 60)"
check "ui zh percent safe" '100% 完成' "$(ui_msg '100% 完成')"
check "ui zh skip detail" '    跳过 demo (熄屏非白名单)' "$(ui_msg '    跳过 %s (%s)' demo '熄屏非白名单')"
UI_LANG=en
check "ui en patrol" 'Patrol complete' "$(ui_msg '巡检完成')"
check "ui en format" 'Patrol start interval=60s' "$(ui_msg '巡检开始 interval=%ss' 60)"
check "ui en fallback" '未翻译的文案' "$(ui_msg '未翻译的文案')"
UI_LANG=zh

# ---------- 设置项 schema 往返 ----------
SLEEP_INTERVAL=25
SERVER_DIR='/data/media/0/Server'
BOOT_COMMANDS=$(printf 'echo "a b"\nprintf "%%s\\n" x')
WIFI_SERVICE_ENABLED=0
WIFI_SERVICE_NAMES=''
WIFI_SERVICE_NAMES_OFF=''
WIFI_SSIDS=''
SCHEDULE_ENABLED=0
SCHEDULE_STOP=''
SCHEDULE_START=''
SCREEN_SERVICE_ENABLED=0
SCREEN_SERVICE_NAMES=''
SCREEN_RESUME_NAMES=''
TERMUX_ROOT_NAMES=''
PATROL_ENABLED=1
WAKE_LOCK_ENABLED=0
UI_LANG=zh
WEBUI_ENABLED=1
WEBUI_PASSWORD_HASH=''
WEBUI_PASSWORD_DEFAULT=0
WEBUI_TOKEN=''
write_settings || check "settings write_settings rc" 0 1
raw_boot=$(grep '^boot_commands=' "$SETTING_FILE")
case "$raw_boot" in
*'\n'*) check "setting.conf escaped newline" yes yes ;;
*) check "setting.conf escaped newline" yes "$raw_boot" ;;
esac
lines=$(grep -c '^[a-z_]*=' "$SETTING_FILE")
check "setting.conf key count" 23 "$lines"
load_settings
check "settings boot roundtrip" "$BOOT_COMMANDS" "$(setting_var_get boot_commands)"
check "settings interval roundtrip" 25 "$(setting_var_get sleep_interval)"
check "setting_file_get" 25 "$(setting_file_get sleep_interval)"
check "settings language" zh "$(setting_var_get language)"
check "public key count" 20 "$(printf '%s\n' "$SETTING_PUBLIC_KEYS" | wc -w | tr -d ' ')"
check_true "public has webui_enabled" word_in_set webui_enabled "$SETTING_PUBLIC_KEYS"
check_true "public has update_proxy_prefix" word_in_set update_proxy_prefix "$SETTING_PUBLIC_KEYS"
check_true "public has update_check_interval" word_in_set update_check_interval "$SETTING_PUBLIC_KEYS"
check_false "public hides password hash" word_in_set webui_password_hash "$SETTING_PUBLIC_KEYS"
check_false "public hides token" word_in_set webui_token "$SETTING_PUBLIC_KEYS"
check_false "public hides default flag" word_in_set webui_password_default "$SETTING_PUBLIC_KEYS"
check_false "setting_var_load unknown" setting_var_load nope_key
check_false "setting_var_get unknown" setting_var_get nope_key

# ---------- 版本比较 ver_cmp ----------
check "ver_cmp newer" 1 "$(ver_cmp v0.31.0 v0.30.9)"
check "ver_cmp older" -1 "$(ver_cmp v0.30.9 v0.31.0)"
check "ver_cmp equal" 0 "$(ver_cmp v0.31.0 v0.31.0)"
check "ver_cmp no-v prefix" 0 "$(ver_cmp 1.0 1.0.0)"
check "ver_cmp patch" 1 "$(ver_cmp 1.0.1 1.0)"
check "ver_cmp prerelease lower" -1 "$(ver_cmp v1.0.0-beta v1.0.0)"
check "ver_cmp release higher" 1 "$(ver_cmp v1.0.0 v1.0.0-beta)"
check "ver_cmp prerelease order" -1 "$(ver_cmp v1.0.0-alpha v1.0.0-beta)"
# v 前缀两侧混用必须一致对待（本地 0.29.0 vs 远端 v0.31.0 是真实场景）
check "ver_cmp v-prefixed newer" 1 "$(ver_cmp v0.31.0 0.29.0)"
check "ver_cmp local no-v newer" 1 "$(ver_cmp 0.31.0 v0.29.0)"
check "ver_cmp v vs no-v equal" 0 "$(ver_cmp v0.31.0 0.31.0)"
check "ver_cmp no-v vs v equal" 0 "$(ver_cmp 0.31.0 v0.31.0)"
# git hash 后缀是构建元数据，与正式版等价（2.6.4-8428a89d 不比 v2.6.4 旧）
check "ver_cmp hash suffix equal" 0 "$(ver_cmp v2.6.4 2.6.4-8428a89d)"
check "ver_cmp hash vs newer minor" 1 "$(ver_cmp v2.7.0 2.6.4-8428a89d)"
# 预发布点分逐段比：数字标识按数值（字符串比较会误判 beta.9 > beta.10）
check "ver_cmp prerelease dotted numeric" 1 "$(ver_cmp v1.0.0-beta.10 v1.0.0-beta.9)"
check "ver_cmp prerelease dotted numeric rev" -1 "$(ver_cmp v1.0.0-beta.9 v1.0.0-beta.10)"
check "ver_cmp prerelease shorter older" -1 "$(ver_cmp v1.0.0-beta v1.0.0-beta.1)"
# + 构建元数据剥离：不剥会吞掉最后一个数字段（1.0.1+build 误判为 1.0.0）
check "ver_cmp plus metadata equal" 0 "$(ver_cmp v1.0.0+build.123 1.0.0)"
check "ver_cmp plus metadata newer" 1 "$(ver_cmp 1.0.1+build.123 v1.0.0)"
# 8 位纯数字日期段无溢出、前导 0 按数值等价
check "ver_cmp 8digit date" 1 "$(ver_cmp v20260812 v20260801)"
check "ver_cmp leading zero equal" 0 "$(ver_cmp v2026.09.01 v2026.9.1)"

# ---------- 归档格式识别（按 magic bytes，不靠扩展名） ----------
printf '\037\213\010\000\000\000' > "$TMP/t.gz"
printf 'PK\003\004\000\000\000' > "$TMP/t.zip"
printf '\375\067\172\130\132\000' > "$TMP/t.xz"
printf 'BZh91AY&SY' > "$TMP/t.bz2"
printf 'ustar' > "$TMP/t.tar"
check "archive kind gz" gz "$(download_archive_kind "$TMP/t.gz")"
check "archive kind zip" zip "$(download_archive_kind "$TMP/t.zip")"
check "archive kind xz" xz "$(download_archive_kind "$TMP/t.xz")"
check "archive kind bz2" bz2 "$(download_archive_kind "$TMP/t.bz2")"
check "archive kind tar" tar "$(download_archive_kind "$TMP/t.tar")"

# ---------- 资产模板占位 ----------
check "asset {ver}" "memos_0.31.0_linux_arm64.tar.gz" "$(github_resolve_asset 'memos_{ver}_linux_arm64.tar.gz' v0.31.0)"
check "asset {tag}" "v0.31.0.zip" "$(github_resolve_asset '{tag}.zip' v0.31.0)"
check "asset plain" "app-linux.zip" "$(github_resolve_asset 'app-linux.zip' v0.31.0)"

# ---------- 更新条目校验 ----------
check "update row ok" "" "$(printf '%s\n' 'memos|usememos/memos|memos_{ver}_linux_arm64.tar.gz|./memos/memos|unzip|memos||./memos/memos --version' | validate_update_rows)"
check "update row dup name" 2 "$(printf '%s\n' 'a|x/y|f.zip|p|unzip||' 'a|x/y|f.zip|p|unzip||' | validate_update_rows)"
check "update row bad repo" 1 "$(printf '%s\n' 'a|badrepo|f.zip|p|unzip||' | validate_update_rows)"
check "update row bad mode" 1 "$(printf '%s\n' 'a|x/y|f.zip|p|zip||' | validate_update_rows)"
check "update row legacy mode rejected" 1 "$(printf '%s\n' 'a|x/y|f.zip|p|file||' | validate_update_rows)"
check "update row raw mode ok" "" "$(printf '%s\n' 'a|x/y|f.bin|p|raw||' | validate_update_rows)"
check "update row abs target" 1 "$(printf '%s\n' 'a|x/y|f.zip|/abs/p|unzip||' | validate_update_rows)"
check "update row dotdot target" 1 "$(printf '%s\n' 'a|x/y|f.zip|../p|unzip||' | validate_update_rows)"
check "update row empty asset" 1 "$(printf '%s\n' 'a|x/y||p|unzip||' | validate_update_rows)"
check "update row bad name" 1 "$(printf '%s\n' 'a b|x/y|f.zip|p|unzip||' | validate_update_rows)"
check "update row vercmd pipe rejected" 1 "$(printf '%s\n' 'a|x/y|f.zip|p|unzip|||v --version | head -1' | validate_update_rows)"

# ---------- 更新条目读写（9 段：ins_ver=7 vercmd=8 update_ver=9） ----------
UPDATE_ENTRIES='memos|usememos/memos|memos_{ver}_linux_arm64.tar.gz|./memos/memos|unzip|memos|v0.30.9|./memos/memos --version|v0.31.0
easy|easytier/easytier|easytier-linux-x86_64.zip|./easytier/easytier-core|raw|||'
write_update_conf || check "write_update_conf rc" 0 1
UPDATE_ENTRIES=""
load_update_conf
check "update entry count" 2 "$(printf '%s\n' "$UPDATE_ENTRIES" | grep -c .)"
check "update entry ins_ver" "v0.30.9" "$(printf '%s\n' "$UPDATE_ENTRIES" | head -n 1 | awk -F'|' '{print $7}')"
check "update entry vercmd" "./memos/memos --version" "$(printf '%s\n' "$UPDATE_ENTRIES" | head -n 1 | awk -F'|' '{print $8}')"
check "update entry update_ver" "v0.31.0" "$(printf '%s\n' "$UPDATE_ENTRIES" | head -n 1 | awk -F'|' '{print $9}')"
check "pick_update_entry" "usememos/memos" "$(pick_update_entry memos | awk -F'|' '{print $2}')"
check "pick_update_entry miss" "" "$(pick_update_entry nope)"
check "list_update_names" "memos easy" "$(list_update_names | tr '\n' ' ' | sed 's/ $//')"
# 版本字段回写：文件与内存同步（getupdates 的 JSON 依赖内存副本）
update_set_ins_ver memos v0.31.1
update_set_update_ver memos v0.31.1
check "set ins_ver memory" "v0.31.1" "$(printf '%s\n' "$UPDATE_ENTRIES" | head -n 1 | awk -F'|' '{print $7}')"
check "set ins_ver file" "v0.31.1" "$(awk -F'|' '$1=="memos"{print $7}' "$UPDATE_CONF")"
check "set update_ver memory" "v0.31.1" "$(printf '%s\n' "$UPDATE_ENTRIES" | head -n 1 | awk -F'|' '{print $9}')"
# 旧 file/dir 读时迁移为 unzip，末段缺省补齐到 10 段
printf 'a|x/y|f.zip|p|file||\nb|x/y|f.zip|p|dir\n' > "$UPDATE_CONF"
UPDATE_ENTRIES=""
load_update_conf
check "update row pad to 10" "a|x/y|f.zip|p|unzip|||||" "$(printf '%s\n' "$UPDATE_ENTRIES" | head -n 1)"
check "update row legacy dir to unzip" "b|x/y|f.zip|p|unzip|||||" "$(printf '%s\n' "$UPDATE_ENTRIES" | tail -n 1)"
# 非法行跳过，其余条目照常生效
printf 'a|x/y|f.zip|p|unzip||\nbadline\nc|x/y|f.zip|p|unzip||\n' > "$UPDATE_CONF"
UPDATE_ENTRIES=""
load_update_conf
check "update invalid line skipped" 2 "$(printf '%s\n' "$UPDATE_ENTRIES" | grep -c .)"

# ---------- 资产映射（name|digest|size） ----------
ASSETMAP='checksums.txt|aaa|589
memos_0.31.0_linux_arm64.tar.gz|bbb|20181109
memos_0.31.0_linux_amd64.tar.gz|ccc|21825067'
check "asset digest" bbb "$(github_asset_digest "$ASSETMAP" memos_0.31.0_linux_arm64.tar.gz)"
check "asset size" 20181109 "$(github_asset_size "$ASSETMAP" memos_0.31.0_linux_arm64.tar.gz)"
check "asset size missing" "" "$(github_asset_size "$ASSETMAP" nope.tar.gz)"

# ---------- 真实 GitHub API 形态的资产解析 ----------
# uploader 嵌套对象含 {、URL 值含 {?x}、digest 为 null（老资产）——回归「资产恒为空」的 Critical
API_SAMPLE='{
  "tag_name": "v0.31.0",
  "assets": [
    {
      "url": "https://api.github.com/repos/o/r/releases/assets/1",
      "id": 1,
      "name": "checksums.txt",
      "label": null,
      "uploader": {
        "login": "u",
        "html_url": "https://github.com/u{?x}",
        "type": "User"
      },
      "content_type": "text/plain",
      "state": "uploaded",
      "size": 589,
      "digest": "sha256:aaa",
      "browser_download_url": "https://github.com/o/r/releases/download/v0.31.0/checksums.txt"
    },
    {
      "url": "https://api.github.com/repos/o/r/releases/assets/2",
      "id": 2,
      "name": "app.tar.gz",
      "uploader": { "login": "u" },
      "size": 100,
      "digest": null
    },
    {
      "url": "https://api.github.com/repos/o/r/releases/assets/3",
      "id": 3,
      "name": "app2.tar.gz",
      "size": 200,
      "digest": "sha256:bbb"
    }
  ]
}'
printf '%s' "$API_SAMPLE" | awk "$GITHUB_ASSETS_AWK" > "$TMP/assets.out"
check "api assets parsed count" 2 "$(grep -c . "$TMP/assets.out")"
check "api assets first" "checksums.txt|aaa|589" "$(head -n 1 "$TMP/assets.out")"
check "api assets second" "app2.tar.gz|bbb|200" "$(tail -n 1 "$TMP/assets.out")"
printf '%s' "$API_SAMPLE" | awk "$GITHUB_ASSETS_ALL_AWK" > "$TMP/assets-all.out"
check "api assets all count" 3 "$(grep -c . "$TMP/assets-all.out")"
check "api assets all null digest" "app.tar.gz||100" "$(sed -n '2p' "$TMP/assets-all.out")"

# ---------- 解包与资产模板匹配（tar.gz 一层；裸 gz 用内嵌文件名；{*} 通配） ----------
NEST="$TMP/nest"
rm -rf "$NEST"; mkdir -p "$NEST/pkg/test"
printf 'BINARY-OK' > "$NEST/pkg/test/svchub-server"
tar -czf "$NEST/demo.tar.gz" -C "$NEST/pkg" test
rm -rf "$NEST/out1"
check_true "tar.gz unpack" download_unpack "$NEST/demo.tar.gz" "$NEST/out1"
check "tar.gz extracted file" "BINARY-OK" "$(cat "$NEST/out1/test/svchub-server" 2>/dev/null)"
mkdir -p "$NEST/gz"
printf '#!/bin/sh\necho gz\n' > "$NEST/gz/mihomo-android-arm64-v8"
gzip -c "$NEST/gz/mihomo-android-arm64-v8" > "$NEST/mihomo.gz"
rm -rf "$NEST/out2"
check_true "bare gz unpack" download_unpack "$NEST/mihomo.gz" "$NEST/out2" "mihomo-android-arm64-v8-v1.19.35.gz"
check "bare gz embedded name" yes "$([ -f "$NEST/out2/mihomo-android-arm64-v8" ] && echo yes || echo no)"
check "bare gz no payload" no "$([ -f "$NEST/out2/payload" ] && echo yes || echo no)"
AMAP='tool-2026-linux.tar.gz|a|1
tool-a-linux.tar.gz|b|2
tool-linux.tar.gz|c|3'
check "asset match wildcard count" 2 "$(github_match_assets "$AMAP" 'tool-{*}-linux.tar.gz' | grep -c .)"
check "asset match wildcard exact-like" 1 "$(github_match_assets "$AMAP" 'tool-linux.tar.gz' | grep -c .)"

# ---------- 本地版本探测（目标路径 + 参数） ----------
# 造假二进制：version/--version/-v/v 四种参数各回不同版本形态，验证逐个探测与提取
mkdir -p "$TMP/bin"
printf '#!/bin/sh\ncase "$1" in\nversion) echo "memos version 0.29.0" ;;\n--version) echo "0.29.0" ;;\n-v) echo "v0.29.0" ;;\nv) echo "0.29.0 (build 7)" ;;\n*) echo "usage: app <cmd>" ;;\nesac\n' > "$TMP/bin/app"
chmod +x "$TMP/bin/app"
SERVER_DIR="$TMP"
check "probe args version" "0.29.0" "$(update_local_version 'version' './bin/app')"
check "probe args --version" "0.29.0" "$(update_local_version '--version' './bin/app')"
check "probe args -v" "v0.29.0" "$(update_local_version '-v' './bin/app')"
check "probe args v" "0.29.0" "$(update_local_version 'v' './bin/app')"
# 留空：按 --version/version/-v/v 逐个兜底，第一个出版本号的胜出
check "probe empty args fallback" "0.29.0" "$(update_local_version '' './bin/app')"
# 填了错误参数也应兜底成功（先试用户参数，失败再逐个试）
check "probe wrong arg fallback" "0.29.0" "$(update_local_version '--verison' './bin/app')"
# 无目标路径拒绝
check "probe no target" "" "$(update_local_version 'version')"
# 新形态输出识别：+ 元数据 / hash 后缀 / 点分预发布，与 ver_cmp 的剥离规则两侧一致
printf '#!/bin/sh\necho "memos version 0.31.0+build.5"\n' > "$TMP/bin/p1"
printf '#!/bin/sh\necho "easytier 2.6.4-8428a89d"\n' > "$TMP/bin/p2"
printf '#!/bin/sh\necho "app v1.0.0-beta.10"\n' > "$TMP/bin/p3"
chmod +x "$TMP/bin/p1" "$TMP/bin/p2" "$TMP/bin/p3"
check "probe plus metadata" "0.31.0+build.5" "$(update_local_version '--version' './bin/p1')"
check "probe hash suffix" "2.6.4-8428a89d" "$(update_local_version 'version' './bin/p2')"
check "probe dotted prerelease" "v1.0.0-beta.10" "$(update_local_version 'version' './bin/p3')"
# 识别+比较端到端：提取带 + 的版本与远端正式版应判相等
check "vercmp plus vs plain equal" 0 "$(ver_cmp v0.31.0 0.31.0+build.5)"
check "vercmp newer vs dotted prerelease" 1 "$(ver_cmp v1.0.1 v1.0.0-beta.10)"
# 原始输出回传（排查用）：命令在子 shell 跑，只能靠文件带回来
rm -f "$TMP/verraw.txt"
check "probe raw file value" "0.29.0" "$(update_local_version 'version' './bin/app' "$TMP/verraw.txt")"
check "probe raw captured" "memos version 0.29.0" "$(cat "$TMP/verraw.txt" 2>/dev/null | tr -d '\n')"

# ---------- 代理前缀：末尾无 / 自动补（拼接依赖） ----------
UPDATE_PROXY_PREFIX="https://x.test"
write_settings
check "proxy prefix append slash" "https://x.test/https://api.github.com/repos/a/b/releases/latest" "$(github_api_url a/b)"
check "proxy prefix keep slash" "https://x.test/https://github.com/a/b/releases/download/v1/f" "$(github_download_url a/b v1 f)"
UPDATE_PROXY_PREFIX=""
write_settings
check "proxy prefix empty direct" "https://api.github.com/repos/a/b/releases/latest" "$(github_api_url a/b)"

# 全键往返：漏一个 load/set 分支会在这里暴露
i=0
for k in $SETTING_KEYS; do
	i=$((i + 1))
	setting_var_set "$k" "marker-$i"
done
write_settings
load_settings
i=0
for k in $SETTING_KEYS; do
	i=$((i + 1))
	check "roundtrip $k" "marker-$i" "$(setting_var_get "$k")"
done

# ---------- 默认密码标志：迁移与轻量状态 ----------
# 旧配置无标志时按哈希推断：默认密码哈希 → 1（强制改密），改过 → 0
prepare_legacy_config() { # $1=密码：其哈希写入配置后剥掉标志行，让迁移从「无键」状态开始
	WEBUI_PASSWORD_HASH=$(printf '%s' "$1" | webui_hash_password saltsalt)
	WEBUI_PASSWORD_DEFAULT=""
	write_settings
	grep -v '^webui_password_default=' "$SETTING_FILE" > "$TMP/noflag.conf" && cp "$TMP/noflag.conf" "$SETTING_FILE"
}
WEBUI_ENABLED=1
prepare_legacy_config "$WEBUI_DEFAULT_PASSWORD"
webui_password_default_migrate
check "migrate default admin flag" 1 "$(setting_file_get webui_password_default)"
check "migrate flag in memory" 1 "$WEBUI_PASSWORD_DEFAULT"
check "webui status fast" '1 1 1' "$(webui_status_fast)"
prepare_legacy_config 'changed'
webui_password_default_migrate
check "migrate changed password flag" 0 "$(setting_file_get webui_password_default)"

# ---------- 并发 write_settings 临时文件隔离：两个进程不得共用同一 .tmp ----------
(
	CONFIG_DIR="$TMP/race-cfg"
	SETTING_FILE="$CONFIG_DIR/setting.conf"
	mkdir -p "$CONFIG_DIR"
	(
		# 慢写者 A：读完输入后等 B 完整写完再落盘，复现共享 .tmp 被交叉写入
		awk() {
			cat > "$TMP/race_a.in"
			: > "$TMP/race_a_ready"
			i=0
			while [ ! -f "$TMP/race_b_done" ] && [ "$i" -lt 200 ]; do sleep 0.05; i=$((i+1)); done
			[ -f "$TMP/race_b_done" ] || : > "$TMP/race_timeout_a"
			command awk "$@" < "$TMP/race_a.in"
		}
		SERVER_DIR=/A_only
		WEBUI_PASSWORD_HASH='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa$11111111111111111111111111111111111111111111111111111111111111'
		BOOT_COMMANDS='short_A'
		write_settings
	) &
	race_ap=$!
	i=0
	while [ ! -f "$TMP/race_a_ready" ] && [ "$i" -lt 200 ]; do sleep 0.05; i=$((i+1)); done
	[ -f "$TMP/race_a_ready" ] || : > "$TMP/race_timeout_b"
	SERVER_DIR=/B_only
	long_b=""
	i=0
	while [ "$i" -lt 120 ]; do long_b="${long_b}B"; i=$((i+1)); done
	BOOT_COMMANDS=$long_b
	WEBUI_PASSWORD_HASH='bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb$22222222222222222222222222222222222222222222222222222222222222'
	write_settings
	: > "$TMP/race_b_done"
	wait "$race_ap"
	wc -l < "$SETTING_FILE" | tr -d ' ' > "$TMP/race_lines"
	grep -c '^server_dir=' "$SETTING_FILE" > "$TMP/race_sd_cnt"
	grep -c '^webui_password_hash=' "$SETTING_FILE" > "$TMP/race_hash_cnt"
	grep -c '^update_check_interval=' "$SETTING_FILE" > "$TMP/race_last_cnt"
	setting_file_get webui_password_hash > "$TMP/race_hash_val"
	setting_file_get server_dir > "$TMP/race_sd_val"
)
race_to=0
[ -f "$TMP/race_timeout_a" ] && race_to=$((race_to+1))
[ -f "$TMP/race_timeout_b" ] && race_to=$((race_to+1))
check "race writers synced without timeout" 0 "$race_to"
check "race mock intercepted write input" yes "$([ -s "$TMP/race_a.in" ] && echo yes || echo no)"
race_keys=$(printf '%s\n' $SETTING_KEYS | grep -c .)
check "race write line count equals key count" "$race_keys" "$(cat "$TMP/race_lines")"
check "race write single server_dir key" 1 "$(cat "$TMP/race_sd_cnt")"
check "race write single hash key" 1 "$(cat "$TMP/race_hash_cnt")"
check "race write single last key" 1 "$(cat "$TMP/race_last_cnt")"
check "race write last writer hash intact" \
	'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa$11111111111111111111111111111111111111111111111111111111111111' \
	"$(cat "$TMP/race_hash_val")"
check "race write last writer server_dir" "/A_only" "$(cat "$TMP/race_sd_val")"

# ---------- 首次外部访问：status 只读、login 固定默认哈希、webuipasswd 实测落盘哈希 ----------
CGI_DIR="$TMP/cgi-sandbox"
mkdir -p "$CGI_DIR/lib" "$CGI_DIR/config" "$CGI_DIR/webroot/cgi-bin"
cp "$ROOT/lib.sh" "$CGI_DIR/lib.sh"
cp "$ROOT/action.sh" "$CGI_DIR/action.sh"
cp -R "$ROOT/lib/." "$CGI_DIR/lib/"
cp "$ROOT/webroot/cgi-bin/api.cgi" "$CGI_DIR/webroot/cgi-bin/api.cgi"
printf '# svc-v1.6.1\n# binary\n' > "$CGI_DIR/config/services.conf"
printf 'language=zh\nwebui_enabled=1\n' > "$CGI_DIR/config/setting.conf"

runExtCgi() { # $1=路由 $2=POST体(空=GET) $3=Cookie $4=可选响应头输出文件 -> 响应体
	body=${2:-}
	method=GET
	[ -n "$body" ] && method=POST
	printf '%s' "$body" | env \
		SCRIPT_FILENAME="$CGI_DIR/webroot/cgi-bin/api.cgi" \
		QUERY_STRING="a=$1" REQUEST_METHOD="$method" \
		CONTENT_LENGTH="${#body}" HTTP_COOKIE="${3:-}" HTTP_X_REQUESTED_WITH=XMLHttpRequest \
		sh "$CGI_DIR/webroot/cgi-bin/api.cgi" > "$TMP/cgi_resp"
	[ -z "${4:-}" ] || sed '/^$/q' "$TMP/cgi_resp" | tr -d '\r' > "$4"
	sed '1,/^$/d' "$TMP/cgi_resp"
}

runExtCgi status >/dev/null
check "fresh status read-only no hash write" 0 "$(grep -c '^webui_password_hash=' "$CGI_DIR/config/setting.conf")"
login_res=$(runExtCgi login 'password=admin&token=' '' "$TMP/login.hdr")
check "fresh default login ok" '{"success":true}' "$login_res"
cgi_persisted_hash=$(sed -n 's/^webui_password_hash=//p' "$CGI_DIR/config/setting.conf" | head -n 1)
check "login persisted default hash non-empty" yes "$([ -n "$cgi_persisted_hash" ] && echo yes || echo no)"
check "login persisted default flag" 1 "$(sed -n 's/^webui_password_default=//p' "$CGI_DIR/config/setting.conf")"
sess_ck=$(sed -n 's/^Set-Cookie: \([^;]*\).*/\1/p' "$TMP/login.hdr" | head -n 1)
case "$sess_ck" in SVC_SESS=?*) sess_ck_ok=yes ;; *) sess_ck_ok=no ;; esac
check "login response carries SVC_SESS cookie" yes "$sess_ck_ok"
who_res=$(runExtCgi whoami '' "$sess_ck")
check "fresh whoami must change" '{"success":true,"authed":true,"must_change_password":true}' "$who_res"
pw_res=$(runExtCgi webuipasswd 'password=newpass123&old=admin' "$sess_ck")
check "fresh webuipasswd ok" '{"success":true}' "$pw_res"
cgi_new_hash=$(sed -n 's/^webui_password_hash=//p' "$CGI_DIR/config/setting.conf" | head -n 1)
check "new password verifies saved hash" yes "$( (MODDIR=$CGI_DIR; . "$CGI_DIR/lib.sh"; webui_check_password newpass123 "$cgi_new_hash") && echo yes || echo no )"
check "webuipasswd flag cleared on disk" 0 "$(sed -n 's/^webui_password_default=//p' "$CGI_DIR/config/setting.conf")"
check "old session cleared after passwd" '{"success":false,"error":"未登录"}' "$(runExtCgi whoami '' "$sess_ck")"
check "login with new password ok" '{"success":true}' "$(runExtCgi login 'password=newpass123&token=')"

# ---------- 改密写后校验：同密码异盐不误报、外密码哈希/旧标志残留拒绝并记审计日志 ----------
runPasswdWithStub() { # $1=磁盘覆盖场景(same_salt|other_hash|flag_stale)
	(
		MODDIR="$TMP/pw-unit-$1"
		export MODDIR
		mkdir -p "$MODDIR/config"
		cp -R "$ROOT/lib" "$MODDIR/lib"
		cp "$ROOT/lib.sh" "$MODDIR/lib.sh"
		. "$MODDIR/lib.sh"
		ACTION_SOURCED=1
		. "$ROOT/action.sh"
		load_cfg_sh
		WEBUI_PASSWORD_HASH=$(printf 'admin' | webui_hash_password 0123456789abcdef0123456789abcdef)
		WEBUI_PASSWORD_DEFAULT=1
		# 测试桩：模拟本进程 write_settings 后磁盘被并发写入方覆盖，直接构造回读时磁盘状态
		write_settings() {
			case "$STUB_MODE" in
			same_salt) printf 'webui_password_hash=%s\nwebui_password_default=0\n' "$(printf 'newpass123' | webui_hash_password fedcba9876543210fedcba9876543210)" > "$SETTING_FILE" ;;
			other_hash) printf 'webui_password_hash=%s\nwebui_password_default=0\n' "$(printf 'otherpass999' | webui_hash_password 0123456789abcdef0123456789abcdef)" > "$SETTING_FILE" ;;
			flag_stale) printf 'webui_password_hash=%s\nwebui_password_default=1\n' "$WEBUI_PASSWORD_HASH" > "$SETTING_FILE" ;;
			esac
			return 0
		}
		STUB_MODE=$1
		printf 'password=%s\nold=%s\n' "$(printf 'newpass123' | base64)" "$(printf 'admin' | base64)" | api_webui_set_password
	) > "$TMP/pw_unit_out" 2>/dev/null
	echo $? > "$TMP/pw_unit_rc"
}

runPasswdWithStub same_salt
check "same password different salt on disk accepted" '{"success":true}' "$(cat "$TMP/pw_unit_out")"
check "same password different salt exit code" 0 "$(cat "$TMP/pw_unit_rc")"

runPasswdWithStub other_hash
check "foreign hash on disk rejected" '{"success":false,"error":"配置写入校验不一致"}' "$(cat "$TMP/pw_unit_out")"
check "foreign hash failure audit logged" 1 "$(grep -c '改密落盘校验失败：新密码哈希不匹配' "$TMP/pw-unit-other_hash/log/webui.log")"

runPasswdWithStub flag_stale
check "stale default flag on disk rejected" '{"success":false,"error":"配置写入校验不一致"}' "$(cat "$TMP/pw_unit_out")"
check "stale flag failure audit logged" 1 "$(grep -c '改密落盘校验失败：默认密码标记未清零' "$TMP/pw-unit-flag_stale/log/webui.log")"

# ---------- 配置文件路径校验 ----------
check_true "cfg path ok" valid_cfg_path 'conf/app.ini'
check_true "cfg path hidden dir" valid_cfg_path '.config/app.toml'
check_false "cfg path empty" valid_cfg_path ''
check_false "cfg path abs" valid_cfg_path '/etc/passwd'
check_false "cfg path dotdot" valid_cfg_path '../secret'
check_false "cfg path mid dotdot" valid_cfg_path 'a/../b'
check_false "cfg path pipe" valid_cfg_path 'a|b'
check_false "cfg path double slash" valid_cfg_path 'a//b'
check_false "cfg path trailing slash" valid_cfg_path 'dir/'
check "dec_js x7c pipe" 'echo a | grep b' "$(printf '%s' 'echo a \x7c grep b' | dec_js)"
check "dec_js escaped x7c literal" '\x7c' "$(printf '%s' '\\x7c' | dec_js)"
check "row cfg field" 'conf/a.ini' "$(row_cfg_field 'svc-a|80||true|echo a|echo end \x7c tee|conf/a.ini')"

# ---------- 配置文件基准目录：termux 最上级为 files，兼容旧 home 相对路径 ----------
mkdir -p "$TMP/files/home/conf" "$TMP/files/usr/etc/nginx"
printf 'legacy\n' > "$TMP/files/home/conf/a.ini"
printf 'nginx\n' > "$TMP/files/usr/etc/nginx/nginx.conf"
FILES_REAL=$(cd "$TMP/files" && pwd -P)
HOME_REAL=$(cd "$TMP/files/home" && pwd -P)
check "cfg base termux files" "$FILES_REAL" "$(cfg_base_real termux)"
cfg_resolve_in_base termux "usr/etc/nginx/nginx.conf"
check "cfg resolve usr rc" 0 "$?"
norm_path() { printf '%s' "$1" | tr '\\' '/'; }
check "cfg resolve usr real" "$(norm_path "$FILES_REAL/usr/etc/nginx/nginx.conf")" "$(norm_path "$CFG_REAL_PATH")"
check "cfg resolve usr rel" "usr/etc/nginx/nginx.conf" "$CFG_REL_PATH"
cfg_resolve_in_base termux "home"
check "cfg resolve home rc" 0 "$?"
check "cfg resolve home rel" "home" "$CFG_REL_PATH"
cfg_resolve_in_base termux "conf/a.ini"
check "cfg legacy resolve rc" 0 "$?"
check "cfg legacy rel" "home/conf/a.ini" "$CFG_REL_PATH"
check "cfg legacy real" "$(norm_path "$HOME_REAL/conf/a.ini")" "$(norm_path "$CFG_REAL_PATH")"
cfg_resolve_in_base termux "conf/none.ini"
check "cfg missing rc" 3 "$?"

# ---------- 服务项 schema 往返（新顺序 name|port|note|auto|cmd|end_cmd|cfg，管道符 \x7c，auto 布尔） ----------
TERMUX_SERVICES='svc-a|80|my note|true|echo a \x7c tr a b|echo end \x7c tee /dev/null|conf/a.ini'
BINARY_SERVICES='svc-b|||false|echo b||cfgs/b.conf'
write_services || check "write_services rc" 0 1
case "$(head -n 1 "$SERVICES_FILE")" in
'# svc-v1.6.1'*) check "services marker" ok ok ;;
*) check "services marker" '# svc-v1.6.1' "$(head -n 1 "$SERVICES_FILE")" ;;
esac
case "$(head -n 1 "$SERVICES_FILE")" in
*'\x7c'*) check "services marker notes x7c" ok ok ;;
*) check "services marker notes x7c" '\x7c' "$(head -n 1 "$SERVICES_FILE")" ;;
esac
TERMUX_SERVICES=""
BINARY_SERVICES=""
load_services
check "termux row roundtrip" 'svc-a|80|my note|true|echo a \x7c tr a b|echo end \x7c tee /dev/null|conf/a.ini' "$TERMUX_SERVICES"
check "binary row roundtrip" 'svc-b|||false|echo b||cfgs/b.conf' "$BINARY_SERVICES"
check "pick termux" 'svc-a|80|my note|true|echo a \x7c tr a b|echo end \x7c tee /dev/null|conf/a.ini' "$(pick_termux svc-a)"
check "pick binary" 'svc-b|||false|echo b||cfgs/b.conf' "$(pick_binary svc-b)"

# ---------- 旧 services.conf 迁移（v1.5.4 重排 end/cfg + auto 布尔 + 裸|转义；v1.5.3 重排 note…） ----------
cat > "$SERVICES_FILE" <<'SVCEOF'
# svc-v1.5.4 type|name|port|note|auto|cmd|cfg|end_cmd
termux|old-a|80|note-a|start|echo a|conf/a.ini|echo end | tee /dev/null
# binary
binary|old-b|||stop|echo b||echo end | sort
SVCEOF
load_services
check "v154 termux migrate" 'old-a|80|note-a|true|echo a|echo end \x7c tee /dev/null|conf/a.ini' "$TERMUX_SERVICES"
check "v154 binary migrate" 'old-b|||false|echo b|echo end \x7c sort|' "$BINARY_SERVICES"
cat > "$SERVICES_FILE" <<'SVCEOF'
# svc-v1.5.3 type|name|port|auto|cmd|cfg|note|end_cmd
termux|old-a|80|start|echo a|conf/a.ini|old note|echo end | tee /dev/null
# binary
binary|old-b||stop|echo b|||
SVCEOF
load_services
check "v153 termux migrate" 'old-a|80|old note|true|echo a|echo end \x7c tee /dev/null|conf/a.ini' "$TERMUX_SERVICES"
check "v153 binary migrate" 'old-b|||false|echo b||' "$BINARY_SERVICES"
cat > "$SERVICES_FILE" <<'SVCEOF'
# svc-v1.5.2 type|name|port|auto|cmd|cfg|end_cmd
termux|old-a|80|start|echo a|conf/a.ini|echo end | tee /dev/null
# binary
binary|old-b||stop|echo b||
SVCEOF
load_services
check "v152 termux migrate" 'old-a|80||true|echo a|echo end \x7c tee /dev/null|conf/a.ini' "$TERMUX_SERVICES"
check "v152 binary migrate" 'old-b|||false|echo b||' "$BINARY_SERVICES"
cat > "$SERVICES_FILE" <<'SVCEOF'
# svc-v1.4.0 type|name|port|auto|cmd|end_cmd
termux|old-a|80|start|echo a|echo end | tee /dev/null
# binary
binary|old-b||stop|echo b|
SVCEOF
load_services
check "v14 termux migrate" 'old-a|80||true|echo a|echo end \x7c tee /dev/null|' "$TERMUX_SERVICES"
check "v14 binary migrate" 'old-b|||false|echo b||' "$BINARY_SERVICES"
cat > "$SERVICES_FILE" <<'SVCEOF'
# svc-v1.3.6 type|name|port|auto|cmd
termux|old-a|80|start|echo a | tr a b
SVCEOF
load_services
check "v136 termux migrate" 'old-a|80||true|echo a \x7c tr a b||' "$TERMUX_SERVICES"
cat > "$SERVICES_FILE" <<'SVCEOF'
termux|old-a|80|extra|stop|echo a | tr a b
SVCEOF
load_services
check "unmarked legacy migrate" 'old-a|80||false|echo a \x7c tr a b||' "$TERMUX_SERVICES"

# ---------- 资源清单：缓存读取 + 后台刷新任务（替换下载器，不访问外网） ----------
cp "$ROOT/action.sh" "$TMP/action.sh"
ACTION_SOURCED=1 . "$TMP/action.sh" || { echo "FAIL source action.sh"; exit 1; }
mkdir -p "$UPDATE_TMPDIR"
rm -rf "$RUNDIR/cache" "$LOG_DIR/bindl.log"
for f in "$RUNDIR"/binlist_*; do [ -e "$f" ] && rm -f "$f"; done
setting_var_set update_proxy_prefix 'https://proxy.test'
write_settings
LIST_FIXTURE='[{"name":"demo","repo":"o/r","asset":"demo-{ver}.tar.gz","mode":"unzip"}]'
RUNTIME_FIXTURE='[{"name":"tool","desc":"demo","source":"github","repo":"o/r","asset":"tool-{ver}.tar.gz","mode":"unzip","bins":["tool"]}]'
out=$(api_get_binlist)
check "binlist cache empty" '{"success":true,"cached":false,"list":[]}' "$out"
download_wget() {
	case "$1" in
	https://proxy.test/*) printf 'HTTP 状态码 503\n' > "$4"; return 1 ;;
	*) printf '%s\n' "$LIST_FIXTURE" > "$2"; return 0 ;;
	esac
}
api_binlist_job service job-1
check "binlist cache written" "$LIST_FIXTURE" "$(cat "$GITHUB_SOURCE_CACHE")"
out=$(api_get_binlist)
check "binlist cache read" "{\"success\":true,\"cached\":true,\"list\":$LIST_FIXTURE}" "$out"
check "binlist cache single line" 1 "$(printf '%s\n' "$out" | wc -l | tr -d '[:space:]')"
out=$(api_binlist_status service)
case "$out" in
*'"running":false'*'"job":"job-1"'*'"state":"updated"'*) check "binlist refresh updated status" ok ok ;;
*) check "binlist refresh updated status" 'job-1 updated' "$out" ;;
esac
check "binlist status single line" 1 "$(printf '%s\n' "$out" | wc -l | tr -d '[:space:]')"
check "binlist pid released" no "$([ -f "$RUNDIR/binlist_service.pid" ] && echo yes || echo no)"

download_wget() { printf '%s\n' "$LIST_FIXTURE" > "$2"; return 0; }
api_binlist_job service job-2
out=$(api_binlist_status service)
case "$out" in
*'"job":"job-2"'*'"state":"unchanged"'*) check "binlist refresh unchanged status" ok ok ;;
*) check "binlist refresh unchanged status" 'job-2 unchanged' "$out" ;;
esac

download_wget() { printf 'HTTP 状态码 503\n' > "$4"; return 1; }
api_binlist_job service job-3
out=$(api_binlist_status service)
case "$out" in
*'"job":"job-3"'*'"state":"failed"'*'"timeout":false'*) check "binlist failure with cache status" ok ok ;;
*) check "binlist failure with cache status" 'failed' "$out" ;;
esac
check_true "binlist failure fallback logged" grep -q '在线获取服务清单失败' "$LOG_DIR/bindl.log"
out=$(api_get_binlist)
case "$out" in
*'"cached":true'*'"name":"demo"'*) check "binlist cache kept on failure" ok ok ;;
*) check "binlist cache kept on failure" 'cache demo' "$out" ;;
esac

download_wget() { return 124; }
api_binlist_job service job-4
out=$(api_binlist_status service)
case "$out" in
*'"job":"job-4"'*'"state":"failed"'*'"timeout":true'*) check "binlist timeout status" ok ok ;;
*) check "binlist timeout status" 'timeout true' "$out" ;;
esac
check_true "binlist timeout logged" grep -q '在线获取服务清单超时' "$LOG_DIR/bindl.log"

rm -rf "$RUNDIR/cache"
download_wget() { printf 'HTTP 状态码 503\n' > "$4"; return 1; }
api_binlist_job service job-5
out=$(api_binlist_status service)
case "$out" in
*'"job":"job-5"'*'"state":"failed"'*) check "binlist no cache failure status" ok ok ;;
*) check "binlist no cache failure status" 'failed' "$out" ;;
esac
check_true "binlist failure logged" grep -q '获取服务清单失败' "$LOG_DIR/bindl.log"
out=$(api_get_binlist)
check "binlist no cache after failure" '{"success":true,"cached":false,"list":[]}' "$out"

# 运行环境清单：独立缓存与状态，日志按类型区分
download_wget() { printf '%s\n' "$RUNTIME_FIXTURE" > "$2"; return 0; }
api_binlist_job runtime job-rt1
check "runtime cache written" "$RUNTIME_FIXTURE" "$(cat "$GITHUB_RUNTIME_CACHE")"
out=$(api_get_binlist runtime)
case "$out" in
*'"cached":true'*'"name":"tool"'*) check "runtime cache read" ok ok ;;
*) check "runtime cache read" 'cached tool' "$out" ;;
esac
out=$(api_binlist_status runtime)
case "$out" in
*'"job":"job-rt1"'*'"state":"updated"'*) check "runtime refresh updated status" ok ok ;;
*) check "runtime refresh updated status" 'updated' "$out" ;;
esac

download_wget() { printf 'HTTP 状态码 503\n' > "$4"; return 1; }
api_binlist_job runtime job-rt2
out=$(api_binlist_status runtime)
case "$out" in
*'"job":"job-rt2"'*'"state":"failed"'*) check "runtime failure status" ok ok ;;
*) check "runtime failure status" 'failed' "$out" ;;
esac
check_true "runtime fallback logged" grep -q '在线获取运行环境清单失败' "$LOG_DIR/bindl.log"

download_wget() { return 124; }
api_binlist_job runtime job-rt3
out=$(api_binlist_status runtime)
case "$out" in
*'"job":"job-rt3"'*'"timeout":true'*) check "runtime timeout status" ok ok ;;
*) check "runtime timeout status" 'timeout true' "$out" ;;
esac
check_true "runtime timeout logged" grep -q '在线获取运行环境清单超时' "$LOG_DIR/bindl.log"

rm -rf "$RUNDIR/cache"
download_wget() { printf 'HTTP 状态码 503\n' > "$4"; return 1; }
api_binlist_job runtime job-rt4
check_true "runtime failure logged" grep -q '获取运行环境清单失败' "$LOG_DIR/bindl.log"
out=$(api_binlist_status runtime)
case "$out" in
*'"job":"job-rt4"'*'"state":"failed"'*) check "runtime no cache failure status" ok ok ;;
*) check "runtime no cache failure status" 'failed' "$out" ;;
esac

for f in "$RUNDIR"/binlist_*; do [ -e "$f" ] && rm -f "$f"; done
out=$(api_binlist_status service)
case "$out" in
*'"running":false'*'"state":"idle"'*) check "binlist status idle" ok ok ;;
*) check "binlist status idle" 'idle' "$out" ;;
esac
setting_var_set update_proxy_prefix ''
write_settings

# ---------- 资源删除：服务删目录，运行环境删目录并清理包装命令 ----------
SDEL="$TMP/serverdel"
rm -rf "$SDEL"
mkdir -p "$SDEL/memos" "$SDEL/runtime/bun" "$SDEL/runtime/ffmpeg" "$SDEL/bin"
printf 'old' > "$SDEL/memos/data"
printf '#!/system/bin/sh\nexec "%s/runtime/bun/bun" "$@"\n' "$SDEL" > "$SDEL/bin/bun"
printf '#!/system/bin/sh\nexec "%s/runtime/ffmpeg/ffmpeg" "$@"\n' "$SDEL" > "$SDEL/bin/ffmpeg"
printf '#!/system/bin/sh\necho keep\n' > "$SDEL/bin/keep"
setting_var_set server_dir "$SDEL"
write_settings
out=$(api_bin_remove bun runtime)
check "runtime remove ok" '{"success":true}' "$out"
check "runtime dir removed" no "$([ -d "$SDEL/runtime/bun" ] && echo yes || echo no)"
check "runtime wrapper removed" no "$([ -f "$SDEL/bin/bun" ] && echo yes || echo no)"
check "other runtime kept" yes "$([ -d "$SDEL/runtime/ffmpeg" ] && echo yes || echo no)"
check "other wrapper kept" yes "$([ -f "$SDEL/bin/keep" ] && echo yes || echo no)"
out=$(api_bin_remove bun runtime)
case "$out" in *'"success":false'*) check "runtime missing fails" ok ok ;; *) check "runtime missing fails" 'success false' "$out" ;; esac
out=$(api_bin_remove memos service)
check "service remove ok" '{"success":true}' "$out"
check "service dir removed" no "$([ -d "$SDEL/memos" ] && echo yes || echo no)"
rm -f "$RUNDIR/bindl.pid" "$RUNDIR/demo.pid"
printf '%s\n' "$$" > "$RUNDIR/demo.pid"
mkdir -p "$SDEL/demo"
out=$(api_bin_remove demo service)
case "$out" in *'"success":false'*'服务正在运行'*) check "running service remove rejected" ok ok ;; *) check "running service remove rejected" 'running fail' "$out" ;; esac
check "running service dir kept" yes "$([ -d "$SDEL/demo" ] && echo yes || echo no)"
rm -f "$RUNDIR/demo.pid"
printf '%s\n' "$$" > "$RUNDIR/bindl.pid"
out=$(api_bin_remove demo service)
case "$out" in *'"success":false'*'已有下载任务'*) check "download task remove rejected" ok ok ;; *) check "download task remove rejected" 'busy fail' "$out" ;; esac
check "download task service dir kept" yes "$([ -d "$SDEL/demo" ] && echo yes || echo no)"
rm -f "$RUNDIR/bindl.pid"
check_true "runtime remove logged" grep -q '已删除运行环境' "$LOG_DIR/bindl.log"
check_true "runtime command remove logged" grep -q '已删除命令' "$LOG_DIR/bindl.log"
check_true "service remove logged" grep -q '已删除服务目录' "$LOG_DIR/bindl.log"

# ---------- 二进制服务 PATH/CA 注入（Termux 不注入运行环境目录） ----------
_ls_saved=""
_start_svc() { _ls_saved=$4; }
start_svc() { _start_svc "$@"; }
_termux_user_args() { :; }
termux_user_args() { _termux_user_args "$@"; }
SERVER_DIR="/svcbin-test"
android_ca_dir() { return 1; }
launch_svc binary demo 'echo hi'
check "binary service PATH injected" 'export PATH="/svcbin-test/bin:$PATH"; echo hi' "$_ls_saved"
android_ca_dir() { printf '%s\n' '/apex/com.android.conscrypt/cacerts'; }
launch_svc binary demo 'echo hi'
check "binary service CA injected" 'export SSL_CERT_DIR=/apex/com.android.conscrypt/cacerts; export PATH="/svcbin-test/bin:$PATH"; echo hi' "$_ls_saved"
launch_svc termux demo 'echo hi'
case "$_ls_saved" in
*'/svcbin-test/bin'*) check "termux service no runtime PATH" 'without runtime path' "$_ls_saved" ;;
*) check "termux service no runtime PATH" ok ok ;;
esac

# ---------- 外部访问 web.conf：监听地址校验与原子写回读 ----------
for _ip_ok in 127.0.0.1 0.0.0.0 192.168.1.255 255.255.255.255; do
	check_true "valid listen $_ip_ok" valid_webui_listen "$_ip_ok"
done
for _ip_bad in '' 256.1.1.1 1.2.3 1.2.3.4.5 1.2.3. ::1 '127.0.0.1:80' '127.0.0.1;id' abc '010.0.0.1' '127.00.0.1' '0.0.0.01'; do
	check_false "bad listen [$_ip_bad]" valid_webui_listen "$_ip_bad"
done

WC_BAK=$WEB_CONF
WEB_CONF="$TMP/config/web.conf"
WEBUI_LISTEN=0.0.0.0; WEBUI_PORT=16666; SESS_TTL=900; TOKEN_DAYS=15; FAIL_MAX=8; FAIL_LOCK=120
check_true "write web.conf ok" write_web_conf
check "web.conf written content" 'WEBUI_LISTEN=0.0.0.0
WEBUI_PORT=16666
SESS_TTL=900
TOKEN_DAYS=15
FAIL_MAX=8
FAIL_LOCK=120' "$(grep -E '^(WEBUI_LISTEN|WEBUI_PORT|SESS_TTL|TOKEN_DAYS|FAIL_MAX|FAIL_LOCK)=' "$WEB_CONF")"
WEBUI_LISTEN=; WEBUI_PORT=; SESS_TTL=
load_web_conf
check "web.conf roundtrip listen" '0.0.0.0' "$WEBUI_LISTEN"
check "web.conf roundtrip port" '16666' "$WEBUI_PORT"
check "web.conf roundtrip sess" '900' "$SESS_TTL"
check "web.conf roundtrip days" '15' "$TOKEN_DAYS"
check "web.conf roundtrip max" '8' "$FAIL_MAX"
check "web.conf roundtrip lock" '120' "$FAIL_LOCK"
# 合法内存值写入后回读一致，write_web_conf 返回 0
check_true "write web.conf with valid memory values" write_web_conf
printf 'WEBUI_LISTEN=999.0.0.1\nWEBUI_PORT=99999\nSESS_TTL=5\n' > "$WEB_CONF"
load_web_conf
check "bad listen falls back default" '127.0.0.1' "$WEBUI_LISTEN"
check "default port def is 8888" '8888' "$WEBUI_PORT_DEF"
check "bad port falls back default" '8888' "$WEBUI_PORT"
check "bad sess falls back default" '3600' "$SESS_TTL"
printf 'SESS_TTL=604800\n' > "$WEB_CONF"
load_web_conf
check "one week sess accepted" '604800' "$SESS_TTL"
printf 'SESS_TTL=604801\n' > "$WEB_CONF"
load_web_conf
check "over one week sess falls back" '3600' "$SESS_TTL"
# 前导零数字键回退默认值
printf 'SESS_TTL=03600\nWEBUI_PORT=05555\nFAIL_LOCK=080\nTOKEN_DAYS=08\nFAIL_MAX=05\n' > "$WEB_CONF"
load_web_conf
check "leading-zero sess falls back" '3600' "$SESS_TTL"
check "leading-zero port falls back" '8888' "$WEBUI_PORT"
check "leading-zero lock falls back" '300' "$FAIL_LOCK"
check "leading-zero days falls back" '30' "$TOKEN_DAYS"
check "leading-zero max falls back" '5' "$FAIL_MAX"
rm -f "$WEB_CONF"
WEB_CONF=$WC_BAK
load_web_conf

# ---------- supervisor 启动等待：未解锁不得误判；等不到解锁仍按原逻辑超时继续 ----------
# 场景：ce_available 提前为 true 但服务目录不可读，第 3 次休眠后目录才可读
SVCHUB_SUPERVISOR_LIB=1 . "$TMP/supervisor.sh" || check "source supervisor.sh" 0 1
SUPLOG="$TMP/sup.log"
mkdir -p "$TMP/sup/srv"
printf 'server_dir=%s\n' "$TMP/sup/srv" > "$SETTING_FILE"
LOAD_CFG_DONE=""
SUP_TICK=0; SUP_CE=1; SUP_UNLOCKED=0; SUP_UNLOCK_AT=3
getprop() {
	case "$1" in
	sys.boot_completed) echo 1 ;;
	init.svc.bootanim) echo stopped ;;
	sys.user.0.ce_available) [ "$SUP_CE" = 1 ] && echo true ;;
	esac
}
get_su_bin() { echo /system/bin/su; }
sup_log() { printf '%s\n' "$*" >> "$SUPLOG"; }
sleep() {
	SUP_TICK=$((SUP_TICK + 1))
	if [ "$SUP_TICK" -eq "$SUP_UNLOCK_AT" ]; then
		SUP_CE=1; SUP_UNLOCKED=1
		printf 'UNLOCKED\n' >> "$SUPLOG"
	fi
	return 0
}
# 模拟服务目录：解锁前不可读，解锁后可读；其他路径走真实 ls
ls() {
	if [ "$1" = "$TMP/sup/srv" ]; then
		[ "$SUP_UNLOCKED" = 1 ]
		return
	fi
	command ls "$@"
}
: > "$SUPLOG"
SUP_SAVED_MOCK=$SVCHUB_MOCK
SVCHUB_MOCK=0
wait_boot_stages
unlock_line=$(grep -n '设备解锁' "$SUPLOG" | head -n 1 | cut -d: -f1)
marker_line=$(grep -n '^UNLOCKED$' "$SUPLOG" | head -n 1 | cut -d: -f1)
if [ -n "$unlock_line" ] && [ -n "$marker_line" ] && [ "$unlock_line" -gt "$marker_line" ]; then
	unlock_state=after
else
	unlock_state="before/missing(unlock=${unlock_line:-none},marker=${marker_line:-none})"
fi
check "supervisor unlock log only after real unlock" after "$unlock_state"
check "supervisor no timeout when unlock within budget" '' "$(grep '超时' "$SUPLOG")"

# 场景：一直不解锁 → 300 次后按原逻辑输出超时日志并继续巡检，且不输出“设备解锁”
SUP_TICK=0; SUP_CE=0; SUP_UNLOCKED=0; SUP_UNLOCK_AT=999
: > "$SUPLOG"
wait_boot_stages
SVCHUB_MOCK=$SUP_SAVED_MOCK
check "supervisor timeout continue when never unlocked" 1 "$(grep -c '超时' "$SUPLOG")"
check "supervisor no unlock log when locked out" '' "$(grep '设备解锁' "$SUPLOG")"

printf 'PASS %s / FAIL %s\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
