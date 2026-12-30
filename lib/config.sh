# SvcHub 公共库：配置 schema 与读写（config/setting.conf 设置项 + config/services.conf 服务项 + config/web.conf）。

# 配置 schema 唯一定义：新增设置键需同步补全 setting_var_load / setting_var_set / action.sh cfg_apply_one 及前端字段。
# 序列化、重置、JSON 输出均按本清单自动跟随。
SETTING_KEYS='sleep_interval server_dir boot_commands wifi_service_enabled wifi_service_names wifi_service_names_off wifi_ssids schedule_enabled schedule_stop schedule_start screen_service_enabled screen_service_names screen_resume_names termux_root_names patrol_enabled wake_lock_enabled language webui_enabled webui_password_hash webui_password_default webui_token update_proxy_prefix update_check_interval'

# 对外公开键（去掉密码哈希、长期 Token、默认密码标志三个敏感键），供 api_get_settings 使用；纯 shell 过滤，零 fork。
SETTING_PUBLIC_KEYS=""
for _cfg_key in $SETTING_KEYS; do
	case "$_cfg_key" in
	webui_password_hash|webui_token|webui_password_default) ;;
	*) SETTING_PUBLIC_KEYS="${SETTING_PUBLIC_KEYS:+$SETTING_PUBLIC_KEYS }$_cfg_key" ;;
	esac
done
unset _cfg_key

# 读取设置项当前值到 SV_VALUE（纯 shell，无 fork）；未知键返回 1。
setting_var_load() {
	case "$1" in
	sleep_interval) SV_VALUE=$SLEEP_INTERVAL ;;
	server_dir) SV_VALUE=$SERVER_DIR ;;
	boot_commands) SV_VALUE=$BOOT_COMMANDS ;;
	wifi_service_enabled) SV_VALUE=$WIFI_SERVICE_ENABLED ;;
	wifi_service_names) SV_VALUE=$WIFI_SERVICE_NAMES ;;
	wifi_service_names_off) SV_VALUE=$WIFI_SERVICE_NAMES_OFF ;;
	wifi_ssids) SV_VALUE=$WIFI_SSIDS ;;
	schedule_enabled) SV_VALUE=$SCHEDULE_ENABLED ;;
	schedule_stop) SV_VALUE=$SCHEDULE_STOP ;;
	schedule_start) SV_VALUE=$SCHEDULE_START ;;
	screen_service_enabled) SV_VALUE=$SCREEN_SERVICE_ENABLED ;;
	screen_service_names) SV_VALUE=$SCREEN_SERVICE_NAMES ;;
	screen_resume_names) SV_VALUE=$SCREEN_RESUME_NAMES ;;
	termux_root_names) SV_VALUE=$TERMUX_ROOT_NAMES ;;
	patrol_enabled) SV_VALUE=$PATROL_ENABLED ;;
	wake_lock_enabled) SV_VALUE=$WAKE_LOCK_ENABLED ;;
	language) SV_VALUE=$UI_LANG ;;
	webui_enabled) SV_VALUE=$WEBUI_ENABLED ;;
	webui_password_hash) SV_VALUE=$WEBUI_PASSWORD_HASH ;;
	webui_password_default) SV_VALUE=$WEBUI_PASSWORD_DEFAULT ;;
	webui_token) SV_VALUE=$WEBUI_TOKEN ;;
	update_proxy_prefix) SV_VALUE=$UPDATE_PROXY_PREFIX ;;
	update_check_interval) SV_VALUE=$UPDATE_CHECK_INTERVAL ;;
	*) SV_VALUE=""; return 1 ;;
	esac
}

# 输出设置项当前值（测试/调试用；生产路径直接用 setting_var_load 免子 shell）。
setting_var_get() {
	setting_var_load "$1" || return 1
	printf '%s' "$SV_VALUE"
}

# 设置键赋值（加载与保存共用；未知键直接忽略）
setting_var_set() {
	case "$1" in
	sleep_interval) SLEEP_INTERVAL=$2 ;;
	server_dir) SERVER_DIR=$2 ;;
	boot_commands) BOOT_COMMANDS=$2 ;;
	wifi_service_enabled) WIFI_SERVICE_ENABLED=$2 ;;
	wifi_service_names) WIFI_SERVICE_NAMES=$2 ;;
	wifi_service_names_off) WIFI_SERVICE_NAMES_OFF=$2 ;;
	wifi_ssids) WIFI_SSIDS=$2 ;;
	schedule_enabled) SCHEDULE_ENABLED=$2 ;;
	schedule_stop) SCHEDULE_STOP=$2 ;;
	schedule_start) SCHEDULE_START=$2 ;;
	screen_service_enabled) SCREEN_SERVICE_ENABLED=$2 ;;
	screen_service_names) SCREEN_SERVICE_NAMES=$2 ;;
	screen_resume_names) SCREEN_RESUME_NAMES=$2 ;;
	termux_root_names) TERMUX_ROOT_NAMES=$2 ;;
	patrol_enabled) PATROL_ENABLED=$2 ;;
	wake_lock_enabled) WAKE_LOCK_ENABLED=$2 ;;
	language) UI_LANG=$2 ;;
	webui_enabled) WEBUI_ENABLED=$2 ;;
	webui_password_hash) WEBUI_PASSWORD_HASH=$2 ;;
	webui_password_default) WEBUI_PASSWORD_DEFAULT=$2 ;;
	webui_token) WEBUI_TOKEN=$2 ;;
	update_proxy_prefix) UPDATE_PROXY_PREFIX=$2 ;;
	update_check_interval) UPDATE_CHECK_INTERVAL=$2 ;;
	esac
}

