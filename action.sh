#!/system/bin/sh
# SvcHub Action / WebUI 固定子命令 API。
# 每个子命令都做白名单校验；不执行任意 shell、不使用 pkill -f 模糊匹配、不做 eval。
# 被 source 时（api.cgi 同进程透传）只定义函数，不重设 MODDIR、不执行分发。
if [ -z "$ACTION_SOURCED" ]; then
MODDIR=${0%/*}
[ -n "$MODDIR" ] && [ -d "$MODDIR" ] || exit 1
. "$MODDIR/lib.sh" 2>/dev/null || exit 1
fi

# 行数统计：grep -c 无匹配时已输出 0，仅吞掉非零退出码（避免二次 echo 0 拼成两行）
count_rows() {
	printf '%s\n' "$1" | grep -c '^[^|]\{1,\}|' 2>/dev/null || true
}

# stdin 读一行 key=BASE64 并解码（纯解码不拦键名）：成功设 KV_KEY/KV_VAL 返回 0，EOF 返回 1，空行 KV_KEY 置空；
# 编码/解码/超限错误直接输出 JSON 并 exit 1。
read_kv_b64_raw() {
	local line key b64
	IFS= read -r line || [ -n "$line" ] || return 1
	if [ -z "$line" ]; then KV_KEY=""; return 0; fi
	key=${line%%=*}
	b64=${line#*=}
	case "$b64" in
	*[!A-Za-z0-9+/=]*) json_fail '配置编码错误'; exit 1 ;;
	esac
	KV_VAL=$(printf '%s' "$b64" | base64 -d 2>/dev/null) || { json_fail '配置解码失败'; exit 1; }
	[ "${#KV_VAL}" -le "$CONFIG_VALUE_MAX" ] || { json_fail '配置内容过大'; exit 1; }
	KV_KEY=$key
	return 0
}

# 设置项读取：在纯解码上拒绝 webui_* 键（须走专用子命令）。
read_kv_b64() {
	read_kv_b64_raw || return 1
	case "$KV_KEY" in
	webui_*) json_fail '外部访问配置请用专用接口修改'; exit 1 ;;
	esac
	return 0
}

# 名单校验（每行一个服务名）：输出首个非法名（空=全部合法）。
validate_name_list() {
	printf '%s\n' "$1" | awk '{ gsub(/^[[:space:]]+|[[:space:]]+$/, ""); if ($0 != "" && $0 !~ /^[A-Za-z0-9._-]+$/) { print $0; exit } }'
}

# 服务行校验：合法输出空，非法输出首个非法行号（saveservices 指明行号共用）。
# 单次 awk 完成全部校验；内存 7 段 name|port|note|auto|cmd|end_cmd|cfg，字段内管道符以 \x7c 存储。
validate_rows() {
	awk '
	function valid_name(s) { return s ~ /^[A-Za-z0-9._-]+$/ }
	function valid_cfg(s) {
		if (s == "") return 1
		if (length(s) > 1024) return 0
		if (s ~ /^\// || s ~ /\/$/) return 0
		if (s ~ /(^|\/)\.\.?(\/|$)/) return 0
		if (s ~ /\/\//) return 0
		if (s ~ /[[:cntrl:]]/) return 0
		if (index(s, "|") > 0) return 0
		return 1
	}
	BEGIN { FS = "|" }
	{
		if ($0 == "") next
		r++
		if (r > 500) { printf "%s", r; exit }
		if (NF != 7) { printf "%s", r; exit }
		name = $1; port = $2; note = $3; auto = $4; cmd = $5; endcmd = $6; cfg = $7
		if (!valid_name(name)) { printf "%s", r; exit }
		if (cmd == "") { printf "%s", r; exit }
		if (auto != "true" && auto != "false") { printf "%s", r; exit }
		if (index(port, "|") > 0) { printf "%s", r; exit }
		if (length(port) > 32) { printf "%s", r; exit }
		if (index(cmd, "|") > 0) { printf "%s", r; exit }
		if (length(cmd) > 8192) { printf "%s", r; exit }
		if (!valid_cfg(cfg)) { printf "%s", r; exit }
		if (index(note, "|") > 0 || length(note) > 512) { printf "%s", r; exit }
		if (length(endcmd) > 4096) { printf "%s", r; exit }
	}
	'
}

clear_log() {
	local name=$1
	valid_name "$name" || return 1
	: > "$LOG_DIR/$name.log"
}

# 行列表 -> JSON 对象数组：单个 awk 完成转义与状态注入，避免逐字段 fork。
# $1=运行名单（经 ENVIRON 传入） $2=输出头部(1/0) $3=boot_id $4=server_dir $5=全部 root(1/0) $6=termux root 名单；
# 行列表从 stdin 读；两类内存统一 7 段 name|port|note|auto|cmd|end_cmd|cfg，输出基础项 name/port/status/root/cfg/auto。
rows_to_json() {
	RUNSET=$1 HEAD=$2 BOOT_ID=$3 SERVER_DIR_V=$4 ROOT_ALL=$5 ROOTS=$6 awk "$AWK_ESC"'
BEGIN {
	FS = "|"; runset = ENVIRON["RUNSET"]
	if (ENVIRON["HEAD"] == "1")
		printf "{\"boot_id\":\"%s\",\"server_dir\":\"%s\",\"termux_services\":[", esc(ENVIRON["BOOT_ID"]), esc(ENVIRON["SERVER_DIR_V"])
	rootall = ENVIRON["ROOT_ALL"] == "1"
	roots = "\n" ENVIRON["ROOTS"] "\n"
}
$1 != "" {
	st = index("\n" runset "\n", "\n" $1 "\n") > 0 ? "running" : "stopped"
	root = (rootall || index(roots, "\n" $1 "\n") > 0) ? "true" : "false"
	if (n++) printf ","
	printf "{\"name\":\"%s\",\"port\":\"%s\",\"status\":\"%s\",\"root\":%s,\"cfg\":\"%s\",\"auto\":\"%s\"}", esc($1), esc($2), st, root, esc($7), ($4 == "true" ? "true" : "false")
}
'
}

api_get_status() {
	local runset boot_id
	load_cfg_sh
	# 批量检测全部服务运行状态（单次遍历 pid 文件），避免逐服务 fork
	runset=$(compute_runset)
	boot_id=""
	if [ -r "$BOOTID_FILE" ]; then read -r boot_id < "$BOOTID_FILE" || true; fi
	# boot_id/server_dir 的转义并进首段的 rows_to_json awk，省两次独立 enc_js fork
	rows_to_json "$runset" 1 "$boot_id" "$SERVER_DIR" 0 "$TERMUX_ROOT_NAMES" <<EOF
$TERMUX_SERVICES
EOF
	printf '],"binary_services":['
	rows_to_json "$runset" 0 "" "" 1 "" <<EOF
$BINARY_SERVICES
EOF
	printf ']}\n'
}

# 单服务详情：运行时长 + 启动/收尾命令与备注（status 列表只带基础项，展开时按需查询；进程读取瞬间死亡回 0）。
api_get_detail() {
	local name=$1 pid info row _kind cmd="" endcmd="" note="" json_cmd json_end json_note
	valid_name "$name" || { printf '{"uptime":0,"cmd":"","endcmd":"","note":""}\n'; return 0; }
	load_cfg_sh
	info=$(find_service_row "$name") && {
		IFS='|' read -r _kind row <<EOF
$info
EOF
		IFS='|' read -r _nm _pt note _au cmd endcmd _cfg <<EOF
$row
EOF
	}
	json_cmd=$(printf '%s' "$cmd" | enc_js)
	json_end=$(printf '%s' "$endcmd" | enc_js)
	json_note=$(printf '%s' "$note" | enc_js)
	pid=$(pidfile_alive "$RUNDIR/$name.pid") || { printf '{"uptime":0,"cmd":"%s","endcmd":"%s","note":"%s"}\n' "$json_cmd" "$json_end" "$json_note"; return 0; }
	printf '{"uptime":%s,"cmd":"%s","endcmd":"%s","note":"%s"}\n' "$(proc_uptime_secs "$pid")" "$json_cmd" "$json_end" "$json_note"
}

# 资源占用：按运行中服务的进程组（leader pid）聚合 CPU/内存（采样详见 pgroup_usage_lines）。
api_get_usage() {
	local pairs
	load_cfg_sh
	# pid 文件活=在运行（与 compute_runset 同一判定原语），顺带取 leader pid，免二遍探测
	pairs=$(collect_running_pairs)
	[ -n "$pairs" ] || { printf '{"services":[]}\n'; return 0; }
	printf '{"services":['
	pgroup_usage_lines "$pairs" | awk "$AWK_ESC"'
	{
		if (NF < 5) next
		if (n++) printf ","
		printf "{\"type\":\"%s\",\"name\":\"%s\",\"pid\":%s,\"cpu\":\"%s\",\"ram\":%s}", esc($1), esc($2), $3, esc($4), $5
	}
	'
	printf ']}\n'
}

# 查服务行：输出 kind|row（termux 优先，与旧逻辑一致）；未配置返回 1。
find_service_row() {
	local name=$1 row
	row=$(pick_termux "$name")
	[ -n "$row" ] && { printf 'termux|%s\n' "$row"; return 0; }
	row=$(pick_binary "$name")
	[ -n "$row" ] && { printf 'binary|%s\n' "$row"; return 0; }
	return 1
}

api_start_service() {
	local type=$1 name=$2 found kind row port note auto cmd endcmd cfg
	valid_name "$name" || { json_fail '名称不合法'; exit 0; }
	load_cfg_sh
	case "$type" in termux|auto|binary) ;; *) json_fail '不支持的服务类型'; exit 0 ;; esac
	found=$(find_service_row "$name")
	if [ -z "$found" ]; then
		if [ "$type" = termux ]; then
			json_fail '未在 Termux 服务中找到该名称'
		else
			json_fail '未在二进制服务中找到该名称'
		fi
		exit 0
	fi
	IFS='|' read -r kind row <<EOF
$found
EOF
	IFS='|' read -r _ port note auto cmd endcmd cfg <<EOF
$row
EOF
	stop_svc "$name"
	if launch_svc "$kind" "$name" "$cmd"; then
		json_ok
	else
		if [ "$kind" = termux ]; then
			json_fail '启动失败（可能是 Termux 目录不存在或命令错误）'
		else
			json_fail '启动失败（服务目录不存在或命令错误）'
		fi
	fi
	exit 0
}

api_stop_service() {
	local name=$1
	valid_name "$name" || { json_fail '名称不合法'; exit 0; }
	stop_svc "$name"
	json_ok
}

# ---------- 二进制更新 ----------
# 更新条目 JSON：$1=条目行（10 段） $2=has_update（true/false，调用方用 ver_cmp 算）。
update_entry_json() {
	printf '%s' "$1" | awk -v has="$2" "$AWK_ESC"'
	BEGIN { FS = "|" }
	{
		printf "%s{\"name\":\"%s\",\"repo\":\"%s\",\"asset\":\"%s\",\"target\":\"%s\",\"mode\":\"%s\",\"svc\":\"%s\",\"ins_ver\":\"%s\",\"vercmd\":\"%s\",\"update_ver\":\"%s\",\"auto\":\"%s\",\"has_update\":%s}",
			(n++ ? "," : ""), esc($1), esc($2), esc($3), esc($4), esc($5), esc($6), esc($7), esc($8), esc($9), esc($10), has
	}'
}

# 更新条目数组体（[...]，无尾换行）；调用方须先 load_cfg_sh、load_update_conf。
updates_items_json() {
	printf '['
	local line first=1 name _repo _asset target _mode _svc ins vercmd update_ver _auto has
	while IFS= read -r line; do
		[ -n "$line" ] || continue
		IFS='|' read -r name _repo _asset target _mode _svc ins vercmd update_ver _auto <<UEOF
$line
UEOF
		has=false
		if [ -n "$update_ver" ]; then
			if [ -z "$ins" ] || [ "$(ver_cmp "$update_ver" "$ins")" -gt 0 ]; then
				has=true
			fi
		fi
		[ "$first" -eq 0 ] && printf ','
		first=0
		update_entry_json "$line" "$has"
	done <<EOF
$UPDATE_ENTRIES
EOF
	printf ']'
}

# 读更新条目列表（getupdates）。
# 条目缺已装版本时顺手实测一次并回写（首次加载即显示版本，无需先点检查）。
api_get_updates() {
	load_cfg_sh
	load_update_conf
	printf '{"success":true,"items":'
	updates_items_json
	printf '}\n'
}

# 保存更新条目（saveupdates）：stdin 读 key=BASE64 行，只接受 update_entries。
api_save_updates() {
	local provided= val bad name svc miss=""
	load_cfg_sh
	load_update_conf
	while read_kv_b64; do
		[ -n "$KV_KEY" ] || continue
		case "$KV_KEY" in
		update_entries) ;;
		*) json_fail '未知配置键'; exit 1 ;;
		esac
		provided=1
		val=$KV_VAL
	done
	[ -n "$provided" ] || { json_fail '配置内容为空'; exit 1; }
	bad=$(printf '%s\n' "$val" | validate_update_rows)
	[ -z "$bad" ] || { json_fail '更新配置格式错误（第 %s 行）' "$bad"; exit 1; }
	# 关联服务必须存在于二进制服务列表（软引用失效则拒绝写入）
	printf '%s\n' "$val" | while IFS='|' read -r name _repo _asset _target _mode svc _ins _vc _uv; do
		[ -n "$svc" ] || continue
		printf '%s\n' "$BINARY_SERVICES" | awk -F'|' -v n="$svc" '$1 == n { found = 1; exit } END { exit !found }' || {
			printf '%s' "$svc" > "$RUNDIR/.upd_missing.$$"
			exit 0
		}
	done
	if [ -f "$RUNDIR/.upd_missing.$$" ]; then
		miss=$(cat "$RUNDIR/.upd_missing.$$" 2>/dev/null)
		rm -f "$RUNDIR/.upd_missing.$$"
		json_fail '关联的二进制服务不存在：%s' "$miss"
		exit 1
	fi
	UPDATE_ENTRIES="$val"
	write_update_conf || { json_fail '配置写入失败'; exit 1; }
	json_ok
}

# 检查更新（updatecheck）：后台拉起 updater.sh check 立即返回。
# 探测要逐条目联网（单条 curl 最长 300s），同步执行会把 manager 通道的同步 XHR 卡死——
# 前端只负责拉起与轮询 updatestatus，结果由 check 写回 update.conf（update_ver/ins_ver），
# 完成后前端 getupdates 即可拿到 has_update（不联网）。
api_update_check() {
	load_cfg_sh
	load_update_conf
	[ -n "$UPDATE_ENTRIES" ] || { json_fail '没有配置任何更新条目'; exit 0; }
	if pidfile_alive "$UPDATE_PID" >/dev/null; then
		json_fail '已有更新任务在运行，请稍后再试'
		exit 0
	fi
	setsid sh "$MODDIR/updater.sh" check </dev/null >>"$UPDATE_LOG" 2>&1 &
	json_ok
}

# 更新任务状态（updatestatus）：前端据此把「更新」按钮切「暂停」。
api_update_status() {
	# 高频轮询只读锁文件，不做全量配置加载（pidfile_alive 只依赖 lib 常量）
	if pidfile_alive "$UPDATE_PID" >/dev/null; then
		printf '{"success":true,"running":true}\n'
	else
		printf '{"success":true,"running":false}\n'
	fi
}

# 停止更新任务（updatestop）：按 pid 文件杀整个进程组（下载/解包一并终止）。
api_update_stop() {
	load_cfg_sh
	if ! pidfile_alive "$UPDATE_PID" >/dev/null; then
		json_fail '没有正在运行的更新任务'
		exit 0
	fi
	kill_by_name update
	rm -f "$UPDATE_PID"
	log_append "$UPDATE_LOG" "$(ui_msg '更新已手动停止')"
	json_ok
}

# 拉起后台更新任务：$1=模式（one|all） $2=条目名。
api_update_start() {
	local mode=$1 name=$2
	load_cfg_sh
	case "$mode" in
	one)
		valid_name "$name" || { json_fail '名称不合法'; exit 0; }
		load_update_conf
		[ -n "$(pick_update_entry "$name")" ] || { json_fail '未找到更新条目：%s' "$name"; exit 0; }
		;;
	all) ;;
	*) json_fail '不支持的操作'; exit 0 ;;
	esac
	# 已有任务在跑则拒绝（避免并发改同一个文件）
	if pidfile_alive "$UPDATE_PID" >/dev/null; then
		json_fail '已有更新任务在运行，请稍后再试'
		exit 0
	fi
	# 后台执行：下载耗时，不能同步等（manager 通道是同步 XHR）
	if [ "$mode" = one ]; then
		setsid sh "$MODDIR/updater.sh" update "$name" </dev/null >>"$UPDATE_LOG" 2>&1 &
	else
		setsid sh "$MODDIR/updater.sh" updateall </dev/null >>"$UPDATE_LOG" 2>&1 &
	fi
	json_ok
}

api_get_logs() {
	local first=1 l n
	printf '{"logs":['
	for l in "$LOG_DIR"/*.log; do
		[ -f "$l" ] || continue
		n=$(basename "$l" .log)
		[ "$n" = supervisor ] && continue
		[ "$first" -eq 0 ] && printf ','
		first=0
		printf '"%s"' "$(printf '%s' "$n" | enc_js)"
	done
	printf ']}\n'
}

api_read_log() {
	# $1=日志名 $2=行数（默认 LOG_TAIL_DEFAULT，上限 LOG_TAIL_MAX；0=全文）。
	local name=$1 lines=${2:-$LOG_TAIL_DEFAULT} f
	valid_name "$name" || { printf '{"content":"","error":"%s"}\n' "$(printf '%s' "$(ui_msg '名称不合法')" | json_esc)"; exit 0; }
	is_int "$lines" || lines=500
	[ "$lines" -gt "$LOG_TAIL_MAX" ] && lines=$LOG_TAIL_MAX
	f="$LOG_DIR/$name.log"
	[ -f "$f" ] || { printf '{"content":"","error":"%s"}\n' "$(printf '%s' "$(ui_msg '日志文件不存在')" | json_esc)"; exit 0; }
	{
		printf '{"content":"'
		if [ "$lines" = 0 ]; then cat "$f"; else tail -n "$lines" "$f"; fi | base64 | tr -d '
'
		printf '"}\n'
	}
}

# 公开设置项 JSON 对象体（{...}，无尾换行）；settings_sep 失败返回 1。
settings_json_body() {
	settings_sep "$SETTING_PUBLIC_KEYS" || return 1
	settings_stream "$SETTING_PUBLIC_KEYS" "$SV_SEP" | awk -v sep="$SV_SEP" "$AWK_ESC"'function emit(k, v) { printf "%s\"%s\":\"%s\"", (n++ ? "," : ""), k, esc(v) }
BEGIN { printf "{" }'"$AWK_KV_STREAM"' END { printf "}" }'
}

# 设置页按需读：SETTING_PUBLIC_KEYS（SETTING_KEYS 去掉哈希与 Token）。
# 记录流交给单次 awk 输出 JSON，值含换行/引号也能按原样还原。
api_get_settings() {
	load_cfg_sh
	settings_json_body || { json_fail '配置编码错误'; exit 1; }
	printf '\n'
}

# 服务行 JSON 字段体（termux_services/binary_services，无外层花括号）。
services_json_fields() {
	printf '"termux_services":"'
	printf '%s' "$TERMUX_SERVICES" | enc_js
	printf '","binary_services":"'
	printf '%s' "$BINARY_SERVICES" | enc_js
	printf '"'
}

# 服务页按需读：两类服务行（内存 7 段，前端 parseRows 解析）。
api_get_services() {
	load_cfg_sh
	printf '{'
	services_json_fields
	printf ',"server_dir":"'
	printf '%s' "$SERVER_DIR" | enc_js
	printf '","sleep_interval":"'
	printf '%s' "$SLEEP_INTERVAL" | enc_js
	printf '"}\n'
}

# 功能设置页合并读（getfunc）：设置项 + 更新条目 + 两类服务一次返回。
api_get_func() {
	local settings
	load_cfg_sh
	settings=$(settings_json_body) || { json_fail '配置编码错误'; exit 1; }
	load_update_conf
	printf '{"success":true,"settings":%s,"items":' "$settings"
	updates_items_json
	printf ','
	services_json_fields
	printf '}\n'
}

# 清单路径与状态文件：kind=service|runtime，互不共享锁与状态。
binlist_vars() {
	local kind=${1:-service}
	case "$kind" in
	runtime)
		BL_KIND=runtime; BL_CACHE="$GITHUB_RUNTIME_CACHE"; BL_TAG=runtime; BL_FETCHER=github_fetch_runtime ;;
	*)
		kind=service; BL_KIND=service; BL_CACHE="$GITHUB_SOURCE_CACHE"; BL_TAG=binlist; BL_FETCHER=github_fetch_source ;;
	esac
	BL_PID="$RUNDIR/binlist_$kind.pid"
	BL_JOB_FILE="$RUNDIR/binlist_$kind.job"
	BL_STATUS_FILE="$RUNDIR/binlist_$kind.status"
}

binlist_write_status() {
	local file=$1 job=$2 state=$3 timeout=$4 err=$5 esc tmp
	esc=$(printf '%s' "$err" | enc_js)
	tmp="${file}.tmp.$$"
	mkdir -p "${file%/*}" 2>/dev/null
	if printf '{"job":"%s","state":"%s","timeout":%s,"error":"%s"}\n' "$job" "$state" "$timeout" "$esc" > "$tmp" 2>/dev/null && mv -f "$tmp" "$file" 2>/dev/null; then
		return 0
	fi
	rm -f "$tmp" 2>/dev/null
	return 1
}

# 资源清单本地读取（binlist [service|runtime]）：只读 run/cache 缓存，不访问网络。
# 管理器同步 exec 只返回输出的最后一行（libsu fastCmd），因此清单必须压成单行 JSON 输出。
api_get_binlist() {
	local kind=${1:-service} cache out list
	case "$kind" in
	runtime) cache="$GITHUB_RUNTIME_CACHE" ;;
	*) cache="$GITHUB_SOURCE_CACHE" ;;
	esac
	if [ -r "$cache" ] && github_source_json_valid "$cache"; then
		out=$(cat "$cache" 2>/dev/null)
		list=$(printf '%s' "$out" | tr -d '\n\r')
		printf '{"success":true,"cached":true,"list":%s}\n' "$list"
	else
		printf '{"success":true,"cached":false,"list":[]}\n'
	fi
}

# 后台刷新清单（binlistrefresh [service|runtime]）：立即返回并拉起后台任务；同类型任务不并发。
api_binlist_refresh() {
	local kind=${1:-service} job
	binlist_vars "$kind"
	mkdir -p "$LOG_DIR" 2>/dev/null
	[ -f "$LOG_DIR/bindl.log" ] || : > "$LOG_DIR/bindl.log" 2>/dev/null
	if pidfile_alive "$BL_PID" >/dev/null; then
		job=""
		[ -r "$BL_JOB_FILE" ] && { IFS= read -r job < "$BL_JOB_FILE" || [ -n "$job" ]; }
		printf '{"success":true,"running":true,"job":"%s"}\n' "$job"
		return 0
	fi
	job="$(date '+%s')-$$"
	printf '%s\n' "$job" > "$BL_JOB_FILE" 2>/dev/null || { json_fail '写入失败'; return 0; }
	binlist_write_status "$BL_STATUS_FILE" "$job" starting false "" || { json_fail '写入失败'; return 0; }
	if command -v setsid >/dev/null 2>&1; then
		setsid sh "$MODDIR/action.sh" binlistjob "$BL_KIND" "$job" </dev/null >>"$LOG_DIR/bindl.log" 2>&1 &
	else
		sh "$MODDIR/action.sh" binlistjob "$BL_KIND" "$job" </dev/null >>"$LOG_DIR/bindl.log" 2>&1 &
	fi
	printf '{"success":true,"running":true,"job":"%s"}\n' "$job"
}

# 清单刷新状态（binliststatus [service|runtime]）：高频轮询只读本地状态文件。
api_binlist_status() {
	local kind=${1:-service} job="" body=""
	binlist_vars "$kind"
	if pidfile_alive "$BL_PID" >/dev/null; then
		[ -r "$BL_JOB_FILE" ] && { IFS= read -r job < "$BL_JOB_FILE" || [ -n "$job" ]; }
		printf '{"success":true,"running":true,"job":"%s","state":"running","timeout":false,"error":""}\n' "$job"
		return 0
	fi
	if [ -r "$BL_STATUS_FILE" ]; then
		IFS= read -r body < "$BL_STATUS_FILE" || [ -n "$body" ]
		case "$body" in
		'{'*'}')
			body=${body#?}
			printf '{"success":true,"running":false,%s\n' "$body"
			return 0
			;;
		esac
	fi
	printf '{"success":true,"running":false,"job":"","state":"idle","timeout":false,"error":""}\n'
}

# 清单后台刷新任务（内部命令 binlistjob <kind> <job>）：拉取成功后变化才写缓存，结果写状态文件。
api_binlist_job() {
	local kind=${1:-service} job=$2
	binlist_vars "$kind"
	case "$job" in ''|*[!A-Za-z0-9._-]*) return 0 ;; esac
	load_cfg_sh
	local label out err state errmsg timeout=false tmpdir tmp cache
	if [ "$BL_KIND" = runtime ]; then label=$(ui_msg '运行环境'); else label=$(ui_msg '服务'); fi
	if pidfile_alive "$BL_PID" >/dev/null; then
		log_append "$LOG_DIR/bindl.log" "$(ui_msg '已有清单刷新任务在运行，本次跳过')"
		return 0
	fi
	rm -f "$BL_PID" 2>/dev/null
	if ! printf '%s\n' "$$" > "$BL_PID" 2>/dev/null; then
		binlist_write_status "$BL_STATUS_FILE" "$job" failed false "$(ui_msg '写入失败')"
		return 0
	fi
	tmpdir="$RUNDIR/cache/tmp.$$"
	rm -rf "$tmpdir" 2>/dev/null
	if ! mkdir -p "$tmpdir" 2>/dev/null; then
		binlist_write_status "$BL_STATUS_FILE" "$job" failed false "$(ui_msg '写入失败')"
		rm -f "$BL_PID" 2>/dev/null
		return 0
	fi
	if out=$("$BL_FETCHER" "$tmpdir" 5 10); then
		if [ -r "$BL_CACHE" ] && printf '%s\n' "$out" | cmp -s - "$BL_CACHE" 2>/dev/null; then
			state=unchanged
		else
			mkdir -p "${BL_CACHE%/*}" 2>/dev/null
			tmp="$BL_CACHE.tmp.$$"
			if printf '%s\n' "$out" > "$tmp" 2>/dev/null && mv -f "$tmp" "$BL_CACHE" 2>/dev/null; then
				state=updated
			else
				rm -f "$tmp" 2>/dev/null
				state=failed
				errmsg=$(ui_msg '写入失败')
				log_append "$LOG_DIR/bindl.log" "$(ui_msg '获取%s清单失败：%s' "$label" "$errmsg")"
			fi
		fi
	else
		err=""
		[ -r "$tmpdir/$BL_TAG.err" ] && { IFS= read -r err < "$tmpdir/$BL_TAG.err" || [ -n "$err" ]; }
		[ -n "$err" ] || err=$(ui_msg '未知错误')
		[ -f "$tmpdir/$BL_TAG.timeout" ] && timeout=true
		state=failed
		errmsg=$err
		if [ -r "$BL_CACHE" ] && github_source_json_valid "$BL_CACHE"; then
			if [ "$timeout" = true ]; then
				log_append "$LOG_DIR/bindl.log" "$(ui_msg '在线获取%s清单超时，已使用缓存清单' "$label")"
			else
				log_append "$LOG_DIR/bindl.log" "$(ui_msg '在线获取%s清单失败（%s），已使用缓存清单' "$label" "$err")"
			fi
		else
			log_append "$LOG_DIR/bindl.log" "$(ui_msg '获取%s清单失败：%s' "$label" "$err")"
		fi
	fi
	rm -rf "$tmpdir" 2>/dev/null
	binlist_write_status "$BL_STATUS_FILE" "$job" "$state" "$timeout" "$errmsg"
	rm -f "$BL_PID" 2>/dev/null
	return 0
}

# 下载前检查（bincheck <name> [service|runtime]）：目标目录是否已存在。
api_bin_check() {
	local name=$1 kind=${2:-service} exists=false dir
	load_cfg_sh
	case "$name" in ''|.|..) json_fail '名称不合法'; return 0 ;; esac
	valid_name "$name" || { json_fail '名称不合法'; return 0; }
	[ "${#name}" -le 64 ] || { json_fail '名称不合法'; return 0; }
	case "$kind" in
	runtime) dir="$SERVER_DIR/runtime/$name" ;;
	service) dir="$SERVER_DIR/$name" ;;
	*) json_fail '参数不合法'; return 0 ;;
	esac
	[ -d "$dir" ] && exists=true
	printf '{"success":true,"exists":%s}\n' "$exists"
}

# 删除已下载资源（binremove <name> [service|runtime]）：服务删目录，运行环境删目录并清理 bin 下包装命令。
api_bin_remove() {
	local name=$1 kind=${2:-service} server_abs dir bindir f line match pid
	load_cfg_sh
	case "$name" in ''|.|..) json_fail '名称不合法'; return 0 ;; esac
	valid_name "$name" || { json_fail '名称不合法'; return 0; }
	[ "${#name}" -le 64 ] || { json_fail '名称不合法'; return 0; }
	case "$kind" in
	service|runtime) ;;
	*) json_fail '参数不合法'; return 0 ;;
	esac
	if pidfile_alive "$RUNDIR/bindl.pid" >/dev/null; then
		json_fail '已有下载任务在运行，请稍后再试'
		return 0
	fi
	if [ "$kind" = service ]; then
		pid=$(pidfile_alive "$RUNDIR/$name.pid" 2>/dev/null || true)
		if [ -n "$pid" ]; then
			json_fail '服务正在运行，请先停止服务再删除'
			return 0
		fi
	fi
	server_abs="$SERVER_DIR"
	case "$server_abs" in /*|[A-Za-z]:*) ;; *) server_abs=$(cd "$server_abs" 2>/dev/null && pwd) || server_abs="$SERVER_DIR" ;; esac
	mkdir -p "$LOG_DIR" 2>/dev/null
	[ -f "$LOG_DIR/bindl.log" ] || : > "$LOG_DIR/bindl.log" 2>/dev/null
	if [ "$kind" = runtime ]; then
		dir="$server_abs/runtime/$name"
		[ -d "$dir" ] || { json_fail '运行环境未安装'; return 0; }
		rm -rf "$dir" 2>/dev/null || { json_fail '删除运行环境失败'; return 0; }
		log_append "$LOG_DIR/bindl.log" "[$name] $(ui_msg '已删除运行环境：%s' "$dir")"
		bindir="$server_abs/bin"
		if [ -d "$bindir" ]; then
			for f in "$bindir"/*; do
				[ -f "$f" ] || continue
				match=0
				while IFS= read -r line || [ -n "$line" ]; do
					case "$line" in *"$server_abs/runtime/$name/"*) match=1; break ;; esac
				done < "$f"
				if [ "$match" = 1 ] && rm -f "$f" 2>/dev/null; then
					log_append "$LOG_DIR/bindl.log" "[$name] $(ui_msg '已删除命令：%s' "$f")"
				fi
			done
		fi
	else
		dir="$server_abs/$name"
		[ -d "$dir" ] || { json_fail '服务目录不存在'; return 0; }
		rm -rf "$dir" 2>/dev/null || { json_fail '删除服务目录失败'; return 0; }
		log_append "$LOG_DIR/bindl.log" "[$name] $(ui_msg '已删除服务目录：%s' "$dir")"
	fi
	json_ok
}

# 打开资源仓库（openrepo <owner/repo>）：校验后交给系统浏览器，不在 WebUI 内打开。
api_open_repo() {
	local repo=$1 owner name url
	IFS='/' read -r owner name <<EOF
$repo
EOF
	case "$owner" in ''|.|..) json_fail '仓库不合法'; return 0 ;; esac
	case "$name" in ''|.|..) json_fail '仓库不合法'; return 0 ;; esac
	case "$repo" in */*/*|*[!A-Za-z0-9._/-]*) json_fail '仓库不合法'; return 0 ;; esac
	[ "${#repo}" -le 128 ] || { json_fail '仓库不合法'; return 0; }
	url="https://github.com/$repo"
	/system/bin/am start -a android.intent.action.VIEW -d "$url" >/dev/null 2>&1
	json_ok
}

# 启动下载任务（bindownload <name> [service|runtime]）：后台拉起 bindl.sh，立即返回；单实例锁 run/bindl.pid。
api_bindownload() {
	local name=$1 kind=${2:-service} action
	load_cfg_sh
	case "$name" in ''|.|..) json_fail '名称不合法'; return 0 ;; esac
	valid_name "$name" || { json_fail '名称不合法'; return 0; }
	[ "${#name}" -le 64 ] || { json_fail '名称不合法'; return 0; }
	case "$kind" in
	service) action=download ;;
	runtime) action=download-runtime ;;
	*) json_fail '参数不合法'; return 0 ;;
	esac
	if pidfile_alive "$RUNDIR/bindl.pid" >/dev/null; then
		json_fail '已有下载任务在运行，请稍后再试'
		return 0
	fi
	mkdir -p "$LOG_DIR" 2>/dev/null
	[ -f "$LOG_DIR/bindl.log" ] || : > "$LOG_DIR/bindl.log" 2>/dev/null
	if command -v setsid >/dev/null 2>&1; then
		setsid sh "$MODDIR/bindl.sh" "$action" "$name" </dev/null >>"$LOG_DIR/bindl.log" 2>&1 &
	else
		sh "$MODDIR/bindl.sh" "$action" "$name" </dev/null >>"$LOG_DIR/bindl.log" 2>&1 &
	fi
	json_ok
}

# 下载任务状态（bindlstatus）：running + 当前任务名 + 任务类型（service|runtime）。
api_bindl_status() {
	local name="" kind="service"
	if pidfile_alive "$RUNDIR/bindl.pid" >/dev/null; then
		if [ -r "$RUNDIR/bindl.name" ]; then read -r name < "$RUNDIR/bindl.name" || true; fi
		if [ -r "$RUNDIR/bindl.kind" ]; then read -r kind < "$RUNDIR/bindl.kind" || true; fi
		case "$kind" in runtime) ;; *) kind=service ;; esac
		printf '{"success":true,"running":true,"name":"%s","kind":"%s"}\n' "$(printf '%s' "$name" | enc_js)" "$kind"
	else
		printf '{"success":true,"running":false,"name":"","kind":""}\n'
	fi
}

# 停止下载任务（bindlstop）：按 pid 文件杀进程组并写日志。
api_bindl_stop() {
	local name=""
	load_cfg_sh
	if ! pidfile_alive "$RUNDIR/bindl.pid" >/dev/null; then
		json_fail '没有正在运行的下载任务'
		return 0
	fi
	if [ -r "$RUNDIR/bindl.name" ]; then read -r name < "$RUNDIR/bindl.name" || true; fi
	kill_by_name bindl
	rm -f "$RUNDIR/bindl.pid" "$RUNDIR/bindl.name" "$RUNDIR/bindl.kind"
	rm -rf "$RUNDIR/bindl_tmp" 2>/dev/null
	printf '[%s] [%s] %s\n' "$(date '+%F %T')" "$name" "$(ui_msg '下载已手动停止')" >> "$LOG_DIR/bindl.log" 2>/dev/null
	json_ok
}

# ---------- 服务配置文件浏览 / 读写 ----------
# 只读接口错误响应（与 readlog 同风格）：{"error":"..."}
cfg_read_fail() {
	printf '{"error":"%s"}\n' "$(printf '%s' "$1" | json_esc)"
}

# 目录列表：$1=termux|binary $2=相对路径 base64（空=基准根目录）
# 返回 {"path":"rel","entries":[{"name":"...","type":"dir|file"},...]}（目录在前、文件在后，含隐藏项）
api_list_cfg() {
	local type=$1 rel_b64=$2 rel="" dirs_json="" files_json="" entries="" p name child real esc_name
	load_cfg_sh
	case "$type" in
	termux|binary) ;;
	*) cfg_read_fail "$(ui_msg '不支持的服务类型')"; return 0 ;;
	esac
	if [ -n "$rel_b64" ]; then
		case "$rel_b64" in
		*[!A-Za-z0-9+/=]*) cfg_read_fail "$(ui_msg '配置文件路径不合法')"; return 0 ;;
		esac
		rel=$(printf '%s' "$rel_b64" | base64 -d 2>/dev/null) || { cfg_read_fail "$(ui_msg '配置文件路径不合法')"; return 0; }
	fi
	if [ -n "$rel" ]; then
		valid_cfg_path "$rel" || { cfg_read_fail "$(ui_msg '配置文件路径不合法')"; return 0; }
	fi
	cfg_resolve_in_base "$type" "$rel"
	case "$?" in
	0) ;;
	1) cfg_read_fail "$(ui_msg '配置文件路径不合法')"; return 0 ;;
	2) cfg_read_fail "$(ui_msg '基准目录不存在')"; return 0 ;;
	*) cfg_read_fail "$(ui_msg '目录不存在')"; return 0 ;;
	esac
	rel=$CFG_REL_PATH
	[ -d "$CFG_REAL_PATH" ] || { cfg_read_fail "$(ui_msg '目录不存在')"; return 0; }
	for p in "$CFG_REAL_PATH"/* "$CFG_REAL_PATH"/.[!.]* "$CFG_REAL_PATH"/..?*; do
		[ -e "$p" ] || [ -L "$p" ] || continue
		name=${p##*/}
		case "$name" in *'|'*|*'
