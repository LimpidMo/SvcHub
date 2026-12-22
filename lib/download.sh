# SvcHub 公共库：通用下载、校验与解包（不依赖更新配置、版本策略或服务管理）。
# 由 lib.sh 按序 source；不单独执行。调用方用 DOWNLOAD_LOG 指定日志文件。

# ---------- 依赖工具 ----------
# 找含 wget 的 busybox（无 httpd 也可用）；额外读取 httpd 启动时记录的实际路径，兼容管理器通道 PATH 差异。
download_find_busybox() {
	local b saved="" out
	if [ -f "$RUNDIR/busybox.path" ]; then
		IFS= read -r saved < "$RUNDIR/busybox.path" 2>/dev/null || [ -n "$saved" ]
	fi
	for b in "$SVCHUB_BUSYBOX" "$(command -v busybox 2>/dev/null)" \
		/data/adb/ksu/bin/busybox /data/adb/magisk/busybox /data/adb/ap/bin/busybox \
		/data/adb/ksud/bin/busybox /system/bin/busybox /system/xbin/busybox "$saved"; do
		[ -n "$b" ] && [ -x "$b" ] || continue
		out=$("$b" wget --help 2>&1)
		case "$out" in
		*-O*) printf '%s\n' "$b"; return 0 ;;
		esac
	done
	return 1
}

# 找 sha256sum（系统优先，busybox 兜底）。输出 "路径 sha256sum" 或内置名，调用方按词展开。
download_find_sha256() {
	local b
	if command -v sha256sum >/dev/null 2>&1; then
		printf 'sha256sum\n'
		return 0
	fi
	b=$(download_find_busybox) || return 1
	[ -x "$b" ] || return 1
	"$b" sha256sum --help >/dev/null 2>&1 || return 1
	printf '%s\n' "$b sha256sum"
}

# ---------- 基础下载 ----------
# 下载：$1=URL $2=目标文件 $3=curl 最长秒数（可空默认 300） $4=失败原因输出文件（可选）。
# curl 优先（设备上一般无 curl，走 busybox wget）；HTTP 4xx/5xx 不重试，只有网络层失败才换 wget 再试一次。
download_wget() {
	local url=$1 dest=$2 maxtime=${3:-300} errf=${4:-} bb code have_curl=0 crc=0 timed_out=0
	[ -n "$errf" ] && rm -f "$errf"
	[ -n "$url" ] && [ -n "$dest" ] || return 1
	# 管理器通道可能继承代理环境变量（busybox wget 不认 no_proxy），统一清掉
	unset http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY
	if command -v curl >/dev/null 2>&1; then
		have_curl=1
		code=$(curl -fsSL --max-time "$maxtime" -o "$dest" -w '%{http_code}' "$url" 2>/dev/null)
		crc=$?
		if [ "$code" = "200" ]; then
			return 0
		fi
		[ "$crc" = 28 ] && timed_out=1
		# 4xx/5xx：服务端明确拒绝，换 wget 也没用
		case "$code" in
		4*|5*)
			rm -f "$dest"
			[ -n "$errf" ] && printf '%s\n' "$(ui_msg 'HTTP 状态码 %s' "$code")" > "$errf"
			return 1
			;;
		esac
	fi
	bb=$(download_find_busybox 2>/dev/null) || {
		rm -f "$dest"
		if [ -n "$errf" ]; then
			if [ "$timed_out" = 1 ]; then
				printf '%s\n' "$(ui_msg '下载超时（%s 秒）' "$maxtime")" > "$errf"
			elif [ "$have_curl" = 1 ]; then
				printf '%s\n' "$(ui_msg '网络错误（curl HTTP %s，busybox wget 不可用）' "${code:-000}")" > "$errf"
			else
				printf '%s\n' "$(ui_msg '未找到可用的下载工具（curl 与 busybox wget 均不可用）')" > "$errf"
			fi
		fi
		[ "$timed_out" = 1 ] && return 124
		return 1
	}
	# busybox wget 无内置超时参数，用系统/busybox 的 timeout 包一层，防网络黑洞无限阻塞
	local wrc=1
	if command -v timeout >/dev/null 2>&1; then
		timeout "$maxtime" "$bb" wget -q -O "$dest" "$url" >/dev/null 2>&1
		wrc=$?
	elif "$bb" timeout 1 "$bb" true >/dev/null 2>&1; then
		"$bb" timeout "$maxtime" "$bb" wget -q -O "$dest" "$url" >/dev/null 2>&1
		wrc=$?
	else
		"$bb" wget -q -O "$dest" "$url" >/dev/null 2>&1
		wrc=$?
	fi
	if [ "$wrc" -ne 0 ]; then
		case "$wrc" in 124|137|143) timed_out=1 ;; esac
		rm -f "$dest"
		if [ -n "$errf" ]; then
			if [ "$timed_out" = 1 ]; then
				printf '%s\n' "$(ui_msg '下载超时（%s 秒）' "$maxtime")" > "$errf"
			elif [ "$have_curl" = 1 ]; then
				printf '%s\n' "$(ui_msg '网络错误（curl HTTP %s，wget 也失败）' "${code:-000}")" > "$errf"
			else
				printf '%s\n' "$(ui_msg '网络错误（wget 下载失败）')" > "$errf"
			fi
		fi
		[ "$timed_out" = 1 ] && return 124
		return 1
	fi
	return 0
}