# 生成随机分隔行：保证不出现在任何值里（纯 shell 检查，零 fork），结果写 SV_SEP。
settings_sep() {
	local keys=$1 sep conflict k
	sep="__SVCHUB_SEP_$$_${RANDOM}_${RANDOM}__"
	while :; do
		conflict=""
		for k in $keys; do
			setting_var_load "$k" || SV_VALUE=""
			case "$SV_VALUE" in *"$sep"*) conflict=1; break ;; esac
		done
		[ -z "$conflict" ] && break
		sep="${sep}x"
	done
	SV_SEP=$sep
}

# 输出记录流：分隔行 / 键 / 值行（原样，可含换行）…；与 AWK_KV_STREAM 配对。
settings_stream() {
	local keys=$1 sep=$2 k
	for k in $keys; do
		printf '%s\n%s\n' "$sep" "$k"
		setting_var_load "$k" || SV_VALUE=""
		printf '%s\n' "$SV_VALUE"
	done
	printf '%s\n' "$sep"
}

# 设置项写成 setting.conf（单行 KEY=转义值；原子替换，600 权限）。
# 值经记录流交给单次 awk 转义，不再靠“下一键前缀”猜多行值边界。
write_settings() {
	local tmp="$SETTING_FILE.tmp.$$.$RANDOM" rc
	mkdir -p "$CONFIG_DIR" 2>/dev/null
	settings_sep "$SETTING_KEYS" || return 1
	settings_stream "$SETTING_KEYS" "$SV_SEP" | awk -v sep="$SV_SEP" "$AWK_ESC"'function emit(k, v) { printf "%s=%s\n", k, esc(v) }'"$AWK_KV_STREAM" > "$tmp"
	rc=$?
	[ "$rc" -eq 0 ] || { rm -f "$tmp"; return 1; }
	chmod 600 "$tmp" && mv -f "$tmp" "$SETTING_FILE" || { rm -f "$tmp"; return 1; }
	LOAD_CFG_DONE=""
}

# 服务项写成 services.conf（统一 8 段 type|name|port|note|auto|cmd|end_cmd|cfg，先全部 termux 再 # binary + 全部 binary；原子替换）。
# 首行 # svc-v1.6.1 为格式标记（附段序与 \x7c=管道符说明）：旧格式读入补空/重排/转义后逐级迁移，写回即升级。
# 无参：直接从 load_cfg_sh 的 TERMUX_SERVICES / BINARY_SERVICES（内存统一 7 段 name|port|note|auto|cmd|end_cmd|cfg）读取。
write_services() {
	local tmp="$SERVICES_FILE.tmp"
	mkdir -p "$CONFIG_DIR" 2>/dev/null
	# 单次 awk 拼装：逐行加前缀、剔空行、补标记行
	TERMUX_SV=$TERMUX_SERVICES BINARY_SV=$BINARY_SERVICES awk '
	BEGIN {
		printf "# svc-v1.6.1 type|name|port|note|auto|cmd|end_cmd|cfg；\\x7c 代表管道符\n"
		n = split(ENVIRON["TERMUX_SV"], a, "\n")
		for (i = 1; i <= n; i++) if (a[i] != "") printf "termux|%s\n", a[i]
		printf "# binary\n"
		n = split(ENVIRON["BINARY_SV"], b, "\n")
		for (i = 1; i <= n; i++) if (b[i] != "") printf "binary|%s\n", b[i]
	}' > "$tmp" && mv -f "$tmp" "$SERVICES_FILE"
	LOAD_CFG_DONE=""
}

# ---------- 配置加载 ----------

# 读 setting.conf 到设置类全局变量（不碰服务行；含转义的值走 dec_js_rows 批量解码，免逐值 fork）。
# 格式契约：单行 KEY=value，等号两侧不得有空格（KEY 为小写下划线标识符，与各写入方一致），# 开头为注释行
load_settings() {
	local f="$SETTING_FILE" line k v CR
	CR=$(printf '\r')
	# 重置全部设置键（键清单唯一来源；language 清空后由 load_cfg_sh 归一为 zh）
	for k in $SETTING_KEYS; do
		setting_var_set "$k" ""
	done
	[ -f "$f" ] || return 0
	# 无转义值时零 fork：直接按行解析；有转义才起一次 awk 批量解码
	if grep -q '\\' "$f" 2>/dev/null; then
		dec_js_rows < "$f" > "$f.dec.$$"
		# NUL 分隔读 key/value；管道会让 while 进子 shell 丢赋值，故用临时文件
		while IFS= read -r -d '' k && IFS= read -r -d '' v; do
			setting_var_set "$k" "$v"
		done < "$f.dec.$$"
		rm -f "$f.dec.$$"
		return 0
	fi
	while IFS= read -r line || [ -n "$line" ]; do
		case "$line" in *"$CR") line=${line%"$CR"} ;; esac
		case "$line" in ''|'#'*) continue ;; esac
		k=${line%%=*}
		v=${line#*=}
		[ "$line" = "$k" ] && v=""
		setting_var_set "$k" "$v"
	done < "$f"
}