'*) continue ;; esac
		if [ -n "$rel" ]; then child="$rel/$name"; else child=$name; fi
		valid_cfg_path "$child" || continue
		if [ -L "$p" ]; then
			real=$(cfg_realpath "$p") || continue
			cfg_path_in_base "$CFG_BASE_REAL" "$real" || continue
		else
			real=$p
		fi
		if [ -d "$real" ]; then
			esc_name=$(printf '%s' "$name" | enc_js)
			[ -n "$dirs_json" ] && dirs_json="$dirs_json,"
			dirs_json="$dirs_json{\"name\":\"$esc_name\",\"type\":\"dir\"}"
		elif [ -f "$real" ]; then
			esc_name=$(printf '%s' "$name" | enc_js)
			[ -n "$files_json" ] && files_json="$files_json,"
			files_json="$files_json{\"name\":\"$esc_name\",\"type\":\"file\"}"
		fi
	done
	entries=$dirs_json
	if [ -n "$files_json" ]; then
		[ -n "$entries" ] && entries="$entries,"
		entries="$entries$files_json"
	fi
	printf '{"path":"%s","entries":[%s]}\n' "$(printf '%s' "$rel" | enc_js)" "$entries"
}

# 读配置文件：$1=termux|binary $2=服务名；路径从服务行 cfg 取，限制在基准目录内
api_read_cfg() {
	local type=$1 name=$2 row cfg size
	valid_name "$name" || { cfg_read_fail "$(ui_msg '名称不合法')"; return 0; }
	case "$type" in
	termux|binary) ;;
	*) cfg_read_fail "$(ui_msg '不支持的服务类型')"; return 0 ;;
	esac
	load_cfg_sh
	row=$(pick_kind_row "$type" "$name")
	[ -n "$row" ] || { cfg_read_fail "$(ui_msg '服务不存在')"; return 0; }
	cfg=$(row_cfg_field "$row")
	[ -n "$cfg" ] || { cfg_read_fail "$(ui_msg '未配置配置文件')"; return 0; }
	valid_cfg_path "$cfg" || { cfg_read_fail "$(ui_msg '配置文件路径不合法')"; return 0; }
	cfg_resolve_in_base "$type" "$cfg"
	case "$?" in
	0) ;;
	1) cfg_read_fail "$(ui_msg '配置文件路径不合法')"; return 0 ;;
	2) cfg_read_fail "$(ui_msg '基准目录不存在')"; return 0 ;;
	*) cfg_read_fail "$(ui_msg '文件不存在')"; return 0 ;;
	esac
	[ -f "$CFG_REAL_PATH" ] || { cfg_read_fail "$(ui_msg '不是普通文件')"; return 0; }
	[ -r "$CFG_REAL_PATH" ] || { cfg_read_fail "$(ui_msg '读取失败')"; return 0; }
	size=$(stat -c '%s' "$CFG_REAL_PATH" 2>/dev/null)
	case "$size" in ''|*[!0-9]*) cfg_read_fail "$(ui_msg '读取失败')"; return 0 ;; esac
	[ "$size" -le "$CFG_FILE_MAX" ] || { cfg_read_fail "$(ui_msg '文件超过 64KB')"; return 0; }
	printf '{"cfg":"%s","content":"' "$(printf '%s' "$cfg" | enc_js)"
	base64 < "$CFG_REAL_PATH" | tr -d '\n'
	printf '"}\n'
}

