#!/system/bin/sh
# SvcHub 二进制资源下载器：按 source.json 条目下载/解包到服务目录（由 action.sh 后台拉起）。
# 独立锁 run/bindl.pid、独立日志 log/bindl.log、独立临时目录 run/bindl_tmp（不与更新任务共享）。
MODDIR=${0%/*}
[ -n "$MODDIR" ] && [ -d "$MODDIR" ] || exit 1
. "$MODDIR/lib.sh" 2>/dev/null || exit 1
load_cfg_sh

BINDL_PID="$RUNDIR/bindl.pid"
BINDL_NAME_FILE="$RUNDIR/bindl.name"
BINDL_KIND_FILE="$RUNDIR/bindl.kind"
BINDL_LOG="$LOG_DIR/bindl.log"
BINDL_TMPDIR="$RUNDIR/bindl_tmp"
# 下载层只写调用方指定的日志，资源任务与更新任务互不干扰
DOWNLOAD_LOG="$BINDL_LOG"

bindl_log() {
	log_append "$BINDL_LOG" "$1"
}

# 清单 JSON 解析：从扁平对象数组按 name 提取 repo|asset|mode|source|url|bins，找不到返回 1。
# bins 数组按逗号拼接；转义按 JSON 规则解码，非字符串值在逗号处复位等待值状态。
BINLIST_PARSE_AWK='
BEGIN { in_str = 0; esc = 0; want_val = 0; in_obj = 0; in_arr = 0; arr_val = 0; cur_key = ""; str = ""; found = 0; depth = 0 }
{
	s = $0; n = length(s)
	for (i = 1; i <= n; i++) {
		c = substr(s, i, 1)
		if (in_str) {
			if (esc) {
				if (c == "n") str = str "\n"
				else if (c == "t") str = str "\t"
				else if (c == "r") str = str "\r"
				else if (c == "u") { str = str "?"; i += 4 }
				else str = str c
				esc = 0
			} else if (c == "\\") {
				esc = 1
			} else if (c == "\"") {
				in_str = 0
				if (depth == 1) {
					if (in_arr) {
						if (arr_val) {
							if (f_bins == "") f_bins = str
							else f_bins = f_bins "," str
							arr_val = 0
						}
					} else if (want_val) {
						if (cur_key == "name") f_name = str
						else if (cur_key == "repo") f_repo = str
						else if (cur_key == "asset") f_asset = str
						else if (cur_key == "mode") f_mode = str
						else if (cur_key == "source") f_source = str
						else if (cur_key == "url") f_url = str
						want_val = 0
					} else {
						cur_key = str
					}
				}
			} else {
				str = str c
			}
		} else {
			if (c == "\"") { in_str = 1; str = ""; if (depth == 1 && in_arr) arr_val = 1 }
			else if (c == "{") {
				depth++
				if (depth == 1) { in_obj = 1; f_name = ""; f_repo = ""; f_asset = ""; f_mode = ""; f_source = ""; f_url = ""; f_bins = ""; want_val = 0; in_arr = 0; arr_val = 0 }
			} else if (c == "}") {
				if (depth == 1) {
					if (in_obj && !found && f_name == want) {
						if (f_mode == "") f_mode = "unzip"
						if (f_source == "") f_source = "github"
						print f_repo "|" f_asset "|" f_mode "|" f_source "|" f_url "|" f_bins
						found = 1
					}
					in_obj = 0
				}
				if (depth > 0) depth--
				want_val = 0; in_arr = 0; arr_val = 0
			} else if (c == "[" && depth == 1) { in_arr = 1; arr_val = 0; want_val = 0 }
			else if (c == "]" && depth == 1) { in_arr = 0; arr_val = 0; want_val = 0 }
			else if (c == ":" && depth == 1) { want_val = 1 }
			else if (c == "," && depth == 1) { want_val = 0 }
		}
	}
}
END { if (!found) exit 1 }
'

valid_bindl_name() {
	[ -n "$1" ] && [ "$1" != "." ] && [ "$1" != ".." ] && [ "${#1}" -le 64 ] && valid_name "$1"
}

# 模板校验：仅允许字母数字/._+- 与 {ver}/{tag}/{*} 三种占位，拒绝残留花括号或裸 *
valid_bindl_asset() {
	case "$1" in
	''|*[!A-Za-z0-9._+{},*-]*) return 1 ;;
	esac
	[ "${#1}" -le 256 ] || return 1
	local rest
	rest=$(printf '%s' "$1" | awk '{ gsub(/[{]ver[}]/, ""); gsub(/[{]tag[}]/, ""); gsub(/[{][*][}]/, ""); print }')
	case "$rest" in
	*'{'*|*'}'*|*'*'*) return 1 ;;
	esac
	return 0
}

# 匹配结果的文件名校验：禁止路径分隔符、控制字符与 . / ..
valid_bindl_resolved() {
	case "$1" in
	''|.|..|*/*|*\\*) return 1 ;;
	esac
	[ "${#1}" -le 256 ] || return 1
	printf '%s' "$1" | grep -q '[[:cntrl:]]' && return 1
	return 0
}