# 单键读 setting.conf（明文；不存在/无该键输出空）。
setting_file_get() {
	local key=$1 f="$SETTING_FILE" line k v CR
	CR=$(printf '\r')
	[ -f "$f" ] || return 0
	while IFS= read -r line || [ -n "$line" ]; do
		case "$line" in *"$CR") line=${line%"$CR"} ;; esac
		case "$line" in ''|'#'*) continue ;; esac
		k=${line%%=*}
		[ "$k" = "$key" ] || continue
		v=${line#*=}
		[ "$line" = "$k" ] && v=""
		case "$v" in *\\*) v=$(printf '%s' "$v" | dec_js) ;; esac
		printf '%s' "$v"
		return 0
	done < "$f"
}

# 校验后的行（7 段 name|port|note|auto|cmd|end_cmd|cfg）追加到对应内存变量；段数不足视为非法
append_row() {
	local rest=$2
	case "$rest" in
	*\|*\|*\|*\|*\|*\|*) : ;;
	*)
		if [ "$1" = termux ]; then
			sup_log "$(ui_msg 'services.conf 非法行(termux段数不足)：%s' "$rest")"
		else
			sup_log "$(ui_msg 'services.conf 非法行(binary段数不足)：%s' "$rest")"
		fi
		return 1
		;;
	esac
	if [ "$1" = termux ]; then
		if [ -n "$TERMUX_SERVICES" ]; then TERMUX_SERVICES="$TERMUX_SERVICES
$rest"; else TERMUX_SERVICES=$rest; fi
	else
		if [ -n "$BINARY_SERVICES" ]; then BINARY_SERVICES="$BINARY_SERVICES
$rest"; else BINARY_SERVICES=$rest; fi
	fi
}

# 读 services.conf 到 TERMUX_SERVICES / BINARY_SERVICES（去首段 type；非法行跳过记日志）。
# 首行 # svc-v1.6.1 为格式标记（各字段内 \x7c 代表管道符；auto 为 true/false）：
#   新 8 段 type|name|port|note|auto|cmd|end_cmd|cfg 原样入内存 7 段；
#   旧标记补空/重排并迁移 auto 值、把旧末段裸 | 转成 \x7c，写回自动升级。
# 旧格式行末段裸 | → \x7c 转义（仅迁移旧数据时按需调用，新格式不含裸 |）
enc_pipe_field() {
	case "$1" in
	*'|'*) printf '%s' "$1" | sed 's/|/\\x7c/g' ;;
	*) printf '%s' "$1" ;;
	esac
}
# 旧格式 auto 值迁移：start→true、stop→false（非法值保留，后续按 true 才启动）
migrate_auto() {
	case "$1" in
	start) printf 'true' ;;
	stop) printf 'false' ;;
	*) printf '%s' "$1" ;;
	esac
}
load_services() {
	local f="$SERVICES_FILE" line type rest name _r1 CR BOM TAB first fmt n1 n2 n3 n4 n5 n6 n7 au endcmd
	CR=$(printf '\r')
	BOM=$(printf '\357\273\277')
	TAB=$(printf '\t')
	TERMUX_SERVICES=""; BINARY_SERVICES=""
	[ -f "$f" ] || return 0
	fmt=""
	IFS= read -r first < "$f"
	case "$first" in *"$CR") first=${first%"$CR"} ;; esac
	case "$first" in "$BOM"*) first=${first#"$BOM"} ;; esac
	case "$first" in
	'# svc-v1.6.1'*) fmt=v161 ;;
	'# svc-v1.5.4'*) fmt=v154 ;;
	'# svc-v1.5.3'*) fmt=v153 ;;
	'# svc-v1.5.2'*) fmt=v152 ;;
	'# svc-v1.4.0'*) fmt=v14 ;;
	'# svc-v1.3.6'*) fmt=v136 ;;
	esac
	while IFS= read -r line || [ -n "$line" ]; do
		case "$line" in *"$CR") line=${line%"$CR"} ;; esac
		# 清行首 BOM/空格/Tab，否则 type 带前缀全量判非法
		case "$line" in "$BOM"*) line=${line#"$BOM"} ;; esac
		while :; do
			case "$line" in
			' '*|"$TAB"*) line=${line#?} ;;
			*) break ;;
			esac
		done
		case "$line" in ''|'#'*) continue ;; esac
		case "$line" in
		*'|'*) : ;;
		*) sup_log "$(ui_msg 'services.conf 非法行(无|分隔)：%s' "$line")"; continue ;;
		esac
		# heredoc read 切段（末变量保留原始分隔符）：裸竖线 ${var%%|*} 模式在设备 shell 返回空，会全量判非法
		IFS='|' read -r type rest <<SVCEOF
$line
SVCEOF
		case "$fmt" in
		v161)
			# 新 8 段：rest = name|port|note|auto|cmd|end_cmd|cfg（字段内管道符为 \x7c）
			;;
		v154)
			# v1.5.4：rest = name|port|note|auto|cmd|cfg|end_cmd（end_cmd 末段可含裸 |）
			IFS='|' read -r n1 n2 n3 n4 n5 n6 n7 <<SVCEOF
$rest
SVCEOF
			au=$(migrate_auto "$n4"); endcmd=$(enc_pipe_field "$n7")
			rest="$n1|$n2|$n3|$au|$n5|$endcmd|$n6"
			;;
		v153)
			# v1.5.3：rest = name|port|auto|cmd|cfg|note|end_cmd → 新顺序 name|port|note|auto|cmd|end_cmd|cfg
			IFS='|' read -r n1 n2 n3 n4 n5 n6 n7 <<SVCEOF