# 写配置文件：$1=termux|binary $2=服务名；stdin 读 content=<base64>，同目录临时文件原子替换并保留属主/权限
api_save_cfg() {
	local type=$1 name=$2 row cfg rc line b64 size dir tmp uid gid mode newsize running=false
	valid_name "$name" || { json_fail '名称不合法'; return 0; }
	case "$type" in
	termux|binary) ;;
	*) json_fail '不支持的服务类型'; return 0 ;;
	esac
	load_cfg_sh
	row=$(pick_kind_row "$type" "$name")
	[ -n "$row" ] || { json_fail '服务不存在'; return 0; }
	cfg=$(row_cfg_field "$row")
	[ -n "$cfg" ] || { json_fail '未配置配置文件'; return 0; }
	valid_cfg_path "$cfg" || { json_fail '配置文件路径不合法'; return 0; }
	cfg_resolve_in_base "$type" "$cfg"; rc=$?
	case "$rc" in
	0) ;;
	1) json_fail '配置文件路径不合法'; return 0 ;;
	2) json_fail '基准目录不存在'; return 0 ;;
	*) json_fail '文件不存在'; return 0 ;;
	esac
	[ -f "$CFG_REAL_PATH" ] || { json_fail '不是普通文件'; return 0; }
	size=$(stat -c '%s' "$CFG_REAL_PATH" 2>/dev/null)
	case "$size" in ''|*[!0-9]*) json_fail '读取失败'; return 0 ;; esac
	[ "$size" -le "$CFG_FILE_MAX" ] || { json_fail '文件超过 64KB'; return 0; }
	IFS= read -r line || [ -n "$line" ] || { json_fail '配置内容为空'; return 0; }
	case "$line" in content=*) b64=${line#content=} ;; *) json_fail '配置编码错误'; return 0 ;; esac
	case "$b64" in *[!A-Za-z0-9+/=]*) json_fail '配置编码错误'; return 0 ;; esac
	[ "${#b64}" -le "$CFG_B64_MAX" ] || { json_fail '文件超过 64KB'; return 0; }
	dir=$(dirname "$CFG_REAL_PATH")
	tmp="$dir/.svchub_cfg.$$"
	printf '%s' "$b64" | base64 -d > "$tmp" 2>/dev/null || { rm -f "$tmp"; json_fail '写入失败'; return 0; }
	newsize=$(stat -c '%s' "$tmp" 2>/dev/null)
	case "$newsize" in ''|*[!0-9]*) rm -f "$tmp"; json_fail '写入失败'; return 0 ;; esac
	if [ "$newsize" -gt "$CFG_FILE_MAX" ]; then
		rm -f "$tmp"
		json_fail '文件超过 64KB'
		return 0
	fi
	mode=$(stat -c '%a' "$CFG_REAL_PATH" 2>/dev/null)
	uid=$(stat -c '%u' "$CFG_REAL_PATH" 2>/dev/null)
	gid=$(stat -c '%g' "$CFG_REAL_PATH" 2>/dev/null)
	[ -n "$mode" ] && chmod "$mode" "$tmp" 2>/dev/null || true
	[ -n "$uid" ] && [ -n "$gid" ] && chown "$uid:$gid" "$tmp" 2>/dev/null || true
	mv -f "$tmp" "$CFG_REAL_PATH" 2>/dev/null || { rm -f "$tmp"; json_fail '写入失败'; return 0; }
	svc_running "$name" && running=true
	printf '{"success":true,"running":%s}\n' "$running"
}


