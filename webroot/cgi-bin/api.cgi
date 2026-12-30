#!/bin/sh
# CGI 网关：鉴权后把 HTTP 请求转给 action.sh（不拼 shell，无注入）。
MODDIR=${0%/*}
# MODDIR 经 SCRIPT_FILENAME 解析（httpd 下 $0 无目录信息）。
if [ -n "$SCRIPT_FILENAME" ]; then
    MODDIR=$SCRIPT_FILENAME
fi
case "$MODDIR" in
*webroot/cgi-bin*) MODDIR=${MODDIR%webroot/cgi-bin*}; MODDIR=${MODDIR%/} ;;
esac
[ -z "$MODDIR" ] && MODDIR=.
[ -n "$MODDIR" ] && [ -d "$MODDIR" ] || exit 1
# 先 cd 模块根再 source，相对路径不漂移。
cd "$MODDIR" 2>/dev/null || exit 1
MODDIR=$(pwd)
. "$MODDIR/lib.sh" 2>/dev/null || exit 1
# 业务函数同进程调用（省掉 sh action.sh 子进程；只定义函数不分发）。
ACTION_SOURCED=1
. "$MODDIR/action.sh" 2>/dev/null || exit 1

cgi_status() {
    # 头体之间空一行，否则 httpd 吞 body。
    # 全响应带安全头：禁嗅探、禁缓存（webuitoken 回传 Token 明文）、导航不带 Referer。
    local hdr='X-Content-Type-Options: nosniff
Cache-Control: no-store
Referrer-Policy: no-referrer'
    [ -n "$2" ] && hdr="$hdr
$2"
    printf 'Status: %s\nContent-Type: application/json\n%s\n\n%s' "$1" "$hdr" "$3"
}

cgi_ok() {
    cgi_status "200 OK" "" "$1"
}

cgi_fail() {
    cgi_status "$1" "" "{\"success\":false,\"error\":\"$(printf '%s' "$2" | json_esc)\"}"
}

# 读 POST 体前校验长度：空体 400，超上限 413（超限必须主 shell exit，包在 $(...) 里拦不住）。
# $1=可选上限（默认 CGI_BODY_MAX；cfgsave 传 CFG_BODY_MAX 容纳 64KB 文件的 base64）
cgi_check_body() {
    local n=${CONTENT_LENGTH:-0} limit=${1:-$CGI_BODY_MAX}
    case "$n" in ''|*[!0-9]*) n=0 ;; esac
    if [ "$n" -le 0 ] 2>/dev/null; then
        cgi_fail "400 Bad Request" "$(ui_msg 请求体为空)"
        exit 0
    fi
    if [ "$n" -gt "$limit" ] 2>/dev/null; then
        cgi_fail "413 Payload Too Large" "$(ui_msg 请求体过大)"
        exit 0
    fi
}

# URL 解码（无尾随换行仍处理最后一行）。
urldec() {
    printf '%s' "$1" | sed -e 's/+/ /g' -e 's/%\([0-9a-fA-F][0-9a-fA-F]\)/\\x\1/g' | while IFS= read -r l || [ -n "$l" ]; do
        printf '%b' "$l"
    done
}

# 取查询参数 $1=名（含 % 才解码）；纯 shell 切分零 fork（原 tr+sed+head+urldec 每请求 5 次）
qparam() {
    local rest=${QUERY_STRING} kv pair found=""
    while [ -n "$rest" ]; do
        kv=${rest%%&*}
        [ "$kv" = "$rest" ] && rest="" || rest=${rest#*&}
        case "$kv" in
        "$1"=*) pair=${kv#*=}; found=1; break ;;
        esac
    done
    [ -n "$found" ] || return 1
    case "$pair" in
    *%*) urldec "$pair" ;;
    *) printf '%s' "$pair" ;;
    esac
}

# 取 Cookie $1=名；纯 shell 逐段切分零 fork（原 tr+sed+sed+head 每请求 4 次）
cookie() {
    local rest=${HTTP_COOKIE} kv
    while [ -n "$rest" ]; do
        kv=${rest%%;*}
        [ "$kv" = "$rest" ] && rest="" || rest=${rest#*;}
        # 浏览器以 "; " 分隔，去掉段首空格后再按名精确匹配（防 MY_SVC_SESS 之类误命中）
        while [ "${kv# }" != "$kv" ]; do kv=${kv# }; done
        case "$kv" in
        "$1="*) printf '%s' "${kv#*=}"; return 0 ;;
        esac
    done
    return 1
}

# 取 Bearer Token。
bearer() {
    case "$HTTP_AUTHORIZATION" in
    Bearer*) printf '%s' "$HTTP_AUTHORIZATION" | sed 's/^Bearer[[:space:]]*//;s/[[:space:]]*$//' ;;
    esac
}