# 后台下载并每 2 秒汇报一次进度（与日志弹窗 3 秒刷新节奏衔接）。
# $1=URL $2=目标文件 $3=条目名 $4=预期字节数（空/0 则不报百分比只等结束） $5=失败原因文件（可选）。
download_file() {
	local url=$1 dest=$2 name=$3 total=$4 errf=${5:-} wp last=0 cur pct mb tmb
	download_wget "$url" "$dest" 300 "$errf" &
	wp=$!
	while kill -0 "$wp" 2>/dev/null; do
		sleep 2
		# 目标文件未创建时 wc 的 < 重定向报错会穿透 $() 污染日志，先确认存在
		[ -f "$dest" ] || continue
		cur=$(wc -c < "$dest" 2>/dev/null | tr -d ' ')
		[ -n "$cur" ] || cur=0
		case "$total" in
		''|*[!0-9]*|0) continue ;;
		esac
		pct=$((cur * 100 / total))
		[ $((pct - last)) -ge 5 ] || continue
		mb=$(awk -v b="$cur" 'BEGIN { printf "%.1f", b / 1048576 }')
		tmb=$(awk -v b="$total" 'BEGIN { printf "%.1f", b / 1048576 }')
		download_log "[$name] $(ui_msg '下载进度 %s%（%s/%s MB）' "$pct" "$mb" "$tmb")"
		last=$pct
	done
	wait "$wp"
}

# ---------- 校验 ----------
# 文件 sha256：$1=文件；输出 64 位 hex，无则失败。
download_sha256() {
	local f=$1 bin out
	[ -f "$f" ] || return 1
	bin=$(download_find_sha256) || return 1
	out=$($bin "$f" 2>/dev/null | awk '{ print $1 }')
	[ -n "$out" ] || return 1
	printf '%s\n' "$out"
}

# 校验：$1=文件 $2=期望 sha256（空=跳过校验，返回 0）。
download_verify() {
	local f=$1 want=$2 got
	[ -f "$f" ] || return 1
	[ -n "$want" ] || return 0
	got=$(download_sha256 "$f") || return 1
	[ "$got" = "$want" ]
}

# ---------- 解包 ----------
# 归档格式识别：读文件头 6 字节的 magic（不靠扩展名——下载的临时文件名没有正确后缀）。
# 输出 gz|bz2|xz|zip|tar|raw
download_archive_kind() {
	local f=$1 magic
	magic=$(od -An -tx1 -N6 "$f" 2>/dev/null | tr -d ' \n')
	case "$magic" in
	1f8b*) printf 'gz\n' ;;
	425a68*) printf 'bz2\n' ;;
	fd377a585a00*) printf 'xz\n' ;;
	504b0304*|504b0506*|504b0708*) printf 'zip\n' ;;
	*) printf 'tar\n' ;;
	esac
}

# tar 列表验真：必须退出码为 0 且确实列出条目（坏归档时 GNU tar 可能吐垃圾或空列表但退出码 0）。
# $1=归档 $2=压缩标志（空=裸 tar；z=tar.gz；j=tar.bz2；J=tar.xz）
download_tar_listed() {
	local arc=$1 flag=${2:-} bb out
	if [ -n "$flag" ]; then
		out=$(tar -t"$flag"f "$arc" 2>/dev/null) && [ -n "$out" ] && return 0
	else
		out=$(tar -tf "$arc" 2>/dev/null) && [ -n "$out" ] && return 0
	fi
	bb=$(download_find_busybox 2>/dev/null) || return 1
	[ -n "$bb" ] || return 1
	if [ -n "$flag" ]; then
		out=$("$bb" tar -t"$flag"f "$arc" 2>/dev/null) && [ -n "$out" ]
	else
		out=$("$bb" tar -tf "$arc" 2>/dev/null) && [ -n "$out" ]
	fi
}