# 测试运行命令：stdin 读 shell 文本逐行执行记日志（$1=termux 时注入 Termux 环境）。
# 高危命令（删根/格式化/写块设备/fork 炸弹）整单拒绝，防手滑。
api_run_cmd() {
	local mode=$1 runner=su env_prefix= body hit err
	load_cfg_sh
	body=$(cat)
	if [ "$mode" = termux ]; then
		runner="su $(termux_user_args)"
		env_prefix="$TERMUX_ENV cd $TERMUX_HOME;"
	fi
	hit=$(dangerous_line "$body")
	if [ -n "$hit" ]; then
		webui_log "$(ui_msg '高危命令已拦截：%s' "$hit")"
		err=$(printf '%s' "$hit" | cut -c1-60)
		json_fail '包含高危命令，已拒绝执行：%s' "$err"
		exit 0
	fi
	printf '%s\n' "$body" | run_lines "$LOG_DIR/run_test.log" "$([ "$mode" = termux ] && echo "$(ui_msg '(Termux 测试运行)')" || echo "$(ui_msg '(测试运行)')")" "$runner" "$env_prefix"
	json_ok
}

# 手动执行开机命令（复用开机同一 runner 记账；存量命令同样过高危拦截）。
api_exec_boot() {
	load_cfg_sh
	local hit err
	hit=$(dangerous_line "$BOOT_COMMANDS")
	if [ -n "$hit" ]; then
		webui_log "$(ui_msg '高危命令已拦截（开机命令）：%s' "$hit")"
		err=$(printf '%s' "$hit" | cut -c1-60)
		json_fail '开机命令包含高危命令，已拒绝执行：%s' "$err"
		exit 0
	fi
	printf '%s\n' "$BOOT_COMMANDS" | run_lines "$LOG_DIR/boot_commands.log" "$(ui_msg '开机命令(手动)')"
	json_ok
}