# 运行环境命令路径列表校验：逗号分隔相对路径，只允许字母数字._+-/，禁止 ..、绝对路径和非法命令名。
valid_bindl_bins() {
	local list=$1 rest item base
	[ -n "$list" ] || return 1
	rest=$list
	while [ -n "$rest" ]; do
		case "$rest" in
		*','*) item=${rest%%,*}; rest=${rest#*,} ;;
		*) item=$rest; rest='' ;;
		esac
		case "$item" in
		''|/*|*\\*|*//*) return 1 ;;
		esac
		case "/$item/" in
		*/../*|*/./*) return 1 ;;
		esac
		case "$item" in
		*[!A-Za-z0-9._/-]*) return 1 ;;
		esac
		base=${item##*/}
		case "$base" in
		''|.|..|*[!A-Za-z0-9._+-]*) return 1 ;;
		esac
		[ "${#item}" -le 256 ] || return 1
	done
	return 0
}

bindl_lock() {
	if pidfile_alive "$BINDL_PID" >/dev/null; then
		bindl_log "$(ui_msg '已有下载任务在运行，本次跳过')"
		return 1
	fi
	rm -f "$BINDL_PID"
	printf '%s\n' "$$" > "$BINDL_PID" 2>/dev/null || return 1
	return 0
}

bindl_cleanup() {
	rm -f "$BINDL_PID" "$BINDL_NAME_FILE" "$BINDL_KIND_FILE" 2>/dev/null
	rm -rf "$BINDL_TMPDIR" 2>/dev/null
	return 0
}

# 资产模板 → 唯一命中资产名（0 命中/多命中写日志返回 1）。
bindl_resolve_asset() {
	local name=$1 tpl=$2 tag=$3 map=$4 resolved hits cnt
	resolved=$(github_resolve_asset "$tpl" "$tag")
	hits=$(github_match_assets "$map" "$resolved")
	cnt=$(printf '%s' "$hits" | grep -c . || true)
	case "$cnt" in
	1) printf '%s\n' "$hits" ;;
	0)
		bindl_log "[$name] $(ui_msg '未找到匹配的资产：%s' "$resolved")"
		return 1
		;;
	*)
		bindl_log "[$name] $(ui_msg '资产模板匹配到多个文件，请写更精确：%s' "$resolved")"
		return 1
		;;
	esac
}

bindl_runtime_wrapper() {
	local cmd=$1 target=$2 bindir=$3 wrapper="$3/$1" tmp
	mkdir -p "$bindir" 2>/dev/null || return 1
	tmp="$wrapper.svchub_new"
	{
		printf '#!/system/bin/sh\n'
		printf 'exec "%s" "$@"\n' "$target"
	} > "$tmp" 2>/dev/null || { rm -f "$tmp" 2>/dev/null; return 1; }
	chmod +x "$tmp" 2>/dev/null || { rm -f "$tmp" 2>/dev/null; return 1; }
	mv -f "$tmp" "$wrapper" 2>/dev/null || { rm -f "$tmp" 2>/dev/null; return 1; }
}

