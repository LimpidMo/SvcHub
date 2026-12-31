#!/system/bin/sh
# SvcHub 保活守护：单实例、按 interval 巡检、主 shell 内直接启动/停止、disable 时收尾退出。
# 测试 source 时只定义函数不执行主流程（SVCHUB_SUPERVISOR_LIB=1）
if [ "${SVCHUB_SUPERVISOR_LIB:-0}" != "1" ]; then
	MODDIR=${0%/*}
	[ -n "$MODDIR" ] && [ -d "$MODDIR" ] || exit 1
	. "$MODDIR/lib.sh" 2>/dev/null || exit 1

	# 单实例（supervisor 自身防重复）
	if old=$(pidfile_alive "$SPPID" 2>/dev/null); then
		sup_log "$(ui_msg 'supervisor 已在运行 (old=%s)，退出' "$old")"
		exit 0
	fi
	echo "$$" > "$SPPID"
	sup_log "$(ui_msg 'supervisor 启动 pid=%s' "$$")"
fi

# 启动等待上限（秒）：等系统启动/解锁/su 共用预算，超时后继续巡检
BOOT_WAIT_MAX=300

# 分三阶段等待，全部就绪后才进行首次巡检：
# 阶段一（系统启动）：sys.boot_completed=1 且开机动画结束（init.svc.bootanim=stopped）
# 阶段二（用户解锁）：sys.user.0.ce_available=true（FBE 设备首次解锁后 CE 存储才可用，服务目录与 Termux 数据此时才可访问）
# 阶段三（su 就绪）：su 二进制已挂载可用（KernelSU/Magisk/APatch 启动后期才提供）
# 联调跳过：SVCHUB_MOCK=1 时（仅在开发调式沙盒时有效）
wait_boot_stages() {
	local i=0 stage=1 boot_done= anim_done= ce_state= su_state su_bin
	if [ "$SVCHUB_MOCK" = "1" ]; then
		sup_log "$(ui_msg 'mock 环境，跳过启动等待，直接巡检')"
		return 0
	fi
	while [ "$i" -lt "$BOOT_WAIT_MAX" ]; do
		if [ "$stage" -eq 1 ]; then
			boot_done=$(getprop sys.boot_completed 2>/dev/null)
			anim_done=$(getprop init.svc.bootanim 2>/dev/null)
			if { [ "$boot_done" = "1" ] || [ "$boot_done" = "true" ]; } &&
				{ [ -z "$anim_done" ] || [ "$anim_done" = "stopped" ]; }; then
				sup_log "$(ui_msg '系统启动完成')"
				stage=2
			fi
		elif [ "$stage" -eq 2 ]; then
			ce_state=$(getprop sys.user.0.ce_available 2>/dev/null)
			[ -n "$LOAD_CFG_DONE" ] || load_cfg_sh
			# 只认服务目录真实可读（ce_available 仅记日志，空串/提前为 true 都不作放行依据）
			# 服务目录尚不存在时尝试创建，创建成功即证明 CE 存储已解锁
			if ls "$SERVER_DIR" >/dev/null 2>&1 ||
				{ [ ! -e "$SERVER_DIR" ] && mkdir -p "$SERVER_DIR" 2>/dev/null; }; then
				sup_log "$(ui_msg '设备解锁，服务存储可访问')"
				stage=3
			fi
		else
			if su_bin=$(get_su_bin 2>/dev/null); then
				sup_log "$(ui_msg 'su 就绪：%s，开始巡检' "$su_bin")"
				break
			fi
		fi
		sleep 1
		i=$((i + 1))
	done
	if [ "$i" -ge "$BOOT_WAIT_MAX" ]; then
		if get_su_bin >/dev/null 2>&1; then su_state=yes; else su_state=no; fi
		sup_log "$(ui_msg '等待系统启动/解锁/su 超时(%ss)，继续巡检 (boot=%s anim=%s ce=%s su=%s)' "$BOOT_WAIT_MAX" "$boot_done" "$anim_done" "$ce_state" "$su_state")"
	fi
}

# 周期版本检查：到点后后台拉起 updater.sh check（只探测版本，不替换文件）。
# 间隔取 setting.conf 的 update_check_interval（0=关闭）；上次检查时间记 run/update_last_check。
# 主循环与 sleep_slice 每分片都调用：开机首轮立即判一次，之后误差上界=分片大小（≤60s）。
# 已有更新任务在跑则跳过（单实例锁由 updater.sh 自己兜底，这里先判省一次 fork）。
periodic_update_check() {
	local interval now last
	[ -n "$LOAD_CFG_DONE" ] || load_cfg_sh
	interval=$UPDATE_CHECK_INTERVAL
	case "$interval" in
	3600|86400|604800) ;;
	*) return 0 ;;
	esac
	now=$(date +%s)
	# read 内建读时间戳（每分片都会走到，免 cat/tr 两次 fork）
	last=""
	[ -f "$UPDATE_LAST_CHECK" ] && read -r last < "$UPDATE_LAST_CHECK" 2>/dev/null
	case "$last" in
	''|*[!0-9]*) last=0 ;;
	esac
	[ $((now - last)) -ge "$interval" ] || return 0
	# 上一任务还在跑：本轮不重排，直接返回（下次巡检再试）
	pidfile_alive "$UPDATE_PID" >/dev/null && return 0
	# 先写时间戳再拉起：即使拉起失败也不至于每轮重复尝试
	printf '%s\n' "$now" > "$UPDATE_LAST_CHECK" 2>/dev/null
	setsid sh "$MODDIR/updater.sh" check </dev/null >>"$UPDATE_LOG" 2>&1 &
	return 0
}

# 巡检后的分片休眠：长间隔拆成 <=60s 的分片，每片后重读配置，实现间隔热更新；
# 防止从 3600s 调回 120s 需等待整个旧周期才能生效。
# 期间实时响应：disable 提前结束、定时窗边沿（进窗停全部/出窗立即巡检）、Wi-Fi 策略变化。
sleep_slice() {
	# $1=周期锚点（主循环巡检开始时刻的 epoch）：省略时退化为当前时刻
	local start=${1:-$(date +%s)} now chunk target=$SLEEP_INTERVAL old_target
	# 入口取当前屏幕/解锁状态，避免开机即锁屏时误触发边沿
	SLICE_SCREEN_SEEN=$SCREEN_ON
	SLICE_UNLOCK_SEEN=$SCREEN_UNLOCK_OK
	while :; do
		# disable 优先响应，避免睡完整个长周期
		[ -f "$DISABLE_FILE" ] && break

		now=$(date +%s)
		chunk=$((start + target - now))
		[ "$chunk" -le 0 ] && break
		[ "$chunk" -gt 60 ] && chunk=60
		# 亮屏启停开启时：熄屏（等亮屏边沿）与亮屏锁屏中（等解锁边沿）压到 10s 短分片，以便快速识别到亮屏解锁恢复巡检
		if [ "$SCREEN_SERVICE_ENABLED" = "1" ] && [ "$chunk" -gt 10 ]; then
			if [ "$SCREEN_ON" != "1" ] || [ "$SCREEN_UNLOCK_OK" != "1" ]; then
				chunk=10
			fi
		fi

		sleep "$chunk" || break

		# 每片后重读设置，检查间隔是否被修改（服务行只在轮首读，分片不碰）
		old_target=$target
		LOAD_CFG_DONE=""
		load_cfg_sh
		target=$SLEEP_INTERVAL
		# 每片按当前配置同步唤醒锁（开关切换后最迟一个分片生效）
		wake_lock_sync
		if [ "$target" != "$old_target" ]; then
			sup_log "$(ui_msg '检查间隔更新为 %ss' "$target")"
		fi
		# 版本检查也按分片判到期：误差上界=分片大小，不被巡检间隔（可到小时级）放大
		periodic_update_check
		# 边沿检查要求立即巡检时结束休眠
		slice_tick || break
	done
}

# 分片边沿检查与保活：定时窗、屏幕/解锁、Wi-Fi、httpd。
# 返回 1 表示需要立即结束休眠进入巡检，0 表示继续。
slice_tick() {
	local old_policy now_in

	# 定时停止窗边沿检测（放 Wi-Fi 检查之前：先停后禁启，避免本分片 Wi-Fi 把刚停的拉起）
	# 仅边沿动作 + 写 schedule.log，分片内无变化零输出
	# 关闭状态静默：不警告、不写无效日志；窗内关闭则退出并立即巡检恢复
	if [ "$SCHEDULE_ENABLED" != "1" ]; then
		if [ "$SCHED_IN_WINDOW" = "1" ]; then
			SCHED_IN_WINDOW="0"
			sched_log "$(ui_msg '定时启停已关闭，恢复巡检')"
			PATROL_RESUME=sched
			return 1
		fi
		SCHED_WARNED=""
	elif [ -n "$SCHEDULE_STOP" ] && [ -n "$SCHEDULE_START" ]; then
		if sched_in_window "$SCHEDULE_STOP" "$SCHEDULE_START" "$(date '+%H:%M')"; then
			now_in=1
		else
			now_in=0
		fi
		if [ "$now_in" != "$SCHED_IN_WINDOW" ]; then
			SCHED_IN_WINDOW="$now_in"
			if [ "$now_in" = "1" ]; then
				stop_all
				sched_log "$(ui_msg '进入定时停止窗（%s~%s），已停止全部服务' "$SCHEDULE_STOP" "$SCHEDULE_START")"
			else
				sched_log "$(ui_msg '退出定时停止窗（%s~%s），立即巡检恢复服务' "$SCHEDULE_STOP" "$SCHEDULE_START")"
				PATROL_RESUME=sched
				return 1
			fi
		fi
	elif [ -n "$SCHEDULE_STOP" ] || [ -n "$SCHEDULE_START" ]; then
		# 半配置（时间非法或缺一边，含 stop==start）：视为窗外，仅首次警告一次
		if [ "$SCHED_IN_WINDOW" = "1" ]; then
			SCHED_IN_WINDOW="0"
			sched_log "$(ui_msg '退出定时停止窗（%s~%s），立即巡检恢复服务' "$SCHEDULE_STOP" "$SCHEDULE_START")"
			PATROL_RESUME=sched
			return 1
		fi
		if [ -z "$SCHED_WARNED" ]; then
			sched_log "$(ui_msg '定时时间配置无效（stop=%s start=%s），已暂停定时启停' "$SCHEDULE_STOP" "$SCHEDULE_START")"
			SCHED_WARNED="1"
		fi
	else
		SCHED_IN_WINDOW="0"
		SCHED_WARNED=""
	fi

	# 屏幕/解锁边沿：亮屏且已解锁才结束休眠进巡检恢复，锁屏中亮屏只等解锁边沿
	refresh_screen_gate
	if [ "$SCREEN_ON" != "$SLICE_SCREEN_SEEN" ]; then
		SLICE_SCREEN_SEEN=$SCREEN_ON
		# 同步解锁态：熄屏期间 SCREEN_UNLOCK_OK 恒 1，不同步会掩盖随后的 0→1 解锁边沿
		SLICE_UNLOCK_SEEN=$SCREEN_UNLOCK_OK
		if [ "$SCREEN_ON" = "1" ]; then
			if [ "$SCREEN_UNLOCK_OK" = "1" ]; then
				if [ "$SCHED_IN_WINDOW" = "1" ]; then
					# 定时窗优先级高于亮屏恢复：窗内不恢复，日志如实说明
					screen_log "$(ui_msg '亮屏且已解锁，定时停止窗内，暂停拉起')"
				else
					screen_log "$(ui_msg '亮屏且已解锁，立即巡检恢复服务')"
					PATROL_RESUME=screen
					return 1
				fi
			else
				screen_log "$(ui_msg '亮屏（锁屏中，待解锁后恢复）')"
			fi
		else
			stop_all "$SCREEN_SERVICE_NAMES"
			screen_log "$(ui_msg '进入熄屏，停止非白名单服务')"
		fi
	elif [ "$SCREEN_ON" = "1" ] && [ "$SCREEN_UNLOCK_OK" != "$SLICE_UNLOCK_SEEN" ]; then
		SLICE_UNLOCK_SEEN=$SCREEN_UNLOCK_OK
		if [ "$SCREEN_UNLOCK_OK" = "1" ]; then
			if [ "$SCHED_IN_WINDOW" = "1" ]; then
				screen_log "$(ui_msg '亮屏已解锁，定时停止窗内，暂停拉起')"
			else
				screen_log "$(ui_msg '亮屏已解锁，立即巡检恢复服务')"
				PATROL_RESUME=screen
				return 1
			fi
		else
			screen_log "$(ui_msg '亮屏又进入锁屏（不拉起，运行中服务保留）')"
		fi
	fi

	# Wi-Fi 策略变化检测与同步（在分片休眠中实时响应网络变化，无需等待下一个完整巡检周期）
	# 窗内 sync 的 do_start 分支已被 SCHED_IN_WINDOW 守卫禁启（见 lib.sh），只执行停止分支
	old_policy=$WIFI_POLICY
	calc_wifi_policy
	if [ "$WIFI_POLICY" != "$old_policy" ]; then
		sync_wifi_service_policy "$WIFI_POLICY" on
		sync_wifi_service_policy "$WIFI_POLICY" off
	fi

	# 外部访问保活：启用且有密码、httpd 未运行或端口无监听则拉起。
	# 断网/省电后进程可能活着但监听 socket 被 ROM 摘除（pid 探活探不出），端口探活补盲区。
	if [ "$WEBUI_ENABLED" = "1" ] && [ -n "$WEBUI_PASSWORD_HASH" ]; then
		# web.conf 不走 load_cfg_sh 缓存，保活前重读端口防按旧端口误探活
		load_web_conf
		if ! svc_running httpd || webui_port_down; then
			sh "$MODDIR/httpd.sh" start >/dev/null 2>&1 && \
				webui_log "$(ui_msg 'httpd 保活拉起（分片巡检）')" || \
				webui_log "$(ui_msg 'httpd 保活拉起失败，见 webui.log')"
		fi
	fi

	return 0
}

[ "${SVCHUB_SUPERVISOR_LIB:-0}" = "1" ] && return 0 2>/dev/null || true

wait_boot_stages

# 首轮加载一次配置
load_cfg_sh
# 按配置立即同步唤醒锁（手工重启 supervisor 时也能马上生效）
wake_lock_sync

# 定时停止窗首轮判定：重启落在窗内直接守住，巡检不拉起（无需持久化名单）
SCHED_IN_WINDOW="0"
SCHED_WARNED=""
# 窗内已说明标记：进窗首轮在 supervisor.log 说明一次，窗内期间静默
SCHED_LOGGED=""
# 边沿恢复放行标记：出停止窗(sched)/亮屏解锁(screen)的立即巡检不受自动巡检禁用影响
PATROL_RESUME=""
# 开机首轮放行标记：自动巡检关闭时也要拉起一次 auto=true 服务（关巡检≠不开机自启）
PATROL_BOOT="1"
if [ "$SCHEDULE_ENABLED" = "1" ] && [ -n "$SCHEDULE_STOP" ] && [ -n "$SCHEDULE_START" ]; then
	if sched_in_window "$SCHEDULE_STOP" "$SCHEDULE_START" "$(date '+%H:%M')"; then
		SCHED_IN_WINDOW="1"
		sched_log "$(ui_msg 'supervisor 启动时已在定时停止窗内（%s~%s），暂停拉起' "$SCHEDULE_STOP" "$SCHEDULE_START")"
	fi
fi

# 屏幕/解锁门控首轮判定：开机即熄屏或锁屏则本轮巡检不拉起非白名单服务
# （此时无受管服务在跑，不需 stop_all）
refresh_screen_gate
if [ "$SCREEN_ON" != "1" ]; then
	screen_log "$(ui_msg '启动时熄屏，暂停非白名单拉起')"
elif [ "$SCREEN_UNLOCK_OK" != "1" ]; then
	screen_log "$(ui_msg '启动时亮屏未解锁（锁屏中），暂停拉起')"
fi

while :; do
	if [ -f "$DISABLE_FILE" ]; then
		sup_log "$(ui_msg '检测到 disable，停止全部受管服务')"
		stop_all
		sh "$MODDIR/httpd.sh" stop >/dev/null 2>&1
		wake_lock_release
		rm -f "$SPPID"
		exit 0
	fi

	# 周期锚定巡检开始时刻：巡检/轮转/更新检查的耗时从本周期间隔内扣除，避免逐周期累积漂移
	cycle_start=$(date +%s)
	patrol_once
	rotate_all_logs
	periodic_update_check

	sleep_slice "$cycle_start"
done