# 外部访问：开关启停 httpd，密码/Token 走专用子命令。
api_webui_enable() {
	load_cfg_sh
	if [ -f "$DISABLE_FILE" ]; then
		json_fail '模块已禁用，无法开启外部访问'
		exit 1
	fi
	# 默认哈希落盘（内存值首次调用时写回）
	if [ "$WEBUI_PASSWORD_HASH_NEED_SAVE" = "1" ]; then
		write_settings 2>/dev/null
		load_cfg_sh
	fi
	if [ -z "$WEBUI_PASSWORD_HASH" ]; then
		json_fail '请先设置密码'
		exit 1
	fi
	# 仍是默认密码时禁止开启外部访问（Magisk 默认开启的实例靠外部登录强制改密）
	if [ "$WEBUI_PASSWORD_DEFAULT" = "1" ]; then
		json_fail '请先修改默认密码'
		exit 1
	fi
	WEBUI_ENABLED=1
	write_settings || { json_fail '配置写入失败'; exit 1; }
	sh "$MODDIR/httpd.sh" start
	rc=$?
	if [ "$rc" -eq 0 ]; then
		webui_log "$(ui_msg '外部访问已开启')"
		json_ok
	else
		case "$rc" in
		2) json_fail '未找到可用 busybox（含 httpd）' ;;
		3) json_fail '端口 %s 被占用' "$WEBUI_PORT" ;;
		5) json_fail 'api.cgi 无可执行权限，请重装模块' ;;
		*) json_fail 'httpd 启动失败，请查看 webui 日志' ;;
		esac
		exit 1
	fi
}

