#!/system/bin/sh
CONF_DIR="/data/adb/fk-samsung"
GUARD_PID="$CONF_DIR/guard.pid"
MODDIR=${0%/*}
[ "$MODDIR" != "$0" ] || MODDIR=.
. "$MODDIR/recovery.sh" || exit 1
_rc=0
_stop_result=''
guard_failed && _stop_result=retry

if [ -f "$GUARD_PID" ]; then
  PID=""
  read -r PID < "$GUARD_PID" 2>/dev/null || true
  case "$PID" in
    ""|*[!0-9]*) PID="" ;;
  esac
  if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null && [ -r "/proc/$PID/cmdline" ]; then
    case "$(tr '\0' ' ' < "/proc/$PID/cmdline" 2>/dev/null)" in
      *charging_guard.sh*)
        kill "$PID" 2>/dev/null || true
        sleep 1
        if kill -0 "$PID" 2>/dev/null && [ -r "/proc/$PID/cmdline" ]; then
          case "$(tr '\0' ' ' < "/proc/$PID/cmdline" 2>/dev/null)" in
            *charging_guard.sh*) kill -9 "$PID" 2>/dev/null || true ;;
          esac
        fi
        ;;
    esac
  fi
fi
pkill -f "[f]k-samsung/charging_guard.sh" 2>/dev/null || true

if [ "$_stop_result" != retry ] && guard_failed; then _stop_result=failed; fi
if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null; then _stop_result=failed; fi
record_stop /sys/class/power_supply/battery "$_stop_result" || _rc=1
rmmod qi2_mpp_unlock 2>/dev/null || true
rmmod dc_step_unlock 2>/dev/null || true
[ -w /sys/class/power_supply/battery/mag_cover ] && echo 0 > /sys/class/power_supply/battery/mag_cover 2>/dev/null || true

rm -f /data/data/com.sec.android.sdhms/ssrm.disable \
      /data/data/com.sec.android.sdhms/sdhms_cooldown_disable \
      /data/system/ssrm.disable \
      /data/system/ssrm_v2.cooldown_disable \
      /data/system/heavyuser.disable

setprop persist.vendor.btcon.disable 0 2>/dev/null || true
if [ ! -f "$CONF_DIR/preferences.tracked" ]; then
  echo '旧版修改前的性能与充电偏好未知，请人工核对。' >&2
fi
# The module directory may disappear before Android Settings is available.
# Pass the helper text to the existing deferred job, never the backup contents.
_defer=0
if [ "$(getprop sys.boot_completed 2>/dev/null)" = 1 ] || {
  # A repeated uninstall with no pending snapshots needs no Settings access.
  [ ! -e "$PREF_DIR/global.restricted_device_performance" ] &&
  [ ! -e "$PREF_DIR/system.super_fast_charging" ] &&
  [ ! -e "$PREF_DIR/system.adaptive_fast_charging" ]
}; then
  restore_preferences || _rc=1
else
  # Waiting here can block boot. A detached job cannot confirm success to us.
  _rc=1
  _defer=1
  save_record "$PREF_DIR/error" '等待系统启动，偏好恢复尚未核验' || echo '无法保存待核验状态。' >&2
  printf '卸载恢复未确认：偏好将在启动后尝试恢复。备份保留在 %s，请核对恢复结果。\n' "$PREF_DIR" >&2
fi
_post_uninstall="CONF_DIR=$CONF_DIR
_defer=$_defer
$(cat "$MODDIR/recovery.sh")"'
  _post_rc=0
  _i=0
  while [ "$(getprop sys.boot_completed 2>/dev/null)" != "1" ] && [ "$_i" -lt 120 ]; do
    sleep 1
    _i=$((_i + 1))
  done
  if [ "$(getprop sys.boot_completed 2>/dev/null)" = "1" ]; then
    sleep 2
    if [ "$_defer" = 1 ]; then restore_preferences || _post_rc=1; fi
    pm enable com.samsung.android.game.gos >/dev/null 2>&1 || true
    if [ -x /system/bin/cmd ]; then
      /system/bin/cmd activity broadcast --user 0 --async \
        -a com.samsung.android.game.gos.action.TSP \
        --es set_game_mode 0 --es set_scan_rate 0 --es set_fast_response 0 >/dev/null 2>&1 || true
    elif [ -x /system/bin/am ]; then
      /system/bin/am broadcast --user 0 \
        -a com.samsung.android.game.gos.action.TSP \
        --es set_game_mode 0 --es set_scan_rate 0 --es set_fast_response 0 >/dev/null 2>&1 || true
    fi
  elif [ "$_defer" = 1 ]; then
    _post_rc=1
    save_record "$PREF_DIR/error" "等待系统启动超时，偏好恢复未确认，备份已保留"
  fi
  exit "$_post_rc"
'
if command -v setsid >/dev/null 2>&1; then
  setsid sh -c "$_post_uninstall" </dev/null >/dev/null 2>&1 &
elif command -v nohup >/dev/null 2>&1; then
  nohup sh -c "$_post_uninstall" </dev/null >/dev/null 2>&1 &
else
  sh -c "$_post_uninstall" </dev/null >/dev/null 2>&1 &
fi

nsenter -t 1 -m -- umount /vendor/etc/mercury.json >/dev/null 2>&1 || umount /vendor/etc/mercury.json >/dev/null 2>&1 || true
nsenter -t 1 -m -- umount /vendor/etc/mercury_hv.json >/dev/null 2>&1 || umount /vendor/etc/mercury_hv.json >/dev/null 2>&1 || true

NM_BIN="/data/adb/modules/nomount/bin/nm"
if [ -x "$NM_BIN" ]; then
  "$NM_BIN" rule del /vendor/etc/mercury.json >/dev/null 2>&1 || true
  "$NM_BIN" rule del /vendor/etc/mercury_hv.json >/dev/null 2>&1 || true
fi

# Preserve stock_backup, pending and verified snapshots, and failure details.
exit "$_rc"