# 路由：PATH_INFO 优先，回退 a=。
route() {
    local r=${PATH_INFO##*/}
    [ -n "$r" ] && [ "$r" != "api.cgi" ] && { printf '%s' "$r"; return; }
    qparam a
}

# Origin 兜底（老 WebView 不认 SameSite）：带 Origin 的主机名须与 Host 一致；头缺失则放行，自定义请求头仍是主防线。
# 只比 host:port 不比 scheme：反代/内网穿透（cloudflared 等）会把 http 升成 https，Origin 的 scheme 必然
# 与 Host 不同，字面整串比较会误判为跨站，导致穿透访问一保存就掉登录。
cgi_origin_ok() {
	[ -n "$HTTP_ORIGIN" ] && [ -n "$HTTP_HOST" ] || return 0
	# 去掉 Origin 的 scheme 前缀（:// 前的部分），余下 host[:port] 与 Host 比对
	local oh=${HTTP_ORIGIN#*://}
	[ "$oh" != "$HTTP_ORIGIN" ] || return 1
	[ "$oh" = "$HTTP_HOST" ]
}

# 审计日志压行：换行/回车转分号，防多行参数伪造日志行（runcmd 分支同款处理）。
log_flat() {
    printf '%s' "$1" | tr '\n\r' ';;'
}

# 鉴权（滑动续期）：命中有效会话则续期，结果经 AUTH_COOKIE 回显。
AUTH_COOKIE=""
auth_check() {
    local t long_only=$1 left
    AUTH_COOKIE=""
    load_cfg_sh
    t=$(cookie SVC_SESS)
    if [ -n "$t" ]; then
        left=$(sess_touch "$t" 2>/dev/null)
        if [ -n "$left" ]; then
            # Cookie 会话必须带自定义请求头：跨站表单/fetch 伪造不了该头，挡 CSRF-RCE
            [ "$HTTP_X_REQUESTED_WITH" = "XMLHttpRequest" ] || return 1
            # 老 WebView 不认 SameSite，Origin 同源兜底（头缺失放行）
            cgi_origin_ok || return 1
            AUTH_COOKIE="Set-Cookie: SVC_SESS=$t; HttpOnly; Path=/; SameSite=Lax; Max-Age=$left"
            return 0
        fi
    fi
    t=$(bearer)
    if [ -n "$t" ]; then
        left=$(sess_touch "$t" 2>/dev/null)
        if [ -n "$left" ]; then
            AUTH_COOKIE="Set-Cookie: SVC_SESS=$t; HttpOnly; Path=/; SameSite=Lax; Max-Age=$left"
            return 0
        fi
        [ -n "$WEBUI_TOKEN" ] && [ "$t" = "$WEBUI_TOKEN" ] && return 0
    fi
    if [ "$long_only" = "1" ]; then
        t=$(qparam token)
        [ -n "$t" ] && [ -n "$WEBUI_TOKEN" ] && [ "$t" = "$WEBUI_TOKEN" ] && return 0
    fi
    return 1
}

# 带续期 Cookie 的 200（无续期走普通 cgi_ok）。
cgi_authed() {
    if [ -n "$AUTH_COOKIE" ]; then
        cgi_status "200 OK" "$AUTH_COOKIE" "$1"
    else
        cgi_ok "$1"
    fi
}
# 从 POST 表单取字段 $1=名。
form_field() {
    printf '%s' "$FORM_BODY" | tr '&' '\n' | sed -n "s/^$1=//p" | head -n 1 | { IFS= read -r v || [ -n "$v" ]; urldec "$v"; }
}

R=$(route)
[ -n "$R" ] || { cgi_fail "404 Not Found" "$(ui_msg 未知接口)"; exit 0; }

# 所有分支都依赖配置变量（status 读哈希、login 读哈希/Token/TTL），故不可整体跳过
load_cfg_sh

# 仍是默认密码时，外部通道只放行改密相关接口；业务接口统一 403（whoami/logout/webuipasswd/login 例外）
require_password_changed() {
    [ "$WEBUI_PASSWORD_DEFAULT" = "1" ] || return 0
    cgi_fail "403 Forbidden" "$(ui_msg '请先修改默认密码')"
    exit 0
}

case "$R" in
status)
    if [ -n "$WEBUI_PASSWORD_HASH" ]; then hp=1; else hp=0; fi
    LANG_OUT=zh
    [ "$UI_LANG" = "en" ] && LANG_OUT=en
    cgi_ok "{\"online\":true,\"has_password\":$hp,\"language\":\"$LANG_OUT\"}"
    ;;
login)
    [ "$REQUEST_METHOD" = "POST" ] || { cgi_fail "405 Method Not Allowed" "$(ui_msg '仅支持 POST')"; exit 0; }
    if fail_locked; then
        cgi_status "429 Too Many Requests" "Retry-After: $FAIL_LOCK" "{\"success\":false,\"error\":\"$(ui_msg '尝试过多，请 %s 秒后再试' "$FAIL_LOCK")\"}"
        exit 0
    fi
    cgi_check_body
    webui_ensure_password_config || { cgi_fail "500 Internal Server Error" "$(ui_msg '配置写入失败')"; exit 0; }
    FORM_BODY=$(cat)
    PW=$(form_field password)
    TK=$(form_field token)
    ok=""; via_token=""
    if [ -n "$PW" ] && [ -n "$WEBUI_PASSWORD_HASH" ]; then
        webui_check_password "$PW" "$WEBUI_PASSWORD_HASH" && ok=1
    fi
    if [ -z "$ok" ] && [ -n "$TK" ] && [ -n "$WEBUI_TOKEN" ] && [ "$TK" = "$WEBUI_TOKEN" ]; then
        ok=1; via_token=1
    fi
    if [ -z "$ok" ]; then
        fail_add
        webui_log "$(ui_msg '登录失败：%s' "$(client_ip)")"
        cgi_fail "401 Unauthorized" "$(ui_msg '密码或 Token 错误')"
        exit 0
    fi
    fail_clear
    # 顺带清过期失败计数（当前 IP 的已由 fail_clear 删除）。
    fail_sweep
    # 密码会话按 SESS_TTL，Token 会话按 TOKEN_DAYS 天。
    if [ -n "$via_token" ]; then TTL=$((TOKEN_DAYS * 86400)); is_tsess=1; else TTL=$SESS_TTL; is_tsess=""; fi
    OLDSESS=$(cookie SVC_SESS)
    if [ -n "$OLDSESS" ]; then
        LEFT=$(sess_left "$OLDSESS")
        if [ -n "$LEFT" ]; then
            webui_log "$(ui_msg '登录成功（会话复用）：%s' "$(client_ip)")"
            cgi_status "200 OK" "Set-Cookie: SVC_SESS=$OLDSESS; HttpOnly; Path=/; SameSite=Lax; Max-Age=$LEFT" '{"success":true,"reused":true}'
            exit 0
        fi
    fi
    # 新建会话前清过期文件（有效会话不动，多设备共存）。
    sess_sweep
    SESS=$(webui_gen_token) || { cgi_fail "500 Internal Server Error" "$(ui_msg 会话生成失败)"; exit 0; }
    sess_write "$SESS" "$(($(date +%s) + TTL))" "$is_tsess"
    webui_log "$(ui_msg '登录成功：%s' "$(client_ip)")"
    cgi_status "200 OK" "Set-Cookie: SVC_SESS=$SESS; HttpOnly; Path=/; SameSite=Lax; Max-Age=$TTL" '{"success":true}'
    ;;