$rest
SVCEOF
			au=$(migrate_auto "$n3"); endcmd=$(enc_pipe_field "$n7")
			rest="$n1|$n2|$n6|$au|$n4|$endcmd|$n5"
			;;
		v152)
			# v1.5.2：rest = name|port|auto|cmd|cfg|end_cmd → 新顺序补空 note，end_cmd 在 cfg 前
			IFS='|' read -r n1 n2 n3 n4 n5 n6 <<SVCEOF
$rest
SVCEOF
			au=$(migrate_auto "$n3"); endcmd=$(enc_pipe_field "$n6")
			rest="$n1|$n2||$au|$n4|$endcmd|$n5"
			;;
		v14)
			# v1.4.0：rest = name|port|auto|cmd|end_cmd → 新顺序补空 note/cfg
			IFS='|' read -r n1 n2 n3 n4 n5 <<SVCEOF
$rest
SVCEOF
			au=$(migrate_auto "$n3"); endcmd=$(enc_pipe_field "$n5")
			rest="$n1|$n2||$au|$n4|$endcmd|"
			;;
		v136)
			# 旧 5 段（cmd 为末段）：补空 note/end_cmd/cfg；够 4 段才迁移
			case "$rest" in
			*\|*\|*\|*)
				IFS='|' read -r n1 n2 n3 n4 <<SVCEOF
$rest
SVCEOF
				au=$(migrate_auto "$n3"); endcmd=$(enc_pipe_field "$n4")
				rest="$n1|$n2||$au|$endcmd||"
				;;
			esac
			;;
		*)
			# 更旧 6 段（第 3 段 extra）：丢 extra，补空 note/end_cmd/cfg
			case "$rest" in
			*\|*\|*\|*\|*)
				IFS='|' read -r n1 n2 n3 n4 n5 <<SVCEOF
$rest
SVCEOF
				au=$(migrate_auto "$n4"); endcmd=$(enc_pipe_field "$n5")
				rest="$n1|$n2||$au|$endcmd||"
				;;
			esac
			;;
		esac
		IFS='|' read -r name _r1 <<SVCEOF
$rest
SVCEOF
		valid_name "$name" || { sup_log "$(ui_msg 'services.conf 非法行(名称[%s]字节=%s)：%s' "$name" "$(printf '%s' "$name" | od -An -tx1 2>/dev/null | tr -d ' \n')" "$line")"; continue; }
		case "$type" in
		termux|binary) append_row "$type" "$rest" || continue ;;
		*) sup_log "$(ui_msg 'services.conf 非法行(类型[%s])非termux/binary：%s' "$type" "$line")" ;;
		esac
	done < "$f"
}

# 同进程加载全部配置（同进程重复 load 免重复读文件，写操作清标记）。
load_cfg_sh() {
	[ -n "$LOAD_CFG_DONE" ] && return 0
	load_settings
	load_services

	[ -n "$SLEEP_INTERVAL" ] || SLEEP_INTERVAL=60
	is_int "$SLEEP_INTERVAL" || SLEEP_INTERVAL=60
	# 保活间隔最小 10 秒，最大 86400 秒
	[ "$SLEEP_INTERVAL" -lt 10 ] && SLEEP_INTERVAL=10
	[ "$SLEEP_INTERVAL" -gt 86400 ] && SLEEP_INTERVAL=86400

	[ -n "$SERVER_DIR" ] || SERVER_DIR="$DEFAULT_SERVER_DIR"
	# 联调覆盖：mock 沙盒的 server_dir 若为设备路径则回退沙盒（PC 上不存在会 return 2）
	if [ -n "$SVCHUB_SERVER_DIR" ]; then
		( cd "$SERVER_DIR" 2>/dev/null ) || SERVER_DIR="$SVCHUB_SERVER_DIR"
	fi

	[ "$WIFI_SERVICE_ENABLED" = "1" ] || WIFI_SERVICE_ENABLED="0"

	[ "$SCHEDULE_ENABLED" = "1" ] || SCHEDULE_ENABLED="0"

	[ "$SCREEN_SERVICE_ENABLED" = "1" ] || SCREEN_SERVICE_ENABLED="0"

	# 自动巡检：缺键默认开启，显式 0 保留（老配置升级兼容）。
	if [ -z "$PATROL_ENABLED" ]; then
		PATROL_ENABLED="1"
	elif [ "$PATROL_ENABLED" != "0" ] && [ "$PATROL_ENABLED" != "1" ]; then
		PATROL_ENABLED="1"
	fi

	# 唤醒锁：缺键默认关闭（内核不支持时同样静默降级）
	if [ -z "$WAKE_LOCK_ENABLED" ]; then
		WAKE_LOCK_ENABLED="0"
	elif [ "$WAKE_LOCK_ENABLED" != "0" ] && [ "$WAKE_LOCK_ENABLED" != "1" ]; then
		WAKE_LOCK_ENABLED="0"
	fi

	# 界面语言：缺键/空/非法按中文，与改前行为一致。
	case "$UI_LANG" in zh|en) ;; *) UI_LANG=zh ;; esac

	# 缺键默认开启，显式 0 保留。
	if [ -z "$WEBUI_ENABLED" ]; then
		WEBUI_ENABLED="1"
	elif [ "$WEBUI_ENABLED" != "0" ] && [ "$WEBUI_ENABLED" != "1" ]; then
		WEBUI_ENABLED="1"
	fi

	# 更新：代理前缀缺键=空（直连）；检查周期只认 0/3600/86400/604800，其余回 0（关闭）。
	[ -n "$UPDATE_PROXY_PREFIX" ] || UPDATE_PROXY_PREFIX=""
	case "$UPDATE_CHECK_INTERVAL" in
	0|3600|86400|604800) ;;
	*) UPDATE_CHECK_INTERVAL="0" ;;
	esac

	# 空哈希填默认 admin 哈希并标记落盘。
	# 盐随机生成（非固定盐），落盘后全设备各异，重启一致。
	# 生成默认哈希时同步标记「仍是默认密码」，外部通道据此强制首次改密。
	WEBUI_PASSWORD_HASH_NEED_SAVE=""
	if [ -z "$WEBUI_PASSWORD_HASH" ] && [ -z "$WEBUI_PASSWORD_HASH_DONE" ]; then
		WEBUI_PASSWORD_HASH_SALT=$(webui_gen_token | head -c 32)
		if [ "${#WEBUI_PASSWORD_HASH_SALT}" -eq 32 ]; then
			WEBUI_PASSWORD_HASH=$(printf '%s' "$WEBUI_DEFAULT_PASSWORD" | webui_hash_password "$WEBUI_PASSWORD_HASH_SALT")
		fi
		if [ -n "$WEBUI_PASSWORD_HASH" ]; then
			WEBUI_PASSWORD_HASH_NEED_SAVE=1
			WEBUI_PASSWORD_DEFAULT=1
		else
			WEBUI_PASSWORD_HASH=""
		fi
		WEBUI_PASSWORD_HASH_DONE=1
	fi

	LOAD_CFG_DONE=1
}