# 安装运行环境：完整目录落 $SERVER_DIR/runtime/<name>，声明的命令在 $SERVER_DIR/bin 生成包装脚本。
bindl_runtime_apply() {
	local name=$1 asset=$2 mode=$3 dl=$4 bins=$5 dest tmpd src rel base target list err=0 server_abs bindir
	server_abs="$SERVER_DIR"
	case "$server_abs" in /*|[A-Za-z]:*) ;; *) server_abs=$(cd "$server_abs" 2>/dev/null && pwd) || server_abs="$SERVER_DIR" ;; esac
	dest="$server_abs/runtime/$name"
	bindir="$server_abs/bin"
	tmpd="$BINDL_TMPDIR/runtime_unpack"
	rm -rf "$tmpd" 2>/dev/null
	mkdir -p "$tmpd" 2>/dev/null || { bindl_log "[$name] $(ui_msg '写入目标目录失败')"; return 1; }
	if [ "$mode" = raw ]; then
		src="$dest"
		mkdir -p "$dest" 2>/dev/null || { bindl_log "[$name] $(ui_msg '写入目标目录失败')"; return 1; }
		[ -n "$asset" ] || { bindl_log "[$name] $(ui_msg '清单条目无效：%s' "$name")"; return 1; }
		cp -f "$dl" "$dest/$asset.svchub_new" 2>/dev/null && mv -f "$dest/$asset.svchub_new" "$dest/$asset" 2>/dev/null || {
			rm -f "$dest/$asset.svchub_new" 2>/dev/null
			bindl_log "[$name] $(ui_msg '写入目标目录失败')"
			return 1
		}
	else
		download_unpack "$dl" "$tmpd" "$asset" || { bindl_log "[$name] $(ui_msg '解包失败')"; return 1; }
		src=$(download_pick_dir "$tmpd" 2>/dev/null)
		if [ -z "$src" ] || [ ! -d "$src" ]; then
			bindl_log "[$name] $(ui_msg '解包后无可用内容')"
			return 1
		fi
		list=$bins
		while [ -n "$list" ]; do
			case "$list" in *','*) rel=${list%%,*}; list=${list#*,} ;; *) rel=$list; list='' ;; esac
			[ -f "$src/$rel" ] || {
				bindl_log "[$name] $(ui_msg '运行环境缺少声明的命令：%s' "$rel")"
				return 1
			}
		done
		mkdir -p "$dest" 2>/dev/null || { bindl_log "[$name] $(ui_msg '写入目标目录失败')"; return 1; }
		cp -rf "$src"/. "$dest"/ 2>/dev/null || { bindl_log "[$name] $(ui_msg '写入目标目录失败')"; return 1; }
	fi
	if [ "$mode" = raw ]; then
		bindl_log "[$name] $(ui_msg '已保存至：%s' "$dest/$asset")"
	else
		bindl_log "[$name] $(ui_msg '已解压至：%s' "$dest")"
	fi
	list=$bins
	while [ -n "$list" ]; do
		case "$list" in *','*) rel=${list%%,*}; list=${list#*,} ;; *) rel=$list; list='' ;; esac
		target="$dest/$rel"
		[ -f "$target" ] || {
			bindl_log "[$name] $(ui_msg '运行环境缺少声明的命令：%s' "$rel")"
			return 1
		}
		chmod +x "$target" 2>/dev/null || err=1
		base=${rel##*/}
		bindl_runtime_wrapper "$base" "$target" "$bindir" || err=1
		[ "$err" = 0 ] || { bindl_log "[$name] $(ui_msg '写入目标目录失败')"; return 1; }
		bindl_log "[$name] $(ui_msg '已创建命令：%s' "$bindir/$base")"
	done
	return 0
}