logout)
    auth_check 0 || { cgi_fail "401 Unauthorized" "$(ui_msg 未登录)"; exit 0; }
    # 删会话文件（两前缀都清，非法值跳过）。
    for T in "$(cookie SVC_SESS)" "$(bearer)"; do
        case "$T" in ''|*[!A-Za-z0-9]*) ;; *) rm -f "$WEBUI_SESS_PREFIX$T" "$WEBUI_TSESS_PREFIX$T" ;; esac
    done
    cgi_status "200 OK" "Set-Cookie: SVC_SESS=; HttpOnly; Path=/; Max-Age=0" '{"success":true}'
    ;;
webuitoken)
    # 仅会话 Cookie 可查（防 ?token= 进代理日志扩散）。
    TOKEN_SESS=$(cookie SVC_SESS)
    sess_valid "$TOKEN_SESS" || { cgi_fail "401 Unauthorized" "$(ui_msg 未登录)"; exit 0; }
    require_password_changed
    # 仅 Token 会话（tsess_*）显示剩余天数；密码会话不冒充 Token 有效期
    LEFT_DAYS=""
    if [ -f "$WEBUI_TSESS_PREFIX$TOKEN_SESS" ]; then
        TOKEN_LEFT=$(sess_left "$TOKEN_SESS" 2>/dev/null)
        case "$TOKEN_LEFT" in
        ''|*[!0-9]*) ;;
        *) LEFT_DAYS=$(( (TOKEN_LEFT + 86399) / 86400 )) ;;
        esac
    fi
    OUT=$(api_webui_token_show "$LEFT_DAYS" 2>/dev/null)
    cgi_authed "$OUT"
    ;;