# 按名称从配置取整行（awk 保留 cmd 中的 |；返回整行 $0）
pick_termux() {
	printf '%s\n' "$TERMUX_SERVICES" | awk -F'|' -v n="$1" '$1==n { print; exit }'
}

pick_binary() {
	printf '%s\n' "$BINARY_SERVICES" | awk -F'|' -v n="$1" '$1==n { print; exit }'
}

# 从配置行列表提取 name 列（每行一个，跳过空行）
list_names() {
	awk -F'|' '$1 != "" { print $1 }'
}

# 按类型取服务行（输出内存 7 段行；无匹配输出空）
pick_kind_row() {
	case "$1" in
	termux) pick_termux "$2" ;;
	binary) pick_binary "$2" ;;
	*) return 1 ;;
	esac
}

# 取内存服务行的 cfg 字段（第 7 段）
row_cfg_field() {
	local _name _port _note _auto _cmd _end cfg
	IFS='|' read -r _name _port _note _auto _cmd _end cfg <<EOF
$1
EOF
	printf '%s' "$cfg"
}

# 配置文件相对路径校验：非空、相对、无 . / .. / // / 尾部 /、无 | 和换行、长度受限
valid_cfg_path() {
	local p=$1
	[ -n "$p" ] || return 1
	[ "${#p}" -le 1024 ] || return 1
	case "$p" in
	/*|*/|*'|'*|*'
'*) return 1 ;;
	esac
	case "/$p/" in
	*"//"*|*"/./"*|*"/../"*) return 1 ;;
	esac
	return 0
}

# 配置文件基准目录真实路径：termux=TERMUX_HOME 上级 files（含 home/usr），binary=SERVER_DIR；不存在返回 1
cfg_base_real() {
	local base
	case "$1" in
	termux)
		[ -n "$TERMUX_HOME" ] || return 1
		base=$(dirname "$TERMUX_HOME")
		;;
	binary) base=$SERVER_DIR ;;
	*) return 1 ;;
	esac
	[ -n "$base" ] && [ -d "$base" ] || return 1
	( cd "$base" 2>/dev/null && pwd -P ) || return 1
}

# 真实路径是否位于基准目录内（兼容 Windows/MSYS 反斜杠分隔）
cfg_path_in_base() {
	local base=$1 real=$2
	case "$real" in
	"$base"|"$base/"*|"$base"\\*) return 0 ;;
	esac
	return 1
}