api_webui_disable() {
	load_cfg_sh
	WEBUI_ENABLED=0
	write_settings || { json_fail '配置写入失败'; exit 1; }
	if sh "$MODDIR/httpd.sh" stop >/dev/null 2>&1; then
		webui_log "$(ui_msg '外部访问已关闭')"
		json_ok
	else
		json_fail 'httpd 停止失败，进程仍存活，请查看 webui 日志'
		exit 1
	fi
}

# 设置密码：stdin 读 password/old（BASE64），已有哈希须验旧密码。
api_webui_set_password() {
	local line key b64 password="" old="" salt saved_hash saved_flag
	load_cfg_sh
	# 末行无尾随换行仍要处理（fetch body 无尾随换行，read 会返回非零）。
	while IFS= read -r line || [ -n "$line" ]; do
		[ -z "$line" ] && continue
		key=${line%%=*}
		b64=${line#*=}
		case "$key" in password|old) ;; *) json_fail '未知参数'; exit 1 ;; esac
		case "$b64" in
		*[!A-Za-z0-9+/=]*) json_fail '编码错误'; exit 1 ;;
		esac
		if [ "$key" = password ]; then
			password=$(printf '%s' "$b64" | base64 -d 2>/dev/null) || { json_fail '解码失败'; exit 1; }
		else
			old=$(printf '%s' "$b64" | base64 -d 2>/dev/null) || { json_fail '解码失败'; exit 1; }
		fi
	done
	[ "${#password}" -ge 6 ] || { json_fail '密码至少 6 位'; exit 1; }
	[ "${#password}" -le 256 ] || { json_fail '密码过长'; exit 1; }
	# 默认密码禁止回设：改密成功即视为完成首次改密
	[ "$password" = "$WEBUI_DEFAULT_PASSWORD" ] && { json_fail '不能使用默认密码'; exit 1; }
	if [ -n "$WEBUI_PASSWORD_HASH" ]; then
		webui_check_password "$old" "$WEBUI_PASSWORD_HASH" || { json_fail '旧密码错误'; exit 1; }
	fi
	salt=$(webui_gen_token | head -c 32)
	[ "${#salt}" -eq 32 ] || { json_fail '随机数生成失败'; exit 1; }
	WEBUI_PASSWORD_HASH=$(printf '%s' "$password" | webui_hash_password "$salt") || { json_fail '密码哈希失败'; exit 1; }
	[ -n "$WEBUI_TOKEN" ] || WEBUI_TOKEN=$(webui_gen_token) || { json_fail 'Token 生成失败'; exit 1; }
	WEBUI_PASSWORD_DEFAULT=0
	write_settings || { json_fail '配置写入失败'; exit 1; }
	# 落盘结果必须能用新密码验过，且默认密码标记已清零
	saved_hash=$(setting_file_get webui_password_hash)
	{ [ -n "$saved_hash" ] && webui_check_password "$password" "$saved_hash"; } || { webui_log "$(ui_msg '改密落盘校验失败：新密码哈希不匹配（回读长度 %s）' "${#saved_hash}")"; json_fail '配置写入校验不一致'; exit 1; }
	saved_flag=$(setting_file_get webui_password_default)
	[ "$saved_flag" = "0" ] || { webui_log "$(ui_msg '改密落盘校验失败：默认密码标记未清零（实际值 %s）' "$saved_flag")"; json_fail '配置写入校验不一致'; exit 1; }
	# 改密清全部会话，强制重登。
	rm -f "$WEBUI_SESS_DIR"/sess_* 2>/dev/null
	json_ok
}

# 轮换长期 Token（旧 Token 登录态全部失效）。
api_webui_regen_token() {
	load_cfg_sh
	WEBUI_TOKEN=$(webui_gen_token) || { json_fail 'Token 生成失败'; exit 1; }
	[ "${#WEBUI_TOKEN}" -eq 64 ] || { json_fail 'Token 生成失败'; exit 1; }
	write_settings || { json_fail '配置写入失败'; exit 1; }
	[ "$(setting_file_get webui_token)" = "$WEBUI_TOKEN" ] || { json_fail '配置写入校验不一致'; exit 1; }
	# Token 轮换同样清会话。
	rm -f "$WEBUI_SESS_DIR"/tsess_* 2>/dev/null
	printf '{"success":true,"token":"%s"}\n' "$WEBUI_TOKEN"
}

# 查询长期 Token 明文；$1=当前 Token 会话剩余天数（管理器通道无会话，留空）。
api_webui_token_show() {
	load_cfg_sh
	printf '{"success":true,"token":"%s","days":"%s"}\n' "$WEBUI_TOKEN" "${1:-}"
}

# 外部访问状态（轻量读取，不跑全量 load）。
api_webui_status() {
	local running=stopped enabled haspw mustchange mc
	svc_running httpd && running=running
	read -r enabled haspw mustchange <<EOF
$(webui_status_fast)
EOF
	[ "$mustchange" = 1 ] && mc=true || mc=false
	printf '{"success":true,"enabled":"%s","running":"%s","has_password":%s,"must_change_password":%s,"listen":"%s","port":%s,"sess_ttl":%s,"token_days":%s,"fail_max":%s,"fail_lock":%s}\n' \
		"$enabled" "$running" "$haspw" "$mc" "$WEBUI_LISTEN" "$WEBUI_PORT" "$SESS_TTL" "$TOKEN_DAYS" "$FAIL_MAX" "$FAIL_LOCK"
}

# 外部访问参数整数范围校验：$1=值 $2=下限 $3=上限（拒绝前导零防八进制与 JSON 非法，先限位数防比较溢出）。
webui_conf_num_ok() {
	case "$1" in ''|0?*|*[!0-9]*) return 1 ;; esac
	[ "${#1}" -le 7 ] && [ "$1" -ge "$2" ] && [ "$1" -le "$3" ]
}

# 恢复 web.conf 原快照并视情况拉回旧 httpd：$1=快照路径 $2=原文件存在(1/0) $3=拉起旧实例(1/0)；全部成功返回 0。
webui_conf_restore_prev() {
	local snap=$1 had_old=$2 restart_old=$3 ok=1
	if [ "$had_old" = "1" ]; then
		mv -f "$snap" "$WEB_CONF" 2>/dev/null || ok=0
	else
		rm -f "$WEB_CONF" 2>/dev/null || ok=0
		rm -f "$snap"
	fi
	load_web_conf
	if [ "$restart_old" = "1" ]; then
		sh "$MODDIR/httpd.sh" stop >/dev/null 2>&1
		sh "$MODDIR/httpd.sh" start >/dev/null 2>&1 || ok=0
	fi
	[ "$ok" = "1" ]
}

# 是否为可绑定的局域网 IPv4（排除空、回环、0.0.0.0 及前导零非法段）。
valid_lan_ipv4() {
	case "$1" in ''|127.*|0.0.0.0) return 1 ;; esac
	valid_webui_listen "$1"
}

# 从 stdin 逐行读候选地址，输出第一个合法局域网 IPv4；无则返回 1。
first_valid_lan_ipv4() {
	local cand
	while IFS= read -r cand || [ -n "$cand" ]; do
		if valid_lan_ipv4 "$cand"; then
			printf '%s\n' "$cand"
			return 0
		fi
	done
	return 1
}

# 探测本机局域网 IPv4 供外部访问监听地址下拉选择（只读，不修改配置）：按优先级依次回退。
api_webui_local_ip() {
	local ip=""
	if command -v ip >/dev/null 2>&1; then
		ip=$(ip route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<NF;i++) if($i=="src"){print $(i+1); exit}}' | first_valid_lan_ipv4)
		[ -n "$ip" ] || ip=$(ip -4 addr show scope global 2>/dev/null | awk '$1=="inet"{sub(/\/.*/,"",$2); print $2}' | first_valid_lan_ipv4)
	fi
	# PC 沙盒兜底：优先带默认网关的出口网卡（跳过 Host-Only 虚拟网卡），再退 ipconfig 列表
	if [ -z "$ip" ] && command -v ipconfig >/dev/null 2>&1; then
		if command -v powershell.exe >/dev/null 2>&1; then
			ip=$(powershell.exe -NoProfile -Command 'foreach($ni in [System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()){ $p=$ni.GetIPProperties(); if($p.GatewayAddresses.Count -gt 0){ foreach($ua in $p.UnicastAddresses){ if($ua.Address.AddressFamily -eq "InterNetwork" -and !$ua.Address.ToString().StartsWith("127.")){ $ua.Address.ToString(); break } } break } }' 2>/dev/null | tr -d '\r' | first_valid_lan_ipv4)
		fi
		[ -n "$ip" ] || ip=$(ipconfig 2>/dev/null | tr -d '\r' | sed -n 's/.*IPv4[^0-9]*\([0-9][0-9]*\(\.[0-9][0-9]*\)\{3\}\).*/\1/p' | first_valid_lan_ipv4)
	fi
	if [ -n "$ip" ]; then
		printf '{"success":true,"ip":"%s"}\n' "$ip"
	else
		json_fail '未获取到本机网卡 IP'
	fi
	return 0
}

