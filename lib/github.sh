# SvcHub 公共库：GitHub release / 资产适配层（只负责探测、资产匹配与下载地址，不含更新策略）。
# 由 lib.sh 按序 source；不单独执行。

GITHUB_SOURCE_URL="https://raw.githubusercontent.com/LimpidMo/SvcHub/master/source.json"
GITHUB_SOURCE_CACHE="$RUNDIR/cache/source.json"
GITHUB_RUNTIME_URL="https://raw.githubusercontent.com/LimpidMo/SvcHub/master/runtime.json"
GITHUB_RUNTIME_CACHE="$RUNDIR/cache/runtime.json"

# 版本比较：ver_cmp a b → -1(a<b) 0(相等) 1(a>b)。
# 去前导 v 与构建元数据（+后缀、数字开头的 - 后缀）后按 . 拆段，数字段补 0 按数值比；
# 字母开头的 - 后缀是预发布（beta < 正式版，点分逐段比且数字标识按数值）。
VER_CMP_AWK='
function split_ver(v, arr,   s, parts, i, j, n, isnum, p) {
	s = v
	sub(/^[vV]/, "", s)
	sub(/\+.*/, "", s)
	sub(/-[0-9][0-9A-Za-z]*$/, "", s)
	n = split(s, parts, ".")
	isnum = 1
	arr["pre"] = ""
	for (i = 1; i <= n; i++) {
		if (parts[i] !~ /^[0-9]+$/) { isnum = 0; break }
	}
	if (isnum) {
		for (i = 1; i <= n; i++) arr[i] = parts[i] + 0
	} else {
		for (i = 1; i <= n; i++) {
			if (parts[i] ~ /^[0-9]+$/) { arr[i] = parts[i] + 0; continue }
			p = parts[i]
			for (j = i + 1; j <= n; j++) p = p "." parts[j]
			sub(/^[0-9-]+/, "", p)
			if (p !~ /^[A-Za-z]/) { p = "" }
			arr["pre"] = p
			break
		}
	}
	return n
}
function vcmp(a, b,   an, bn, i, x, y) {
	an = split_ver(a, A)
	bn = split_ver(b, B)
	for (i = 1; i <= an || i <= bn; i++) {
		x = (i <= an) ? A[i] + 0 : 0
		y = (i <= bn) ? B[i] + 0 : 0
		if (x < y) return -1
		if (x > y) return 1
	}
	if (A["pre"] == "" && B["pre"] == "") return 0
	if (A["pre"] == "") return 1
	if (B["pre"] == "") return -1
	return precmp(A["pre"], B["pre"])
}
function precmp(a, b,   pa, pb, i, na, nb, x, y, xn, yn) {
	na = split(a, pa, ".")
	nb = split(b, pb, ".")
	for (i = 1; i <= na || i <= nb; i++) {
		x = (i <= na) ? pa[i] : ""
		y = (i <= nb) ? pb[i] : ""
		if (x == "" && y == "") return 0
		if (x == "") return -1
		if (y == "") return 1
		xn = (x ~ /^[0-9]+$/) ? 1 : 0
		yn = (y ~ /^[0-9]+$/) ? 1 : 0
		if (xn != yn) return (xn > yn) ? -1 : 1
		if (xn) { if (x + 0 < y + 0) return -1; if (x + 0 > y + 0) return 1 }
		if (x < y) return -1
		if (x > y) return 1
	}
	return 0
}
BEGIN { print vcmp(a, b) }'

ver_cmp() {
	awk -v a="$1" -v b="$2" "$VER_CMP_AWK"
}