# 归一化相对路径：termux 旧配置相对 home；files 下不存在但 home 下存在时补 home/ 前缀
cfg_norm_rel() {
	local type=$1 rel=$2 base=$3 home home_name
	if [ "$type" = termux ] && [ -n "$rel" ] && [ -n "$TERMUX_HOME" ]; then
		home=${TERMUX_HOME%/}
		if [ -d "$home" ] && [ ! -e "$base/$rel" ] && [ -e "$home/$rel" ]; then
			home_name=${home##*/}
			rel="$home_name/$rel"
		fi
	fi
	printf '%s' "$rel"
}

# 物理路径解析：readlink -f 优先，缺失时回退父目录物理化 + basename
cfg_realpath() {
	local p=$1 real d b
	if real=$(readlink -f "$p" 2>/dev/null) && [ -n "$real" ]; then
		printf '%s\n' "$real"
		return 0
	fi
	d=$(dirname "$p" 2>/dev/null) || return 1
	b=$(basename "$p" 2>/dev/null) || return 1
	d=$( cd "$d" 2>/dev/null && pwd -P ) || return 1
	printf '%s/%s\n' "${d%/}" "$b"
}

# 解析基准目录内相对路径：设置 CFG_BASE_REAL / CFG_REAL_PATH / CFG_REL_PATH；0 成功 1 路径非法 2 基准目录缺失 3 目标不存在或越界
cfg_resolve_in_base() {
	local type=$1 rel=$2 base real norm
	base=$(cfg_base_real "$type") || return 2
	CFG_BASE_REAL=$base
	if [ -z "$rel" ]; then
		CFG_REAL_PATH=$base
		CFG_REL_PATH=""
		return 0
	fi
	valid_cfg_path "$rel" || return 1
	norm=$(cfg_norm_rel "$type" "$rel" "$base")
	[ -e "$base/$norm" ] || return 3
	real=$(cfg_realpath "$base/$norm") || return 3
	if cfg_path_in_base "$base" "$real"; then
		CFG_REAL_PATH=$real
		CFG_REL_PATH=$norm
		return 0
	fi
	return 3
}

# ---------- 更新条目（config/update.conf） ----------
# 条目行格式（10 段）：name|repo|asset|target|mode|svc|ins_ver|vercmd|update_ver|auto
#   name       条目名（valid_name）
#   repo       GitHub 仓库 owner/repo
#   asset      资产文件名模板（{ver} 占位 = 去前导 v 的版本号）
#   target     目标路径（相对 server_dir，不含 ..）
#   mode       解包模式 unzip|raw（raw=下载文件即二进制，不解包；旧 file/dir 读时迁移为 unzip）
#   svc        关联的二进制服务名（可空；非空须存在于 BINARY_SERVICES）
#   ins_ver    已装版本（可空；更新成功或 vercmd 实测后写入）
#   vercmd     版本查询参数（可空；实际执行 目标路径+参数，留空按常见参数逐个探测）
#   update_ver 检查到的最新版本（可空；每次检查后写入，刷新页面不丢）
#   auto       自动更新开关（1=检查发现新版本自动逐个更新；空/0=只标记）
# 内存与文件同为 10 段多行文本（UPDATE_ENTRIES）。vercmd 禁 `|`，管道需求写 sh -c 'a | b'。

# 校验更新条目：合法输出空，非法输出首个非法行号（与 validate_rows 同范式）。
# svc 是否存在由调用方保证（需要 BINARY_SERVICES 已加载）。
validate_update_rows() {
	awk '
	function valid_name(s) { return s ~ /^[A-Za-z0-9._-]+$/ }
	BEGIN { FS = "|" }
	{
		if ($0 == "") next
		r++
		if (r > 500) { printf "%s", r; exit }
		name = $1; repo = $2; asset = $3; target = $4; mode = $5; svc = $6
		vercmd = $8
		if (!valid_name(name)) { printf "%s", r; exit }
		if (seen[name]++) { printf "%s", r; exit }
		if (repo !~ /^[A-Za-z0-9._-]+\/[A-Za-z0-9._-]+$/) { printf "%s", r; exit }
		if (asset == "" || index(asset, "/") > 0 || index(asset, "|") > 0) { printf "%s", r; exit }
		if (length(asset) > 256) { printf "%s", r; exit }
		if (target == "" || target ~ /^\// || index(target, "..") > 0) { printf "%s", r; exit }
		if (length(target) > 256) { printf "%s", r; exit }
		if (mode != "unzip" && mode != "raw") { printf "%s", r; exit }
		if (svc != "") {
			if (!valid_name(svc)) { printf "%s", r; exit }
		}
		if (index(vercmd, "|") > 0) { printf "%s", r; exit }
		# 段数超过 10 说明某段内含 |（会被当分隔符切开），按非法拒绝。
		# 已知漏网边界：vercmd 恰含一个 | 且 update_ver 为空时切成 10 段、$10 为空恰好通过 auto 校验，
		# vercmd 被静默截断——前端已拦 |，此处仅剩手改文件的直连场景，不为其加启发式。
		if (NF > 10) { printf "%s", r; exit }
		# 版本字段只允许版本号字符：vercmd 里单个 | 会把 update_ver 切出带空格的尾巴，这里兜住
		if ($7 !~ /^[A-Za-z0-9._+-]*$/ || $9 !~ /^[A-Za-z0-9._+-]*$/) { printf "%s", r; exit }
		if ($10 != "" && $10 != "0" && $10 != "1") { printf "%s", r; exit }
		if (length(vercmd) > 512) { printf "%s", r; exit }
	}
	'
}

# 读 update.conf 到 UPDATE_ENTRIES（每行 9 段，缺段补空；非法行跳过记日志）。
# 单次 awk 完成去 CR、去空行、去注释、补齐段数与格式标记。
load_update_conf() {
	local f="$UPDATE_CONF" bad
	UPDATE_ENTRIES=""
	[ -f "$f" ] || return 0
	rows=$(awk '
	BEGIN { FS = "|" }
	{
		sub(/\r$/, "")
		if ($0 == "" || $0 ~ /^[ \t]*#/) next
		if (NF >= 5 && ($5 == "file" || $5 == "dir")) $5 = "unzip"
		n = NF
		line = $1
		for (i = 2; i <= 10; i++) {
			if (i <= n) line = line "|" $i
			else line = line "|"
		}
		print line
	}' "$f" 2>/dev/null) || return 0
	[ -n "$rows" ] || return 0
	# 格式校验：非法行整条跳过并记日志（其余条目照常生效）
	while IFS= read -r line; do
		[ -n "$line" ] || continue
		if [ -n "$(printf '%s\n' "$line" | validate_update_rows)" ]; then
			sup_log "$(ui_msg 'update.conf 非法行已跳过：%s' "$line")"
			continue
		fi
		UPDATE_ENTRIES="${UPDATE_ENTRIES:+$UPDATE_ENTRIES
}$line"
	done <<EOF
$rows
EOF
	return 0
}

# 写 update.conf（原子替换；从 UPDATE_ENTRIES 读）。
write_update_conf() {
	local tmp="$UPDATE_CONF.tmp"
	mkdir -p "$CONFIG_DIR" 2>/dev/null
	printf '%s\n' "$UPDATE_ENTRIES" | awk '
		BEGIN { OFS = "|" }
		$0 != "" { print }' > "$tmp" && mv -f "$tmp" "$UPDATE_CONF" || { rm -f "$tmp"; return 1; }
	LOAD_CFG_DONE=""
	return 0
}

# 供 saveservices 在删/改服务后调用，保持 update.conf 与 services.conf 一致。
update_prune_svc_refs() {
	local line name repo asset target mode svc ins vc uv auto changed=0 out=""
	[ -n "$UPDATE_ENTRIES" ] || return 0
	while IFS= read -r line; do
		[ -n "$line" ] || continue
		IFS='|' read -r name repo asset target mode svc ins vc uv auto <<UEOF
$line
UEOF
		if [ -n "$svc" ] && ! printf '%s\n' "$BINARY_SERVICES" | awk -F'|' -v n="$svc" '$1 == n { f = 1; exit } END { exit !f }'; then
			svc=""
			changed=1
		fi
		out="${out:+$out
}$name|$repo|$asset|$target|$mode|$svc|$ins|$vc|$uv|$auto"
	done <<EOF
$UPDATE_ENTRIES
EOF
	[ "$changed" = "1" ] || return 0
	UPDATE_ENTRIES="$out"
	write_update_conf || return 1
}

# 按名取更新条目行（7 段原样）；未找到返回 1。
pick_update_entry() {
	printf '%s\n' "$UPDATE_ENTRIES" | awk -F'|' -v n="$1" '$1 == n { print; exit }'
}

# 更新条目列表（每行一个名字）。
list_update_names() {
	printf '%s\n' "$UPDATE_ENTRIES" | awk -F'|' '$1 != "" { print $1 }'
}

# 写回条目版本字段：文件与内存副本同步更新，原行序与其余段不变。
# $1=条目名 $2=段号（7=ins_ver 已装 9=update_ver 检查到的最新） $3=版本（可空=清除）。
update_entry_set_field() {
	local name=$1 seg=$2 ver=$3 tmp="$UPDATE_CONF.tmp.$$"
	[ -n "$name" ] && [ -n "$seg" ] || return 1
	# tag 里的字符超出存储字符集（如 release/1.0 含 /）会让该行下次加载被整行跳过，剥掉非合法字符
	ver=$(printf '%s' "$ver" | tr -cd 'A-Za-z0-9._+-')
	# 内存副本先行：即使文件写入失败，本次调用的输出也已是新值
	if [ -n "$UPDATE_ENTRIES" ]; then
		UPDATE_ENTRIES=$(printf '%s\n' "$UPDATE_ENTRIES" | awk -F'|' -v n="$name" -v sg="$seg" -v v="$ver" '
			BEGIN { OFS = "|" }
			{ if ($1 == n) $sg = v; print }')
	fi
	[ -f "$UPDATE_CONF" ] || return 0
	awk -F'|' -v n="$name" -v sg="$seg" -v v="$ver" 'BEGIN { OFS = "|" }
		$1 == n { $sg = v }
		{ if (NF >= 5 && ($5 == "file" || $5 == "dir")) $5 = "unzip"; print }' "$UPDATE_CONF" > "$tmp" 2>/dev/null || { rm -f "$tmp"; return 1; }
	mv -f "$tmp" "$UPDATE_CONF" 2>/dev/null || { rm -f "$tmp"; return 1; }
	LOAD_CFG_DONE=""
	return 0
}

# 已装版本（第 7 段 ins_ver）：更新成功后写入。
update_set_ins_ver() {
	update_entry_set_field "$1" 7 "$2"
}

# 检查到的最新版本（第 9 段 update_ver）：每次检查后写入，刷新页面不丢。
update_set_update_ver() {
	update_entry_set_field "$1" 9 "$2"
}

# ---------- 外部访问配置（config/web.conf） ----------
# 默认值。
WEBUI_LISTEN_DEF=127.0.0.1
WEBUI_PORT_DEF=8888
SESS_TTL_DEF=3600
# 会话有效期下限 60 秒 / 上限 604800 秒（1~168 小时）
SESS_TTL_MIN_DEF=60
SESS_TTL_MAX_DEF=604800
TOKEN_DAYS_DEF=30
FAIL_MAX_DEF=5
FAIL_LOCK_DEF=300

# 校验 IPv4 监听地址：四段 0~255 纯数字（纯 shell，无 fork）。
valid_webui_listen() {
	local ip=$1 a b c d seg
	case "$ip" in *.*.*.*) ;; *) return 1 ;; esac
	a=${ip%%.*}; ip=${ip#*.}
	b=${ip%%.*}; ip=${ip#*.}
	c=${ip%%.*}; ip=${ip#*.}
	d=$ip
	case "$d" in ''|*.*) return 1 ;; esac
	for seg in "$a" "$b" "$c" "$d"; do
		case "$seg" in ''|0?*|*[!0-9]*) return 1 ;; esac
		[ "${#seg}" -le 3 ] || return 1
		[ "$seg" -le 255 ] 2>/dev/null || return 1
	done
	return 0
}

# 读 web.conf（config/web.conf 唯一来源；单次 awk 白名单提取，非法回默认）。
load_web_conf() {
	local f="$WEB_CONF" out
	WEBUI_LISTEN=$WEBUI_LISTEN_DEF
	WEBUI_PORT=$WEBUI_PORT_DEF
	SESS_TTL=$SESS_TTL_DEF
	TOKEN_DAYS=$TOKEN_DAYS_DEF
	FAIL_MAX=$FAIL_MAX_DEF
	FAIL_LOCK=$FAIL_LOCK_DEF
	[ -f "$f" ] || return 0
	# 只认 6 个键，其余忽略（防 source 整文件注入）。
	out=$(awk -F'=' '
		{ k=$1; v=$2; gsub(/[ \t\r]/, "", k); sub(/#.*/, "", v);
		  gsub(/^[ \t]+|[ \t\r]+$/, "", v); gsub(/^["'\'']|["'\'']$/, "", v) }
		k=="WEBUI_LISTEN"||k=="WEBUI_PORT"||k=="SESS_TTL"||k=="TOKEN_DAYS"||k=="FAIL_MAX"||k=="FAIL_LOCK" { print k"="v }
	' "$f" 2>/dev/null) || return 0
	[ -n "$out" ] || return 0
	while IFS='=' read -r k v || [ -n "$k" ]; do
		case "$k" in
		WEBUI_LISTEN) WEBUI_LISTEN=$v ;;
		WEBUI_PORT) WEBUI_PORT=$v ;;
		SESS_TTL) SESS_TTL=$v ;;
		TOKEN_DAYS) TOKEN_DAYS=$v ;;
		FAIL_MAX) FAIL_MAX=$v ;;
		FAIL_LOCK) FAIL_LOCK=$v ;;
		esac
	done <<EOF