whoami)
    # 登录态自检（滑动续期，每次有效访问续满 TTL）；顺带告知是否仍为默认密码。
    if auth_check 0; then
        if [ "$WEBUI_PASSWORD_DEFAULT" = "1" ]; then mc=true; else mc=false; fi
        cgi_authed "{\"success\":true,\"authed\":true,\"must_change_password\":$mc}"
    else
        cgi_fail "401 Unauthorized" "$(ui_msg 未登录)"
    fi
    ;;
webuistatus)
    # 浏览器只读（改密/开关走管理器）。
    if auth_check 0; then
        require_password_changed
        OUT=$(api_webui_status 2>/dev/null)
        cgi_authed "$OUT"
    else
        cgi_fail "401 Unauthorized" "$(ui_msg 未登录)"
    fi
    ;;
webuilocalip)
    # 仅返回本机局域网 IP 供监听地址下拉选择（只读）。
    if auth_check 0; then
        require_password_changed
        OUT=$(api_webui_local_ip 2>/dev/null)
        cgi_authed "$OUT"
    else
        cgi_fail "401 Unauthorized" "$(ui_msg 未登录)"
    fi
    ;;
webuipasswd|webuiregen)
    auth_check 0 || { cgi_fail "401 Unauthorized" "$(ui_msg 未登录)"; exit 0; }
    # 改密是首次登录唯一放行的操作；Token 轮换仍需先完成改密
    [ "$R" = webuiregen ] && require_password_changed
    webui_log "$(ui_msg '%s：%s' "$([ "$R" = webuiregen ] && ui_msg '重新生成长期 Token' || ui_msg '修改访问密码')" "$(client_ip)")"
    # regen 不读表单；passwd 限 POST 并校验体长。
    case "$R" in
    webuipasswd)
        [ "$REQUEST_METHOD" = "POST" ] || { cgi_fail "405 Method Not Allowed" "$(ui_msg '仅支持 POST')"; exit 0; }
        cgi_check_body
        FORM_BODY=$(cat)
        ;;
    esac
    case "$R" in
    webuipasswd)
        PW=$(form_field password)
        OLD=$(form_field old)
        OUT=$(printf 'password=%s\nold=%s\n' \
            "$(printf '%s' "$PW" | base64 2>/dev/null | tr -d '\n')" \
            "$(printf '%s' "$OLD" | base64 2>/dev/null | tr -d '\n')" \
            | api_webui_set_password 2>/dev/null)
        ;;
    *) OUT=$(api_webui_regen_token 2>/dev/null) ;;
    esac
    cgi_authed "$OUT"
    ;;