# GitHub API assets 解析状态机（喂 JSON 文本，吐 name|digest|size 行）。
# 只认裸 `{`/`]` 行定界：GitHub 会在 name 与 digest 之间嵌 uploader 等对象，
# 任意含 { 的行都重置会把每个资产全部丢掉，故锚定整行；digest 为 null（老资产）跳过该资产。
GITHUB_ASSETS_AWK='
/"assets"[[:space:]]*:[[:space:]]*\[/ { ia = 1; next }
ia && /^[[:space:]]*\][[:space:]]*,?[[:space:]]*$/ { ia = 0 }
ia {
	l = $0
	if (l ~ /^[[:space:]]*\{[[:space:]]*,?[[:space:]]*$/) { cur = ""; cursize = "" }
	if (l ~ /"name"[[:space:]]*:/) {
		sub(/.*"name"[[:space:]]*:[[:space:]]*"/, "", l)
		sub(/".*/, "", l)
		cur = l
	} else if (l ~ /"size"[[:space:]]*:/) {
		sub(/.*"size"[[:space:]]*:[[:space:]]*/, "", l)
		sub(/[^0-9].*/, "", l)
		cursize = l
	} else if (l ~ /"digest"[[:space:]]*:/) {
		if (l ~ /"digest"[[:space:]]*:[[:space:]]*"sha256:[^"]*"/) {
			sub(/.*"digest"[[:space:]]*:[[:space:]]*"sha256:/, "", l)
			sub(/".*/, "", l)
			if (cur != "") { print cur "|" l "|" cursize; cur = ""; cursize = "" }
		} else {
			cur = ""
		}
	}
}'

# 运行环境兼容解析：保留 digest 为 null 的资产（输出 name||size），其余规则同上。
GITHUB_ASSETS_ALL_AWK='
/"assets"[[:space:]]*:[[:space:]]*\[/ { ia = 1; next }
ia && /^[[:space:]]*\][[:space:]]*,?[[:space:]]*$/ { ia = 0 }
ia {
	l = $0
	if (l ~ /^[[:space:]]*\{[[:space:]]*,?[[:space:]]*$/) { cur = ""; curdig = ""; cursize = "" }
	if (l ~ /"name"[[:space:]]*:/) {
		sub(/.*"name"[[:space:]]*:[[:space:]]*"/, "", l)
		sub(/".*/, "", l)
		cur = l
	} else if (l ~ /"size"[[:space:]]*:/) {
		sub(/.*"size"[[:space:]]*:[[:space:]]*/, "", l)
		sub(/[^0-9].*/, "", l)
		cursize = l
	} else if (l ~ /"digest"[[:space:]]*:/) {
		if (l ~ /"digest"[[:space:]]*:[[:space:]]*"sha256:[^"]*"/) {
			sub(/.*"digest"[[:space:]]*:[[:space:]]*"sha256:/, "", l)
			sub(/".*/, "", l)
			curdig = l
		} else {
			curdig = ""
		}
		if (cur != "") { print cur "|" curdig "|" cursize; cur = ""; curdig = ""; cursize = "" }
	}
}'

# ---------- 代理与 URL ----------
# 代理前缀来自 setting.conf 的 update_proxy_prefix（留空=直连）；末尾无 / 自动补（拼接时依赖）。
github_proxy_prefix() {
	local p
	p=$(setting_file_get update_proxy_prefix 2>/dev/null)
	case "$p" in
	'') return 0 ;;
	*/) printf '%s\n' "$p" ;;
	*) printf '%s\n' "$p/" ;;
	esac
}

# release 元信息 API：一次请求取回 tag 与资产列表（含 sha256 digest）。
github_api_url() {
	local repo=$1 prefix
	prefix=$(github_proxy_prefix)
	printf '%s\n' "${prefix}https://api.github.com/repos/${repo}/releases/latest"
}

# 资产下载地址：自己拼 release 下载路径（便于统一套代理前缀）。
github_download_url() {
	local repo=$1 tag=$2 asset=$3 prefix
	prefix=$(github_proxy_prefix)
	printf '%s\n' "${prefix}https://github.com/${repo}/releases/download/${tag}/${asset}"
}

# 资产双通道下载：配置代理时先走代理，失败记录原因并回退原始 GitHub 链接。
# $1=repo $2=tag $3=asset $4=目标文件 $5=条目名 $6=size（可空） $7=错误原因文件（可空）
github_download_asset() {
	local repo=$1 tag=$2 asset=$3 dest=$4 name=$5 total=${6:-} errf=${7:-}
	local direct proxy perrf pr dr
	direct="https://github.com/${repo}/releases/download/${tag}/${asset}"
	proxy=$(github_download_url "$repo" "$tag" "$asset")
	if [ "$proxy" != "$direct" ]; then
		perrf="${errf:-${dest}}.proxy.err"
		rm -f "$perrf"
		if download_file "$proxy" "$dest" "$name" "$total" "$perrf"; then
			rm -f "$perrf"
			return 0
		fi
		pr=""
		[ -r "$perrf" ] && read -r pr < "$perrf" || true
		rm -f "$perrf" "$dest"
		[ -n "$pr" ] || pr=$(ui_msg '未知错误')
		download_log "[$name] $(ui_msg '代理加速失效（%s），改用原始链接重试' "$pr")"
		[ -n "$errf" ] && rm -f "$errf"
		if download_file "$direct" "$dest" "$name" "$total" "$errf"; then
			return 0
		fi
		dr=""
		[ -r "$errf" ] && read -r dr < "$errf" || true
		[ -n "$dr" ] || dr=$(ui_msg '未知错误')
		[ -n "$errf" ] && printf '%s\n' "$(ui_msg '代理：%s；直连：%s' "$pr" "$dr")" > "$errf"
		return 1
	fi
	download_file "$direct" "$dest" "$name" "$total" "$errf"
}

# 资产模板占位替换：{ver}=去前导 v 的版本号，{tag}=完整 tag。
# awk index 逐个替换，不用 sed——tag 含 & 或 / 会破坏 sed 的 s/// 语义。
github_resolve_asset() {
	local tpl=$1 tag=$2 ver out
	ver=${tag#v}
	out=$(awk -v t="$tpl" -v v="$ver" -v g="$tag" 'BEGIN {
		while ((i = index(t, "{ver}")) > 0) t = substr(t, 1, i - 1) v substr(t, i + 5)
		while ((i = index(t, "{tag}")) > 0) t = substr(t, 1, i - 1) g substr(t, i + 5)
		print t
	}')
	printf '%s\n' "$out"
}

# 按资产模板匹配资产映射中的资产名：{*} 视为至少 1 个任意字符，其余字符转义，整名锚定。
# $1=资产映射（name|digest|size 每行一条） $2=已替换 {ver}/{tag} 的模板 → 输出命中的资产名（每行一个）。
github_match_assets() {
	local map=$1 tpl=$2
	printf '%s\n' "$map" | awk -F'|' -v tpl="$tpl" '
	BEGIN {
		n = length(tpl); re = ""
		for (i = 1; i <= n; i++) {
			c = substr(tpl, i, 1)
			if (c == "{" && substr(tpl, i, 3) == "{*}") { re = re ".+"; i += 2; continue }
			if (index("\\^$.[]()|+*?{}", c) > 0) re = re "\\" c
			else re = re c
		}
		re = "^" re "$"
	}
	$1 != "" && $1 ~ re { print $1 }
	'
}

# 清单 JSON 校验：非空、首行为 JSON 数组起始且不过大（防代理返回 200 错误页/截断页面）。
github_source_json_valid() {
	local f=$1 first size
	[ -s "$f" ] || return 1
	IFS= read -r first < "$f" 2>/dev/null || [ -n "$first" ]
	case "$first" in \[*) ;; *) return 1 ;; esac
	size=$(wc -c < "$f" 2>/dev/null | tr -d '[:space:]')
	case "$size" in
	''|*[!0-9]*) ;;
	*) [ "$size" -gt 0 ] && [ "$size" -le 262144 ] || return 1 ;;
	esac
	return 0
}

# 通用联网拉取 SvcHub 仓库 JSON 清单：代理前缀优先，失败退直连；失败原因写 <tag>.err。
# $1=清单地址 $2=临时目录 $3=临时文件前缀 $4=代理超时秒数 $5=直连超时秒数
github_fetch_list() {
	local base=$1 tmpdir=$2 tag=$3 ptmo=${4:-60} dtmo=${5:-60}
	local tmp="$tmpdir/$tag.json" errf="$tmpdir/$tag.err" tflag="$tmpdir/$tag.timeout"
	local prefix urls url last="" tmo wrc any_timeout=0
	mkdir -p "$tmpdir" 2>/dev/null || return 1
	rm -f "$errf" "$tflag"
	prefix=$(github_proxy_prefix)
	urls="$base"
	case "$base" in
	https://*) [ -n "$prefix" ] && urls="${prefix}${base}
$base" ;;
	esac
	for url in $urls; do
		rm -f "$tmp"
		tmo=$dtmo
		if [ -n "$prefix" ] && [ "$url" != "$base" ]; then tmo=$ptmo; fi
		download_wget "$url" "$tmp" "$tmo" "$errf"
		wrc=$?
		if [ "$wrc" -eq 0 ]; then
			if github_source_json_valid "$tmp"; then
				cat "$tmp"
				rm -f "$tmp" "$errf" "$tflag"
				return 0
			fi
			printf '%s\n' "$(ui_msg '资源清单内容无效')" > "$errf"
		elif [ "$wrc" -eq 124 ]; then
			any_timeout=1
		fi
		[ -s "$errf" ] && { IFS= read -r last < "$errf" || [ -n "$last" ]; }
	done
	rm -f "$tmp"
	[ "$any_timeout" = 1 ] && printf '1\n' > "$tflag"
	[ -n "$last" ] && printf '%s\n' "$last" > "$errf" || : > "$errf"
	return 1
}

# 联网拉取 source.json 原文；$1=临时目录（默认 UPDATE_TMPDIR）$2=代理超时秒 $3=直连超时秒
github_fetch_source() {
	github_fetch_list "$GITHUB_SOURCE_URL" "${1:-$UPDATE_TMPDIR}" binlist "${2:-60}" "${3:-60}"
}

# 联网拉取 runtime.json 原文；参数同 github_fetch_source
github_fetch_runtime() {
	github_fetch_list "$GITHUB_RUNTIME_URL" "${1:-$UPDATE_TMPDIR}" runtime "${2:-60}" "${3:-60}"
}

# ---------- release 探测 ----------
# 探测仓库最新 release：$1=repo $2=资产映射输出文件 $3=all 允许无 digest 资产；stdout 输出 tag，资产列表写文件。
github_fetch_latest() {
	local repo=$1 out=$2 mode=${3:-} tmp prefix url1 url2 urls url tag assets outdir awkmap
	[ -n "$repo" ] && [ -n "$out" ] || return 1
	awkmap=$GITHUB_ASSETS_AWK
	[ "$mode" = all ] && awkmap=$GITHUB_ASSETS_ALL_AWK
	outdir=${out%/*}
	[ "$outdir" = "$out" ] && outdir=.
	mkdir -p "$outdir" 2>/dev/null || return 1
	tmp="${out}.api.$$"
	prefix=$(github_proxy_prefix)
	url1="${prefix}https://api.github.com/repos/${repo}/releases/latest"
	url2="https://api.github.com/repos/${repo}/releases/latest"
	urls="$url1"
	[ -n "$url2" ] && [ "$url2" != "$url1" ] && urls="$urls
$url2"
	for url in $urls; do
		rm -f "$tmp"
		download_wget "$url" "$tmp" 120 || continue
		[ -s "$tmp" ] || continue
		tag=$(awk '
			/"tag_name"[[:space:]]*:/ {
				l = $0
				sub(/.*"tag_name"[[:space:]]*:[[:space:]]*"/, "", l)
				sub(/".*/, "", l)
				print l
				exit
			}' "$tmp" 2>/dev/null)
		assets=$(awk "$awkmap" "$tmp" 2>/dev/null)
		# 代理偶发返回 200 错误页或截断响应：tag 或资产列表解析不出都视为失败，退下一通道
		if [ -n "$tag" ] && [ -n "$assets" ]; then
			if printf '%s\n' "$assets" > "$out" 2>/dev/null; then
				rm -f "$tmp"
				printf '%s\n' "$tag"
				return 0
			fi
		fi
	done
	rm -f "$tmp"
	return 1
}

# 从资产映射取 sha256（$1=映射 name|digest|size $2=资产名）；无 digest 输出空。
github_asset_digest() {
	local map=$1 name=$2
	printf '%s\n' "$map" | awk -F'|' -v n="$name" '$1 == n { print $2; exit }'
}

# 从资产映射取文件大小（字节；$1=映射 $2=资产名）；无则输出空。
github_asset_size() {
	local map=$1 name=$2
	printf '%s\n' "$map" | awk -F'|' -v n="$name" '$1 == n { print $3; exit }'
}

# 选资产：$1=资产映射 $2=期望名 $3=目标文件 basename。
# 精确命中 → 用；否则在列表里找唯一包含 basename 的项 → 用；仍失败则输出错误与可用列表，返回 1。
github_pick_asset() {
	local map=$1 want=$2 base=$3 hits
	if printf '%s\n' "$map" | awk -F'|' -v n="$want" '$1 == n { print "yes"; exit }' | grep -q yes; then
		printf '%s\n' "$want"
		return 0
	fi
	hits=$(printf '%s\n' "$map" | awk -F'|' -v b="$base" 'index($1, b) > 0 { print $1 }')
	case "$hits" in
	'') ;;
	*)
		local cnt
		cnt=$(printf '%s\n' "$hits" | grep -c .)
		if [ "$cnt" -eq 1 ]; then
			printf '%s\n' "$hits"
			return 0
		fi
		;;
	esac
	printf '%s\n' "$want" >&2
	printf '%s\n' "$map" | awk -F'|' '{ print "  " $1 }' >&2
	return 1
}
