#!/system/bin/sh
# 用法：httpd.sh start|stop|status（仅随开关启停，不自启不保活）。
MODDIR=${0%/*}
[ -n "$MODDIR" ] && [ -d "$MODDIR" ] || exit 1
. "$MODDIR/lib.sh" 2>/dev/null || exit 1
# 取界面语言（日志双语）；端口/监听在 start 分支重读 web.conf，避免父进程缓存旧值
[ -n "$LOAD_CFG_DONE" ] || load_cfg_sh

# 自检走 127.0.0.1 必须直连：busybox wget 不认 no_proxy，http_proxy 会让它拿 502
clear_proxy_env() {
	unset http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY
}

case "$1" in
start)
    httpd_lock_acquire || { webui_log "$(ui_msg 'httpd 启动锁等待超时')"; exit 6; }
    trap 'httpd_lock_release' EXIT
    load_web_conf
    # 目标端口已在监听才算已启动；pid 活着但端口不对（如刚改端口）在锁内清残留重拉
    if svc_running httpd; then
        if ! webui_port_down; then
            exit 0
        fi
        kill_by_name httpd 2>/dev/null
        rm -f "$RUNDIR/httpd.pid"
    fi
    BB=$(webui_find_busybox) || { webui_log "$(ui_msg '启动失败：未找到可用 busybox（含 httpd）')"; exit 2; }
    # 记录实际可用的 busybox 路径：管理器通道 PATH 可能与 boot 环境不同，下载器兜底使用
    printf '%s\n' "$BB" > "$RUNDIR/busybox.path" 2>/dev/null
    # api.cgi 无 exec 位则 CGI 404，自检自修，修不好拒绝启动。
    if [ ! -x "$MODDIR/webroot/cgi-bin/api.cgi" ]; then
        chmod 755 "$MODDIR/webroot/cgi-bin/api.cgi" 2>/dev/null
    fi
    if [ ! -x "$MODDIR/webroot/cgi-bin/api.cgi" ]; then
        webui_log "$(ui_msg '启动失败：api.cgi 无可执行权限（CGI 会 404）')"
        exit 5
    fi
    # 端口被占直接失败（旧实例残留先关外部访问再重开）。探测唯一实现见 lib.sh。
    if webui_port_state; then
        webui_log "$(ui_msg '启动失败：端口 %s 被占用（若为旧实例残留，先关闭外部访问再重开）' "$WEBUI_PORT")"
        exit 3
    fi
    # -h 取绝对路径，-f 前台运行，setsid 独立会话（无则裸启动）。
    case "$MODDIR" in
    /*) HTTPDIR="$MODDIR/webroot" ;;
    *) HTTPDIR=$(pwd)/"$MODDIR/webroot" ;;
    esac
    # mime 补丁：busybox httpd 默认不给 .json 出 Content-Type，浏览器拒绝解析 manifest → 不认 PWA。
    # 写运行时 mime 配置挂 -c（放 run/，随模块卸载清理）；路径强制绝对化——httpd -h 会 chdir，
    # 相对路径在 chdir 后解析必失败；失败仅退化成不能安装 PWA，不影响页面。
    MIMECONF="$RUNDIR/httpd.mime"
    case "$MIMECONF" in
    /*) ;;
    *) MIMECONF=$(pwd)/"$MIMECONF" ;;
    esac
    if printf '%s\n' '.json:application/manifest+json' > "$MIMECONF" 2>/dev/null; then
        MIMEARG="-c $MIMECONF"
    else
        MIMEARG=""
        rm -f "$MIMECONF"
    fi
    if command -v setsid >/dev/null 2>&1; then
        setsid "$BB" httpd -f $MIMEARG -p "$WEBUI_LISTEN:$WEBUI_PORT" -h "$HTTPDIR" >>"$WEBUI_LOG" 2>&1 &
    else
        "$BB" httpd -f $MIMEARG -p "$WEBUI_LISTEN:$WEBUI_PORT" -h "$HTTPDIR" >>"$WEBUI_LOG" 2>&1 &
    fi
    echo "$!" > "$RUNDIR/httpd.pid"
    sleep 1
    if svc_running httpd; then
        # 进程存活≠端口监听，取一次 status 确认链路；0.0.0.0 自检走 127.0.0.1，具体网卡 IP 自检走该 IP。
        SELF_HOST=$WEBUI_LISTEN
        [ "$SELF_HOST" = "0.0.0.0" ] && SELF_HOST=127.0.0.1
        if ( clear_proxy_env; busybox wget -q -O /dev/null "http://$SELF_HOST:$WEBUI_PORT/cgi-bin/api.cgi?a=status" ) 2>/dev/null || \
           ( clear_proxy_env; "$BB" wget -q -O /dev/null "http://$SELF_HOST:$WEBUI_PORT/cgi-bin/api.cgi?a=status" ) 2>/dev/null; then
            webui_log "$(ui_msg 'httpd 已启动（%s:%s，pid=%s）' "$WEBUI_LISTEN" "$WEBUI_PORT" "$(cat "$RUNDIR/httpd.pid" 2>/dev/null)")"
            exit 0
        fi
        webui_log "$(ui_msg '启动失败：httpd 进程存活但 %s:%s 无响应（CGI 链路不通）' "$WEBUI_LISTEN" "$WEBUI_PORT")"
    else
        webui_log "$(ui_msg '启动失败：httpd 进程未存活，请查看 %s' "$WEBUI_LOG")"
    fi
    # 自检失败收尾：杀残留删 pid，防 running 假阳性。
    kill_by_name httpd 2>/dev/null
    rm -f "$RUNDIR/httpd.pid"
    exit 4
    ;;
stop)
	httpd_lock_acquire || { webui_log "$(ui_msg 'httpd 停止锁等待超时')"; exit 6; }
	trap 'httpd_lock_release' EXIT
	# 组杀失败补直杀 pid（防 pid 丢失的孤儿残留）。
	kill_by_name httpd 2>/dev/null
	if svc_running httpd; then
		pid=$(cat "$RUNDIR/httpd.pid" 2>/dev/null | tr -dc '0-9')
		if [ -n "$pid" ] && [ "$pid" -gt 1 ] 2>/dev/null; then
			kill -15 "$pid" 2>/dev/null
			sleep 1
			kill -0 "$pid" 2>/dev/null && kill -9 "$pid" 2>/dev/null
			sleep 0.5
		fi
	fi
	rm -f "$RUNDIR/httpd.pid"
	if svc_running httpd; then
		webui_log "$(ui_msg 'httpd 停止失败，进程仍存活')"
		exit 1
	fi
	webui_log "$(ui_msg 'httpd 已停止')"
	exit 0
	;;
status)
    if svc_running httpd; then
        echo "running"
    else
        echo "stopped"
    fi
    exit 0
    ;;
*)
    echo "$(ui_msg '用法：httpd.sh start|stop|status')" >&2
    exit 1
    ;;
esac