# 保存 web.conf 六项（stdin 读 KEY=BASE64，未传键沿用现值）。
# 校验失败不写盘；开关开启且无 disable 标记时改监听/端口先停旧实例再写盘重开，失败回滚旧快照并拉起旧实例。
api_webui_conf_save() {
	local provided="" prev_listen prev_port want_port need_restart=false had_old=1
	local restarted=false rc=0 restart_flag=0 err_text=""
	local snap="$RUNDIR/web.conf.bak.$$"
	load_cfg_sh
	load_web_conf
	prev_listen=$WEBUI_LISTEN; prev_port=$WEBUI_PORT
	while read_kv_b64_raw; do
		[ -n "$KV_KEY" ] || continue
		case "$KV_KEY" in
		WEBUI_LISTEN) WEBUI_LISTEN=$KV_VAL ;;
		WEBUI_PORT) WEBUI_PORT=$KV_VAL ;;
		SESS_TTL) SESS_TTL=$KV_VAL ;;
		TOKEN_DAYS) TOKEN_DAYS=$KV_VAL ;;
		FAIL_MAX) FAIL_MAX=$KV_VAL ;;
		FAIL_LOCK) FAIL_LOCK=$KV_VAL ;;
		*) json_fail '未知配置键'; exit 1 ;;
		esac
		provided="$provided $KV_KEY"
	done
	[ -n "$provided" ] || { json_fail '配置内容为空'; exit 1; }
	valid_webui_listen "$WEBUI_LISTEN" || { json_fail '监听地址须为合法 IPv4（如 127.0.0.1 或 0.0.0.0）'; exit 1; }
	webui_conf_num_ok "$WEBUI_PORT" 1 65535 || { json_fail '端口须在 1~65535 之间'; exit 1; }
	webui_conf_num_ok "$SESS_TTL" 3600 "$SESS_TTL_MAX_DEF" || { json_fail '会话有效期须在 1~168 小时范围内'; exit 1; }
	webui_conf_num_ok "$TOKEN_DAYS" 1 365 || { json_fail 'Token 有效期须在 1~365 天之间'; exit 1; }
	webui_conf_num_ok "$FAIL_MAX" 1 100 || { json_fail '失败锁定次数须在 1~100 之间'; exit 1; }
	webui_conf_num_ok "$FAIL_LOCK" 10 86400 || { json_fail '锁定时长须在 10~86400 秒之间'; exit 1; }

	if [ "$WEBUI_ENABLED" = "1" ] && [ ! -f "$DISABLE_FILE" ] && \
	   { [ "$prev_listen" != "$WEBUI_LISTEN" ] || [ "$prev_port" != "$WEBUI_PORT" ]; }; then
		need_restart=true
		# 先停旧实例再写新端口，杜绝 supervisor 在新旧交替窗口按新端口误拉起；停不掉则不动盘
		sh "$MODDIR/httpd.sh" stop >/dev/null 2>&1 || { json_fail '停止外部访问失败，未修改配置'; exit 1; }
	fi
	[ "$need_restart" = "true" ] && restart_flag=1

	[ -f "$WEB_CONF" ] || had_old=0
	if [ "$had_old" = "1" ] && ! cp -p "$WEB_CONF" "$snap" 2>/dev/null; then
		if [ "$need_restart" = "true" ]; then sh "$MODDIR/httpd.sh" start >/dev/null 2>&1; fi
		json_fail '配置写入失败'
		exit 1
	fi

	if ! write_web_conf; then
		if webui_conf_restore_prev "$snap" "$had_old" "$restart_flag"; then
			webui_log "$(ui_msg '配置写入失败')"
			printf '{"success":false,"error":"%s","rolled_back":true}\n' "$(ui_msg '配置写入失败' | enc_js)"
		else
			webui_log "$(ui_msg '配置写入失败')"
			printf '{"success":false,"error":"%s","rolled_back":false}\n' "$(ui_msg '恢复原有配置失败，请查看 webui 日志' | enc_js)"
		fi
		exit 1
	fi

	if [ "$need_restart" = "true" ]; then
		sh "$MODDIR/httpd.sh" start >/dev/null 2>&1 || rc=$?
		if [ "$rc" -ne 0 ]; then
			want_port=$WEBUI_PORT
			if webui_conf_restore_prev "$snap" "$had_old" 1; then
				webui_log "$(ui_msg '外部访问参数已回滚：新配置启动失败（code=%s）' "$rc")"
				case "$rc" in
				3) err_text=$(ui_msg '端口 %s 被占用，已恢复原配置' "$want_port") ;;
				2) err_text=$(ui_msg '未找到可用 busybox（含 httpd）') ;;
				5) err_text=$(ui_msg 'api.cgi 无可执行权限，请重装模块') ;;
				*) err_text=$(ui_msg 'httpd 启动失败，已恢复原配置') ;;
				esac
				printf '{"success":false,"error":"%s","rolled_back":true}\n' "$(printf '%s' "$err_text" | enc_js)"
			else
				webui_log "$(ui_msg '外部访问参数回滚失败：新配置启动失败（code=%s），原配置恢复失败' "$rc")"
				printf '{"success":false,"error":"%s","rolled_back":false}\n' "$(ui_msg '恢复原有配置失败，请查看 webui 日志' | enc_js)"
			fi
			exit 1
		fi
		restarted=true
		webui_log "$(ui_msg '外部访问监听已更新：%s:%s' "$WEBUI_LISTEN" "$WEBUI_PORT")"
	else
		webui_log "$(ui_msg '外部访问参数已保存（会话 %ss / Token %s 天）' "$SESS_TTL" "$TOKEN_DAYS")"
	fi
	rm -f "$snap"
	printf '{"success":true,"restarted":%s}\n' "$restarted"
}

# 名单键校验并赋值：$1=key $2=值 $3=错误文案模板（非法直接 exit 1）。
apply_name_list() {
	local invalid err
	invalid=$(validate_name_list "$2")
	if [ -n "$invalid" ]; then
		err=$(printf '%s' "$invalid" | tr -d '\r' | cut -c1-60)
		json_fail "$3" "$err"
		exit 1
	fi
	setting_var_set "$1" "$2"
}

# 单键校验落盘：$1=key $2=解码值（非法直接 exit 1）。
cfg_apply_one() {
	local key=$1 val=$2 ssid_lines
	case "$key" in
	sleep_interval)
		[ -n "$val" ] || val=60
		is_int "$val" || { json_fail '间隔必须为数字'; exit 1; }
		[ "$val" -lt 10 ] && val=10
		[ "$val" -gt 86400 ] && val=86400
		setting_var_set sleep_interval "$val"
		;;
	server_dir|boot_commands)
		setting_var_set "$key" "$val"
		;;
	wifi_service_enabled)
		case "$val" in
		0|1)
			# 开关值实际变化才记日志，全量保存不刷屏
			[ "$WIFI_SERVICE_ENABLED" != "$val" ] && TOGGLE_LOG="$TOGGLE_LOG wifi_service_enabled=$val"
			setting_var_set wifi_service_enabled "$val"
			;;
		*) json_fail 'Wi-Fi 功能开关必须为 0 或 1'; exit 1 ;;
		esac
		;;
	wifi_service_names|wifi_service_names_off)
		apply_name_list "$key" "$val" 'Wi-Fi 服务名不合法: %s'
		;;
	wifi_ssids)
		# SSID 允中文/符号/emoji（| 与真换行由前端剔除），只限长度行数。
		if [ "${#val}" -gt 10000 ]; then
			json_fail 'Wi-Fi SSID 列表过长'
			exit 1
		fi
		ssid_lines=$(printf '%s\n' "$val" | grep -c '^' 2>/dev/null || true)
		if [ "$ssid_lines" -gt 100 ]; then
			json_fail 'Wi-Fi SSID 数量过多(最多100个)'
			exit 1
		fi
		setting_var_set wifi_ssids "$val"
		;;
	schedule_enabled)
		case "$val" in
		0|1)
			[ "$SCHEDULE_ENABLED" != "$val" ] && TOGGLE_LOG="$TOGGLE_LOG schedule_enabled=$val"
			setting_var_set schedule_enabled "$val"
			;;
		*) json_fail '定时功能开关必须为 0 或 1'; exit 1 ;;
		esac
		;;
	schedule_stop|schedule_start)
		if [ -n "$val" ]; then
			case "$val" in
			[0-2][0-9]:[0-5][0-9])
				[ "${val%%:*}" -le 23 ] 2>/dev/null || { json_fail '定时时间格式错误(HH:MM)'; exit 1; }
				;;
			*) json_fail '定时时间格式错误(HH:MM)'; exit 1 ;;
			esac
		fi
		setting_var_set "$key" "$val"
		;;
	screen_service_enabled)
		case "$val" in
		0|1)
			[ "$SCREEN_SERVICE_ENABLED" != "$val" ] && TOGGLE_LOG="$TOGGLE_LOG screen_service_enabled=$val"
			setting_var_set screen_service_enabled "$val"
			;;
		*) json_fail '亮屏启停开关必须为 0 或 1'; exit 1 ;;
		esac
		;;
	screen_service_names)
		apply_name_list "$key" "$val" '锁屏白名单服务名不合法: %s'
		;;
	screen_resume_names)
		apply_name_list "$key" "$val" '亮屏白名单服务名不合法: %s'
		;;
	termux_root_names)
		apply_name_list "$key" "$val" 'root 运行服务名不合法: %s'
		;;
	patrol_enabled)
		case "$val" in
		0|1)
			# 开关值实际变化才记日志，全量保存不刷屏
			[ "$PATROL_ENABLED" != "$val" ] && TOGGLE_LOG="$TOGGLE_LOG patrol_enabled=$val"
			setting_var_set patrol_enabled "$val"
			;;
		*) json_fail '巡检开关必须为 0 或 1'; exit 1 ;;
		esac
		;;
	wake_lock_enabled)
		case "$val" in
		0|1)
			# 内核不支持时拒绝开启：避免开关显示已开但实际无效
			if [ "$val" = "1" ] && ! wake_lock_supported; then
				json_fail '内核不支持唤醒锁或SELinux限制'
				exit 1
			fi
			[ "$WAKE_LOCK_ENABLED" != "$val" ] && TOGGLE_LOG="$TOGGLE_LOG wake_lock_enabled=$val"
			setting_var_set wake_lock_enabled "$val"
			;;
		*) json_fail '唤醒锁开关必须为 0 或 1'; exit 1 ;;
		esac
		;;
	language)
		case "$val" in
		zh|en)
			# 语言真变了才动 description 覆盖（免每次全量保存都 fork ksud）
			[ "$UI_LANG" != "$val" ] && LANG_DESC_CHANGED=1
			setting_var_set language "$val"
			;;
		*) json_fail '语言只支持 zh 或 en'; exit 1 ;;
		esac
		;;
	update_proxy_prefix)
		# 代理前缀：留空=直连；只接受 http(s) 开头；末尾无 / 自动补（拼接时依赖）
		case "$val" in
		'')
			setting_var_set update_proxy_prefix ""
			;;
		http://*|https://*)
			case "$val" in
			*/) setting_var_set update_proxy_prefix "$val" ;;
			*) setting_var_set update_proxy_prefix "$val/" ;;
			esac
			;;
		*) json_fail '代理前缀须以 http:// 或 https:// 开头'; exit 1 ;;
		esac
		;;
	update_check_interval)
		case "$val" in
		0|3600|86400|604800)
			setting_var_set update_check_interval "$val"
			;;
		*) json_fail '检查周期只支持关闭/一小时/一天/一周'; exit 1 ;;
		esac
		;;
	esac
}