# 落地到 $SERVER_DIR/<name>/：raw 原子替换原文件名；unzip 解一层后合并（唯一顶层目录剥壳，裸压缩流用内嵌文件名）。
# 下载落地只负责放文件，不自动 chmod；执行权限由启动命令里的 chmod +x 处理。
bindl_apply() {
	local name=$1 asset=$2 mode=$3 dl=$4 dest tmpd src tmp
	dest="$SERVER_DIR/$name"
	if [ "$mode" = raw ]; then
		mkdir -p "$dest" 2>/dev/null || { bindl_log "[$name] $(ui_msg '写入目标目录失败')"; return 1; }
		tmp="$dest/$asset.svchub_new"
		rm -f "$tmp" 2>/dev/null
		if ! cp -f "$dl" "$tmp" 2>/dev/null || ! mv -f "$tmp" "$dest/$asset" 2>/dev/null; then
			rm -f "$tmp" 2>/dev/null
			bindl_log "[$name] $(ui_msg '写入目标目录失败')"
			return 1
		fi
		bindl_log "[$name] $(ui_msg '已保存至：%s' "$dest/$asset")"
		return 0
	fi
	tmpd="$BINDL_TMPDIR/unpack"
	rm -rf "$tmpd"
	mkdir -p "$tmpd" 2>/dev/null || { bindl_log "[$name] $(ui_msg '写入目标目录失败')"; return 1; }
	if ! download_unpack "$dl" "$tmpd" "$asset"; then
		bindl_log "[$name] $(ui_msg '解包失败')"
		return 1
	fi
	src=$(download_pick_dir "$tmpd" 2>/dev/null)
	if [ -z "$src" ] || [ ! -d "$src" ]; then
		bindl_log "[$name] $(ui_msg '解包后无可用内容')"
		return 1
	fi
	mkdir -p "$dest" 2>/dev/null || { bindl_log "[$name] $(ui_msg '写入目标目录失败')"; return 1; }
	if ! cp -rf "$src"/. "$dest"/ 2>/dev/null; then
		bindl_log "[$name] $(ui_msg '写入目标目录失败')"
		return 1
	fi
	bindl_log "[$name] $(ui_msg '已解压至：%s' "$dest")"
	return 0
}

cmd_download() {
	local name=$1 entry repo asset mode src url bins tag resolved assets digest size dl reason label
	valid_bindl_name "$name" || { bindl_log "[$name] $(ui_msg '名称不合法')"; return 1; }
	bindl_lock || return 1
	trap 'bindl_cleanup' 0
	trap 'bindl_cleanup; exit 1' 1 2 15
	printf '%s\n' "$name" > "$BINDL_NAME_FILE" 2>/dev/null
	printf 'service\n' > "$BINDL_KIND_FILE" 2>/dev/null
	rm -rf "$BINDL_TMPDIR" 2>/dev/null
	mkdir -p "$BINDL_TMPDIR" 2>/dev/null || { bindl_log "[$name] $(ui_msg '写入目标目录失败')"; return 1; }

	if ! github_fetch_source "$BINDL_TMPDIR" > "$BINDL_TMPDIR/manifest.json"; then
		reason=""
		[ -r "$BINDL_TMPDIR/binlist.err" ] && { IFS= read -r reason < "$BINDL_TMPDIR/binlist.err" || [ -n "$reason" ]; }
		[ -n "$reason" ] || reason=$(ui_msg '未知错误')
		label=$(ui_msg '服务')
		bindl_log "[$name] $(ui_msg '获取%s清单失败：%s' "$label" "$reason")"
		return 1
	fi
	if ! entry=$(awk -v want="$name" "$BINLIST_PARSE_AWK" "$BINDL_TMPDIR/manifest.json"); then
		bindl_log "[$name] $(ui_msg '清单中未找到该资源：%s' "$name")"
		return 1
	fi
	IFS='|' read -r repo asset mode src url bins <<EOF
$entry
EOF
	if [ "$src" != github ] || ! printf '%s' "$repo" | grep -q -E '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$' \
		|| ! valid_bindl_asset "$asset" || { [ "$mode" != unzip ] && [ "$mode" != raw ]; }; then
		bindl_log "[$name] $(ui_msg '清单条目无效：%s' "$name")"
		return 1
	fi

	if ! tag=$(github_fetch_latest "$repo" "$BINDL_TMPDIR/latest.assets"); then
		bindl_log "[$name] $(ui_msg '版本探测失败：%s' "$(github_api_url "$repo")")"
		return 1
	fi
	assets=$(cat "$BINDL_TMPDIR/latest.assets" 2>/dev/null)
	resolved=$(bindl_resolve_asset "$name" "$asset" "$tag" "$assets") || return 1
	asset=$resolved
	if ! valid_bindl_resolved "$asset"; then
		bindl_log "[$name] $(ui_msg '清单条目无效：%s' "$name")"
		return 1
	fi
	digest=$(github_asset_digest "$assets" "$asset")
	size=$(github_asset_size "$assets" "$asset")
	dl="$BINDL_TMPDIR/download.bin"
	bindl_log "[$name] $(ui_msg '开始下载：%s' "$asset")"
	if ! github_download_asset "$repo" "$tag" "$asset" "$dl" "$name" "$size" "$BINDL_TMPDIR/dl.err"; then
		reason=""
		if [ -r "$BINDL_TMPDIR/dl.err" ]; then read -r reason < "$BINDL_TMPDIR/dl.err" || true; fi
		if [ -n "$reason" ]; then
			bindl_log "[$name] $(ui_msg '下载失败：%s（%s）' "$asset" "$reason")"
		else
			bindl_log "[$name] $(ui_msg '下载失败：%s' "$asset")"
		fi
		return 1
	fi
	[ -s "$dl" ] || { bindl_log "[$name] $(ui_msg '下载内容为空')"; return 1; }
	if [ -n "$digest" ]; then
		if download_verify "$dl" "$digest"; then
			bindl_log "[$name] $(ui_msg '完整性校验通过')"
		else
			bindl_log "[$name] $(ui_msg '完整性校验不通过，已中止下载（旧文件未改动）')"
			return 1
		fi
	else
		bindl_log "[$name] $(ui_msg '未获取到校验值，跳过完整性校验')"
	fi
	bindl_log "[$name] $(ui_msg '下载完成：%s' "$name")"
	bindl_apply "$name" "$asset" "$mode" "$dl" || return 1
	if pidfile_alive "$RUNDIR/$name.pid" >/dev/null; then
		bindl_log "[$name] $(ui_msg '服务运行中，重启服务后生效')"
	fi
	return 0
}