$out
EOF
	# 数字键统一钳制：非法回默认（拒绝前导零，防八进制解析或非法 JSON）。
	case "$WEBUI_PORT" in ''|0?*|*[!0-9]*) WEBUI_PORT=$WEBUI_PORT_DEF ;; esac
	[ "$WEBUI_PORT" -ge 1 ] 2>/dev/null && [ "$WEBUI_PORT" -le 65535 ] 2>/dev/null || WEBUI_PORT=$WEBUI_PORT_DEF
	case "$SESS_TTL" in ''|0?*|*[!0-9]*) SESS_TTL=$SESS_TTL_DEF ;; esac
	[ "$SESS_TTL" -ge "$SESS_TTL_MIN_DEF" ] 2>/dev/null && [ "$SESS_TTL" -le "$SESS_TTL_MAX_DEF" ] 2>/dev/null || SESS_TTL=$SESS_TTL_DEF
	case "$TOKEN_DAYS" in ''|0?*|*[!0-9]*) TOKEN_DAYS=$TOKEN_DAYS_DEF ;; esac
	[ "$TOKEN_DAYS" -ge 1 ] 2>/dev/null && [ "$TOKEN_DAYS" -le 365 ] 2>/dev/null || TOKEN_DAYS=$TOKEN_DAYS_DEF
	case "$FAIL_MAX" in ''|0?*|*[!0-9]*) FAIL_MAX=$FAIL_MAX_DEF ;; esac
	[ "$FAIL_MAX" -ge 1 ] 2>/dev/null && [ "$FAIL_MAX" -le 100 ] 2>/dev/null || FAIL_MAX=$FAIL_MAX_DEF
	case "$FAIL_LOCK" in ''|0?*|*[!0-9]*) FAIL_LOCK=$FAIL_LOCK_DEF ;; esac
	[ "$FAIL_LOCK" -ge 10 ] 2>/dev/null && [ "$FAIL_LOCK" -le 86400 ] 2>/dev/null || FAIL_LOCK=$FAIL_LOCK_DEF
	valid_webui_listen "$WEBUI_LISTEN" || WEBUI_LISTEN=$WEBUI_LISTEN_DEF
	return 0
}