# 写后自校验：回读 sleep_interval 一键探活（写盘失败/错位时该键必不一致）。
cfg_verify_written() {
	[ "$(setting_file_get sleep_interval)" = "$SLEEP_INTERVAL" ] || { json_fail '配置写入校验不一致'; exit 1; }
}

# 设置页按需保存：只接受 SETTING_KEYS（webui_* 直接拒），只写 setting.conf。
api_save_settings() {
	local provided= tkey tval tstate
	TOGGLE_LOG=""
	LANG_DESC_CHANGED=""
	load_cfg_sh
	while read_kv_b64; do
		[ -n "$KV_KEY" ] || continue
		word_in_set "$KV_KEY" "$SETTING_KEYS" || { json_fail '未知配置键'; exit 1; }
		cfg_apply_one "$KV_KEY" "$KV_VAL"
		provided="$provided $KV_KEY"
	done
	[ -n "$provided" ] || { json_fail '配置内容为空'; exit 1; }
	if [ "$SCHEDULE_ENABLED" = "1" ] && [ -n "$SCHEDULE_STOP" ] && [ "$SCHEDULE_STOP" = "$SCHEDULE_START" ]; then
		json_fail '停止时间与启动时间不能相同'
		exit 1
	fi
	write_settings || { json_fail '配置写入失败'; exit 1; }
	cfg_verify_written
	# 开关即时生效：写盘成功后立刻持锁/释放
	wake_lock_sync
	# 落盘成功后才记开关日志，避免写失败时日志与实际状态不一致
	for tkey in $TOGGLE_LOG; do
		tval=${tkey#*=}
		tkey=${tkey%%=*}
		[ "$tval" = 1 ] && tstate="$(ui_msg 开启)" || tstate="$(ui_msg 关闭)"
		case "$tkey" in
		patrol_enabled)         sup_log    "$(ui_msg '自动巡检已%s' "$tstate")" ;;
		wifi_service_enabled)   wifi_log   "$(ui_msg 'Wi-Fi 启停服务已%s' "$tstate")" ;;
		schedule_enabled)       sched_log  "$(ui_msg '定时启停服务已%s' "$tstate")" ;;
		screen_service_enabled) screen_log "$(ui_msg '亮屏启停服务已%s' "$tstate")" ;;
		wake_lock_enabled)      sup_log    "$(ui_msg '唤醒锁已%s' "$tstate")" ;;
		esac
	done
	# 语言本次有变：落盘成功后同步管理器 description 覆盖（KernelSU 生效，其他方案零操作）
	[ -n "$LANG_DESC_CHANGED" ] && desc_override_apply
	json_ok
}

# 服务页按需保存：只接受 termux_services|binary_services，只写 services.conf；非法整单拒绝并带行号。
api_save_services() {
	local provided= old_ts old_sv bad
	load_cfg_sh
	old_ts=$TERMUX_SERVICES
	old_sv=$BINARY_SERVICES
	while read_kv_b64; do
		[ -n "$KV_KEY" ] || continue
		case "$KV_KEY" in
		termux_services|binary_services) ;;
		*) json_fail '未知配置键'; exit 1 ;;
		esac
		bad=$(printf '%s\n' "$KV_VAL" | validate_rows)
		[ -z "$bad" ] || { json_fail '服务配置格式错误（第 %s 行）' "$bad"; exit 1; }
		if [ "$KV_KEY" = termux_services ]; then TERMUX_SERVICES=$KV_VAL; else BINARY_SERVICES=$KV_VAL; fi
		provided="$provided $KV_KEY"
	done
	[ -n "$provided" ] || { json_fail '配置内容为空'; exit 1; }
	write_services || { json_fail '配置写入失败'; exit 1; }
	stop_removed_services "$old_ts" "$TERMUX_SERVICES" "$old_sv" "$BINARY_SERVICES"
	# 二进制服务被删/改名后清理更新条目中的失效关联引用，免留孤儿（下次整单保存会被校验拒绝）
	load_update_conf
	update_prune_svc_refs
	json_ok
}

# 被 source 时只定义函数，不执行分发（api.cgi 同进程透传用）。
if [ -z "$ACTION_SOURCED" ]; then
case "$1" in
status)
	api_get_status
	;;svcusage)
	api_get_usage
	;;svcdetail)
	api_get_detail "$2"
	;;start)
	api_start_service "$2" "$3"
	;;
stop)
	api_stop_service "$2"
	;;
logs)
	api_get_logs
	;;
readlog)
	api_read_log "$2" "$3"
	;;
getsettings)
	api_get_settings
	;;
getservices)
	api_get_services
	;;
getfunc)
	api_get_func
	;;
binlist)
	api_get_binlist "$2"
	;;
binlistrefresh)
	api_binlist_refresh "$2"
	;;
binliststatus)
	api_binlist_status "$2"
	;;
binlistjob)
	api_binlist_job "$2" "$3"
	;;
bindownload)
	api_bindownload "$2" "$3"
	;;
bincheck)
	api_bin_check "$2" "$3"
	;;
binremove)
	api_bin_remove "$2" "$3"
	;;
bindlstatus)
	api_bindl_status
	;;
bindlstop)
	api_bindl_stop
	;;
openrepo)
	api_open_repo "$2"
	;;
savesettings)
	api_save_settings
	;;
saveservices)
	api_save_services
	;;
cfgls)
	api_list_cfg "$2" "$3"
	;;
cfgread)
	api_read_cfg "$2" "$3"
	;;
cfgsave)
	api_save_cfg "$2" "$3"
	;;
webuistart)
	api_webui_enable
	;;
webuistop)
	api_webui_disable
	;;
webuistatus)
	api_webui_status
	;;
webuiconfsave)
	api_webui_conf_save
	;;
webuilocalip)
	api_webui_local_ip
	;;
webuipasswd)
	api_webui_set_password
	;;
webuiregen)
	api_webui_regen_token
	;;
webuitoken)
	api_webui_token_show
	;;
execboot)
	api_exec_boot
	;;
runcmd)
	api_run_cmd
	;;
runcmdtermux)
	api_run_cmd termux
	;;
getupdates)
	api_get_updates
	;;
saveupdates)
	api_save_updates
	;;
updatecheck)
	api_update_check
	;;
updateone)
	api_update_start one "$2"
	;;
updateall)
	api_update_start all
	;;
updatestatus)
	api_update_status
	;;
updatestop)
	api_update_stop
	;;
clearlog)
	if clear_log "$2"; then json_ok; else json_fail '名称不合法'; fi
	;;
open)
	port=$2
	is_int "$port" || { json_fail '端口不合法'; exit 0; }
	[ "$port" -ge 1 ] 2>/dev/null && [ "$port" -le 65535 ] 2>/dev/null \
	|| { json_fail '端口超出范围'; exit 0; }
	/system/bin/am start -a android.intent.action.VIEW -d "http://127.0.0.1:$port" >/dev/null 2>&1
	json_ok
	;;
*)
	# Manager Action 入口：先立即巡检一轮（与周期巡检同一实现），再输出状态摘要
	if [ ! -f "$DISABLE_FILE" ]; then
		PATROL_BOOT=""
		PATROL_RESUME=""
		patrol_once manual
	fi
	[ -n "$LOAD_CFG_DONE" ] || load_cfg_sh
	pairs=$(collect_running_pairs)
	meta="$RUNDIR/.summary_meta.$$"
	: > "$meta"
	# 占用采样需约 1s 两轮 /proc 扫描，仅在有运行中服务时执行；同时换算各服务运行时长
	if [ -n "$pairs" ]; then
		pgroup_usage_lines "$pairs" | while IFS=' ' read -r ukind uname pid cpu ram; do
			[ -n "$uname" ] || continue
			uptime=$(proc_uptime_secs "$pid")
			printf '%s %s %s %s %s %s\n' "$ukind" "$uname" "$pid" "$cpu" "$ram" "$uptime" >> "$meta"
		done
	fi
	echo "$(ui_msg 'SvcHub 状态摘要')"
	echo "$(ui_msg '保活间隔: %ss | Termux 服务: %s | 二进制服务: %s' "$SLEEP_INTERVAL" "$(count_rows "$TERMUX_SERVICES")" "$(count_rows "$BINARY_SERVICES")")"
	echo "$(ui_msg '服务状态信息：PID | RAM | CPU | UPTIME')"
	printf '%s\n' "$(ui_msg 'Termux 服务:')"
	summary_print_services termux "$TERMUX_SERVICES" "$meta"
	printf '%s\n' "$(ui_msg '二进制服务:')"
	summary_print_services binary "$BINARY_SERVICES" "$meta"
	rm -f "$meta"
	exit 0
	;;
esac
fi