cmd_download_runtime() {
	local name=$1 entry repo asset mode src url bins tag resolved assets digest size dl reason label
	valid_bindl_name "$name" || { bindl_log "[$name] $(ui_msg '名称不合法')"; return 1; }
	bindl_lock || return 1
	trap 'bindl_cleanup' 0
	trap 'bindl_cleanup; exit 1' 1 2 15
	printf '%s\n' "$name" > "$BINDL_NAME_FILE" 2>/dev/null
	printf 'runtime\n' > "$BINDL_KIND_FILE" 2>/dev/null
	rm -rf "$BINDL_TMPDIR" 2>/dev/null
	mkdir -p "$BINDL_TMPDIR" 2>/dev/null || { bindl_log "[$name] $(ui_msg '写入目标目录失败')"; return 1; }

	if ! github_fetch_runtime "$BINDL_TMPDIR" > "$BINDL_TMPDIR/manifest.json"; then
		reason=""
		[ -r "$BINDL_TMPDIR/runtime.err" ] && { IFS= read -r reason < "$BINDL_TMPDIR/runtime.err" || [ -n "$reason" ]; }
		[ -n "$reason" ] || reason=$(ui_msg '未知错误')
		label=$(ui_msg '运行环境')
		if [ -r "$GITHUB_RUNTIME_CACHE" ] && github_source_json_valid "$GITHUB_RUNTIME_CACHE"; then
			cp -f "$GITHUB_RUNTIME_CACHE" "$BINDL_TMPDIR/manifest.json" 2>/dev/null || {
				bindl_log "[$name] $(ui_msg '获取%s清单失败：%s' "$label" "$reason")"
				return 1
			}
			if [ -f "$BINDL_TMPDIR/runtime.timeout" ]; then
				bindl_log "[$name] $(ui_msg '在线获取%s清单超时，已使用缓存清单' "$label")"
			else
				bindl_log "[$name] $(ui_msg '在线获取%s清单失败（%s），已使用缓存清单' "$label" "$reason")"
			fi
		else
			bindl_log "[$name] $(ui_msg '获取%s清单失败：%s' "$label" "$reason")"
			return 1
		fi
	fi
	if ! entry=$(awk -v want="$name" "$BINLIST_PARSE_AWK" "$BINDL_TMPDIR/manifest.json"); then
		bindl_log "[$name] $(ui_msg '清单中未找到该资源：%s' "$name")"
		return 1
	fi
	IFS='|' read -r repo asset mode src url bins <<EOF
$entry
EOF
	case "$src" in ''|github) src=github ;; url) ;; *) src=bad ;; esac
	if [ "$src" = bad ] || { [ "$mode" != unzip ] && [ "$mode" != raw ]; } || ! valid_bindl_bins "$bins"; then
		bindl_log "[$name] $(ui_msg '清单条目无效：%s' "$name")"
		return 1
	fi
	dl="$BINDL_TMPDIR/download.bin"
	digest=""
	size=""
	case "$src" in
	github)
		if ! printf '%s' "$repo" | grep -q -E '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$' || ! valid_bindl_asset "$asset"; then
			bindl_log "[$name] $(ui_msg '清单条目无效：%s' "$name")"
			return 1
		fi
		if ! tag=$(github_fetch_latest "$repo" "$BINDL_TMPDIR/latest.assets" all); then
			bindl_log "[$name] $(ui_msg '版本探测失败：%s' "$(github_api_url "$repo")")"
			return 1
		fi
		assets=$(cat "$BINDL_TMPDIR/latest.assets" 2>/dev/null)
		resolved=$(bindl_resolve_asset "$name" "$asset" "$tag" "$assets") || return 1
		asset=$resolved
		if ! valid_bindl_resolved "$asset"; then
			bindl_log "[$name] $(ui_msg '清单条目无效：%s' "$name")"
			return 1
		fi
		digest=$(github_asset_digest "$assets" "$asset")
		size=$(github_asset_size "$assets" "$asset")
		bindl_log "[$name] $(ui_msg '开始下载：%s' "$asset")"
		if ! github_download_asset "$repo" "$tag" "$asset" "$dl" "$name" "$size" "$BINDL_TMPDIR/dl.err"; then
			reason=""
			[ -r "$BINDL_TMPDIR/dl.err" ] && read -r reason < "$BINDL_TMPDIR/dl.err" || true
			if [ -n "$reason" ]; then
				bindl_log "[$name] $(ui_msg '下载失败：%s（%s）' "$asset" "$reason")"
			else
				bindl_log "[$name] $(ui_msg '下载失败：%s' "$asset")"
			fi
			return 1
		fi
		;;
	url)
		case "$url" in https://*) ;; *) bindl_log "[$name] $(ui_msg '清单条目无效：%s' "$name")"; return 1 ;; esac
		[ -n "$asset" ] || asset=${url##*/}
		asset=${asset%%\?*}
		if ! valid_bindl_resolved "$asset"; then
			bindl_log "[$name] $(ui_msg '清单条目无效：%s' "$name")"
			return 1
		fi
		bindl_log "[$name] $(ui_msg '开始下载：%s' "$asset")"
		if ! download_file "$url" "$dl" "$name" "" "$BINDL_TMPDIR/dl.err"; then
			reason=""
			[ -r "$BINDL_TMPDIR/dl.err" ] && read -r reason < "$BINDL_TMPDIR/dl.err" || true
			if [ -n "$reason" ]; then
				bindl_log "[$name] $(ui_msg '下载失败：%s（%s）' "$asset" "$reason")"
			else
				bindl_log "[$name] $(ui_msg '下载失败：%s' "$asset")"
			fi
			return 1
		fi
		;;
	esac
	[ -s "$dl" ] || { bindl_log "[$name] $(ui_msg '下载内容为空')"; return 1; }
	if [ -n "$digest" ]; then
		if download_verify "$dl" "$digest"; then
			bindl_log "[$name] $(ui_msg '完整性校验通过')"
		else
			bindl_log "[$name] $(ui_msg '完整性校验不通过，已中止下载（旧文件未改动）')"
			return 1
		fi
	else
		bindl_log "[$name] $(ui_msg '未获取到校验值，跳过完整性校验')"
	fi
	bindl_log "[$name] $(ui_msg '下载完成：%s' "$name")"
	bindl_runtime_apply "$name" "$asset" "$mode" "$dl" "$bins" || return 1
	return 0
}

case "$1" in
download)
	cmd_download "$2"
	exit $?
	;;
download-runtime)
	cmd_download_runtime "$2"
	exit $?
	;;
esac
echo "用法：bindl.sh download <name> | download-runtime <name>" >&2
exit 1