webuistart|webuistop|webuiconfsave)
    # 开关与监听/登录参数仅管理器可改（避免外部直连改端口自断连接），CGI 不代理。
    cgi_fail "403 Forbidden" "$(ui_msg 请在管理器内操作)"
    ;;
svcstatus|svcusage|svcdetail|getsettings|getservices|getfunc|binlist|binlistrefresh|binliststatus|bincheck|binremove|bindownload|bindlstatus|bindlstop|savesettings|saveservices|start|stop|logs|readlog|clearlog|runcmd|runcmdtermux|getupdates|saveupdates|updatecheck|updateone|updateall|updatestatus|updatestop|cfgls|cfgread|cfgsave)
    auth_check 1 || { cgi_fail "401 Unauthorized" "$(ui_msg 未登录)"; exit 0; }
    require_password_changed
    # 滑动过期：每次有效访问续满 TTL，锁屏回来不断登。
    case "$R" in
    svcstatus) SUB=status ;;
    *) SUB=$R ;;
    esac
    case "$SUB" in
    getsettings)
        # 出站过滤哈希与 Token 明文。
        OUT=$(api_get_settings 2>/dev/null | sed 's/"webui_password_hash":"[^"]*"/"webui_password_hash":""/; s/"webui_token":"[^"]*"/"webui_token":""/')
        cgi_authed "$OUT"
        ;;
    getservices)
        OUT=$(api_get_services 2>/dev/null)
        cgi_authed "$OUT"
        ;;
    getfunc)
        OUT=$(api_get_func 2>/dev/null)
        cgi_authed "$OUT"
        ;;
    binlist)
        P1=$(qparam p1)
        OUT=$(api_get_binlist "$P1" 2>/dev/null)
        cgi_authed "$OUT"
        ;;
    binlistrefresh)
        P1=$(qparam p1)
        OUT=$(api_binlist_refresh "$P1" 2>/dev/null)
        cgi_authed "$OUT"
        ;;
    binliststatus)
        P1=$(qparam p1)
        OUT=$(api_binlist_status "$P1" 2>/dev/null)
        cgi_authed "$OUT"
        ;;
    getupdates)
        OUT=$(api_get_updates 2>/dev/null)
        cgi_authed "$OUT"
        ;;
    updatecheck)
        OUT=$(api_update_check 2>/dev/null)
        cgi_authed "$OUT"
        ;;
    cfgsave)
        # 写配置文件：查询参数带 type/服务名，body 为 content=<base64>
        cgi_check_body "$CFG_BODY_MAX"
        P1=$(qparam p1)
        P2=$(qparam p2)
        webui_log "$(ui_msg '保存配置文件：%s（%s）' "$(log_flat "${P1:-?}/${P2:-?}")" "$(client_ip)")"
        OUT=$(cat | api_save_cfg "$P1" "$P2" 2>/dev/null)
        cgi_authed "$OUT"
        ;;
    savesettings|saveservices|saveupdates|runcmd|runcmdtermux)
        # body 透传 stdin；空 body 直接拒，防“已保存”假成功。
        cgi_check_body
        case "$SUB" in
        savesettings) webui_log "$(ui_msg '保存设置项：%s' "$(client_ip)")"; OUT=$(cat | api_save_settings 2>/dev/null) ;;
        saveservices) webui_log "$(ui_msg '保存服务项：%s' "$(client_ip)")"; OUT=$(cat | api_save_services 2>/dev/null) ;;
        saveupdates) webui_log "$(ui_msg '保存更新配置：%s' "$(client_ip)")"; OUT=$(cat | api_save_updates 2>/dev/null) ;;
        runcmd) BODY=$(cat); webui_log "$(ui_msg '测试命令（普通）来源 %s：%s' "$(client_ip)" "$(printf '%s' "$BODY" | tr '\n' ';')")"; OUT=$(printf '%s' "$BODY" | api_run_cmd 2>/dev/null) ;;
        runcmdtermux) BODY=$(cat); webui_log "$(ui_msg '测试命令（Termux）来源 %s：%s' "$(client_ip)" "$(printf '%s' "$BODY" | tr '\n' ';')")"; OUT=$(printf '%s' "$BODY" | api_run_cmd termux 2>/dev/null) ;;
        esac
        cgi_authed "$OUT"
        ;;
    start|stop|readlog|clearlog|updateone|updateall|updatestatus|updatestop|bincheck|binremove|bindownload|bindlstatus|bindlstop|svcdetail|cfgls|cfgread)
        # 查询参数转 argv（白名单函数直调，参数经 valid_name 校验）。
        P1=$(qparam p1)
        P2=$(qparam p2)
        case "$SUB" in
        bincheck)
            OUT=$(api_bin_check "$P1" "$P2" 2>/dev/null)
            ;;
        binremove)
            webui_log "$(ui_msg '删除资源：%s（%s）' "$(log_flat "${P1:-?}")" "$(client_ip)")"
            OUT=$(api_bin_remove "$P1" "$P2" 2>/dev/null)
            ;;
        bindownload)
            webui_log "$(ui_msg '启动下载：%s（%s）' "$(log_flat "${P1:-?}")" "$(client_ip)")"
            OUT=$(api_bindownload "$P1" "$P2" 2>/dev/null)
            ;;
        bindlstatus)
            OUT=$(api_bindl_status 2>/dev/null)
            ;;
        bindlstop)
            webui_log "$(ui_msg '停止下载任务（%s）' "$(client_ip)")"
            OUT=$(api_bindl_stop 2>/dev/null)
            ;;
        start) webui_log "$(ui_msg '启动服务：%s（%s）' "$(log_flat "${P2:-$P1}")" "$(client_ip)")"; OUT=$(api_start_service "$P1" "$P2" 2>/dev/null) ;;
        stop) webui_log "$(ui_msg '停止服务：%s（%s）' "$(log_flat "${P1:-?}")" "$(client_ip)")"; OUT=$(api_stop_service "$P1" 2>/dev/null) ;;
        svcdetail) OUT=$(api_get_detail "$P1" 2>/dev/null) ;;
        readlog) OUT=$(api_read_log "$P1" "$P2" 2>/dev/null) ;;
        cfgls) OUT=$(api_list_cfg "$P1" "$P2" 2>/dev/null) ;;
        cfgread) OUT=$(api_read_cfg "$P1" "$P2" 2>/dev/null) ;;
        clearlog)
            webui_log "$(ui_msg '清空日志：%s（%s）' "$(log_flat "${P1:-?}")" "$(client_ip)")"
            if clear_log "$P1"; then OUT='{"success":true}'; else OUT="{\"success\":false,\"error\":\"$(ui_msg 名称不合法)\"}"; fi
            ;;
        updateone)
            webui_log "$(ui_msg '触发更新：%s（%s）' "$(log_flat "${P1:-?}")" "$(client_ip)")"
            OUT=$(api_update_start one "$P1" 2>/dev/null)
            ;;
        updateall)
            webui_log "$(ui_msg '触发全部更新（%s）' "$(client_ip)")"
            OUT=$(api_update_start all 2>/dev/null)
            ;;
        updatestatus)
            OUT=$(api_update_status 2>/dev/null)
            ;;
        updatestop)
            webui_log "$(ui_msg '停止更新任务（%s）' "$(client_ip)")"
            OUT=$(api_update_stop 2>/dev/null)
            ;;
        esac
        cgi_authed "$OUT"
        ;;
    *)
        case "$SUB" in
        status) OUT=$(api_get_status 2>/dev/null) ;;
        svcusage) OUT=$(api_get_usage 2>/dev/null) ;;
        logs) OUT=$(api_get_logs 2>/dev/null) ;;
        esac
        cgi_authed "$OUT"
        ;;
    esac
    ;;
*)
    cgi_fail "404 Not Found" "$(ui_msg 未知接口)"
    ;;
esac
exit 0