# gzip 头部内嵌原文件名（FNAME，FLG bit 3）：读出并校验安全文件名，无则返回 1。
download_gzip_name() {
	local f=$1 flg xlen off nm
	flg=$(od -An -tu1 -j 3 -N 1 "$f" 2>/dev/null | tr -d '[:space:]')
	case "$flg" in ''|*[!0-9]*) return 1 ;; esac
	[ $((flg & 8)) -ne 0 ] || return 1
	off=10
	if [ $((flg & 4)) -ne 0 ]; then
		xlen=$(od -An -tu1 -j 10 -N 2 "$f" 2>/dev/null | awk '{print $1 + $2*256}')
		case "$xlen" in ''|*[!0-9]*) return 1 ;; esac
		off=$((12 + xlen))
	fi
	nm=$(dd if="$f" bs=1 skip="$off" count=255 2>/dev/null | tr '\000' '\n' | head -n 1)
	case "$nm" in ''|.|..|*/*|*\\*) return 1 ;; esac
	case "$nm" in *[!A-Za-z0-9._+-]*) return 1 ;; esac
	[ "${#nm}" -le 128 ] || return 1
	printf '%s\n' "$nm"
}

# 单文件压缩流/裸二进制输出名：gzip 优先头部内嵌原文件名，否则资产名去压缩后缀，兜底 payload。
download_stream_name() {
	local arc=$1 kind=$2 fallback=${3:-} nm
	if [ "$kind" = gz ] && nm=$(download_gzip_name "$arc"); then
		printf '%s\n' "$nm"
		return 0
	fi
	nm=$fallback
	case "$kind" in
	gz) nm=${nm%.gz} ;;
	bz2) nm=${nm%.bz2} ;;
	xz) nm=${nm%.xz} ;;
	esac
	case "$nm" in ''|.|..|*/*|*\\*) nm=payload ;; esac
	case "$nm" in *[!A-Za-z0-9._+-]*) nm=payload ;; esac
	printf '%s\n' "$nm"
}

# 解包归档到目录：$1=归档 $2=解包目录 $3=资产名（裸压缩流/裸二进制兜底命名的依据，可空）。返回 0 成功。
download_unpack() {
	local arc=$1 dir=$2 fallback=${3:-} bb kind flag out cmd
	[ -f "$arc" ] || return 1
	rm -rf "$dir" 2>/dev/null
	mkdir -p "$dir" 2>/dev/null || return 1
	bb=$(download_find_busybox 2>/dev/null)
	kind=$(download_archive_kind "$arc")
	case "$kind" in
	zip)
		if [ -n "$bb" ] && "$bb" unzip -o "$arc" -d "$dir" >/dev/null 2>&1; then
			return 0
		fi
		unzip -o "$arc" -d "$dir" >/dev/null 2>&1 && return 0
		return 1
		;;
	gz|bz2|xz)
		case "$kind" in
		gz) flag=z; cmd=gzip ;;
		bz2) flag=j; cmd=bzip2 ;;
		*) flag=J; cmd=xz ;;
		esac
		# 先看 tar 列表退出码再解，避免把裸压缩流当坏 tar 解出垃圾文件
		if download_tar_listed "$arc" "$flag"; then
			tar -x"$flag"f "$arc" -C "$dir" >/dev/null 2>&1 && return 0
			[ -n "$bb" ] && "$bb" tar -x"$flag"f "$arc" -C "$dir" >/dev/null 2>&1 && return 0
			return 1
		fi
		out=$(download_stream_name "$arc" "$kind" "$fallback")
		"$cmd" -dc "$arc" > "$dir/$out" 2>/dev/null && return 0
		[ -n "$bb" ] && "$bb" "$cmd" -dc "$arc" > "$dir/$out" 2>/dev/null && return 0
		rm -f "$dir/$out" 2>/dev/null
		return 1
		;;
	tar)
		if download_tar_listed "$arc" ""; then
			tar -xf "$arc" -C "$dir" >/dev/null 2>&1 && return 0
			[ -n "$bb" ] && "$bb" tar -xf "$arc" -C "$dir" >/dev/null 2>&1 && return 0
			return 1
		fi
		# 裸二进制资产（release 不打包）原样作为待装内容
		out=$(download_stream_name "$arc" "" "$fallback")
		cp -f "$arc" "$dir/$out" 2>/dev/null && return 0
		return 1
		;;
	esac
	return 1
}

# 解包内容源：$1=解包目录。输出目录（唯一子目录则取之，否则取解包目录本身）。
download_pick_dir() {
	local dir=$1 p n=0 only=""
	for p in "$dir"/*; do
		[ -e "$p" ] || continue
		n=$((n + 1))
		only=$p
	done
	if [ "$n" -eq 1 ] && [ -d "$only" ]; then
		printf '%s\n' "$only"
		return 0
	fi
	printf '%s\n' "$dir"
}

# ---------- 日志 ----------
# 下载模块只写调用方指定的日志，避免和更新/资源下载任务互相覆盖。
download_log() {
	log_append "${DOWNLOAD_LOG:-$LOG_DIR/download.log}" "$1"
}