# 把当前内存 6 键写成 web.conf（原子替换，600 权限），写后回读刷新内存。
write_web_conf() {
	local tmp="$WEB_CONF.tmp.$$.$RANDOM"
	local wl=$WEBUI_LISTEN wp=$WEBUI_PORT st=$SESS_TTL td=$TOKEN_DAYS fm=$FAIL_MAX fl=$FAIL_LOCK
	mkdir -p "$CONFIG_DIR" 2>/dev/null
	{
		printf '# SvcHub 外部访问配置（每项一行 KEY=value；开关开启时改监听/端口会自动重开生效）\n'
		printf 'WEBUI_LISTEN=%s\nWEBUI_PORT=%s\nSESS_TTL=%s\nTOKEN_DAYS=%s\nFAIL_MAX=%s\nFAIL_LOCK=%s\n' \
			"$WEBUI_LISTEN" "$WEBUI_PORT" "$SESS_TTL" "$TOKEN_DAYS" "$FAIL_MAX" "$FAIL_LOCK"
	} > "$tmp" 2>/dev/null || { rm -f "$tmp"; return 1; }
	chmod 600 "$tmp" 2>/dev/null
	mv -f "$tmp" "$WEB_CONF" || { rm -f "$tmp"; return 1; }
	load_web_conf
	# 回读后 6 键须与写入前内存值完全一致，否则视为落盘失败。
	[ "$WEBUI_LISTEN" = "$wl" ] && [ "$WEBUI_PORT" = "$wp" ] && [ "$SESS_TTL" = "$st" ] && \
		[ "$TOKEN_DAYS" = "$td" ] && [ "$FAIL_MAX" = "$fm" ] && [ "$FAIL_LOCK" = "$fl" ]
}
