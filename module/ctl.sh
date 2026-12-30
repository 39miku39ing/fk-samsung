#!/system/bin/sh
# Universal controller for samsung_thermal_unlock (Samsung Galaxy One UI)

case "$0" in
  */*) _D="${0%/*}" ;;
  *) _D="." ;;
esac
MODDIR="$(cd "$_D" 2>/dev/null && pwd)"
[ -z "$MODDIR" ] && MODDIR="/data/adb/modules/fk-samsung"

CONF_DIR="${CONF_DIR:-/data/adb/fk-samsung}"
CONF="$CONF_DIR/config.sh"
SENSOR_CONF="$CONF_DIR/sensor.conf"
GUARD_PID="$CONF_DIR/guard.pid"
. "$MODDIR/recovery.sh" || exit 1
GUARD_LOCK="$CONF_DIR/guard.lock"
GUARD_RUN_LOCK="$CONF_DIR/guard.run.lock"

SYS_BATT="/sys/class/power_supply/battery"
NM_BIN="/data/adb/modules/nomount/bin/nm"

KVER="$(uname -r 2>/dev/null)"
KO_DIR="$MODDIR/ko/$KVER"
AUTO_KO_DIR="$CONF_DIR/auto_ko/$KVER"
DC_KO_SRC="none"
QI2_KO_SRC="none"

resolve_ko_paths() {
  if [ -r "$KO_DIR/qi2_mpp_unlock.ko" ]; then
    QI2_KO="$KO_DIR/qi2_mpp_unlock.ko"
    QI2_KO_SRC="prebuilt"
  elif [ -r "$AUTO_KO_DIR/qi2_mpp_unlock.ko" ]; then
    QI2_KO="$AUTO_KO_DIR/qi2_mpp_unlock.ko"
    QI2_KO_SRC="auto"
  else
    QI2_KO="$KO_DIR/qi2_mpp_unlock.ko"
    QI2_KO_SRC="none"
  fi

  if [ -r "$KO_DIR/dc_step_unlock.ko" ]; then
    DC_STEP_KO="$KO_DIR/dc_step_unlock.ko"
    DC_KO_SRC="prebuilt"
  elif [ -r "$AUTO_KO_DIR/dc_step_unlock.ko" ]; then
    DC_STEP_KO="$AUTO_KO_DIR/dc_step_unlock.ko"
    DC_KO_SRC="auto"
  else
    DC_STEP_KO="$KO_DIR/dc_step_unlock.ko"
    DC_KO_SRC="none"
  fi
}

resolve_ko_paths

ensure_auto_ko() {
  [ -x "$MODDIR/tools/lkm_autopatch" ] || return 0
  [ -f "$AUTO_KO_DIR/.tried" ] && return 0
  _need=0
  [ -r "$DC_STEP_KO" ] || _need=1
  if [ "$_need" -eq 0 ] && [ ! -r "$QI2_KO" ]; then
    if [ -n "$(find /sys/firmware/devicetree/base -maxdepth 6 -name "battery,mpp_disable" 2>/dev/null | head -n 1)" ]; then
      _need=1
    fi
  fi
  if [ "$_need" -eq 1 ]; then
    _ap_flags=""
    [ -r "$KO_DIR/dc_step_unlock.ko" ] && _ap_flags="$_ap_flags --skip-dc"
    [ -r "$KO_DIR/qi2_mpp_unlock.ko" ] && _ap_flags="$_ap_flags --skip-qi2"
    "$MODDIR/tools/lkm_autopatch" auto "$AUTO_KO_DIR" $_ap_flags >/dev/null 2>&1 || true
    mkdir -p "$AUTO_KO_DIR" 2>/dev/null || true
    : > "$AUTO_KO_DIR/.tried" 2>/dev/null || true
    resolve_ko_paths
  fi
}

SDHMS_FLAG1="/data/data/com.sec.android.sdhms/ssrm.disable"
SDHMS_FLAG2="/data/data/com.sec.android.sdhms/sdhms_cooldown_disable"
SYS_FLAG1="/data/system/ssrm.disable"
SYS_FLAG2="/data/system/ssrm_v2.cooldown_disable"
SYS_FLAG3="/data/system/heavyuser.disable"

is_int() {
  case "$1" in
    ""|-) return 1 ;;
    -*)
      _d="${1#-}"
      case "$_d" in *[!0-9]*) return 1 ;; *) return 0 ;; esac
      ;;
    *[!0-9]*) return 1 ;;
    *) return 0 ;;
  esac
}

int_or() {
  if is_int "$1"; then echo "$1"; else echo "$2"; fi
}

fmt_deci() {
  _v="$(int_or "$1" 0)"
  if [ "$_v" -lt 0 ]; then
    _a=$((-_v))
    echo "-$((_a / 10)).$((_a % 10))"
  else
    echo "$((_v / 10)).$((_v % 10))"
  fi
}

read_line() {
  _val=""
  if [ -r "$1" ]; then
    read -r _val < "$1" 2>/dev/null || true
  fi
  echo "$_val"
}

json_str() {
  printf '%s' "$1" | tr -d '[:cntrl:]"\\'
}

detect_thermal_svc() {
  _svc="$(getprop 2>/dev/null | awk -F'[][]' '/^\[init\.svc\..*thermal/ && $2 ~ /samsung/ && $4 == "running" {svc=$2; sub(/^init\.svc\./, "", svc); print svc; exit}')"
  if [ -z "$_svc" ]; then
    _svc="$(getprop 2>/dev/null | awk -F'[][]' '/^\[init\.svc\..*thermal/ && $2 ~ /samsung/ {svc=$2; sub(/^init\.svc\./, "", svc); print svc; exit}')"
  fi
  if [ -z "$_svc" ]; then
    _svc="$(getprop 2>/dev/null | awk -F'[][]' '/^\[init\.svc\.(vendor\.)?.*thermal/ && $4 == "running" {svc=$2; sub(/^init\.svc\./, "", svc); print svc; exit}')"
  fi
  echo "${_svc:-vendor.samsung.hardware.thermal-default}"
}

detect_big_cpu_freq() {
  _best_freq=0
  _best_pol=""
  for _p in /sys/devices/system/cpu/cpufreq/policy*; do
    [ -r "$_p/cpuinfo_max_freq" ] || continue
    _mx="$(int_or "$(read_line "$_p/cpuinfo_max_freq")" 0)"
    if [ "$_mx" -ge "$_best_freq" ]; then
      _best_freq="$_mx"
      _best_pol="$(basename "$_p")"
    fi
  done
  if [ -n "$_best_pol" ] && [ -r "/sys/devices/system/cpu/cpufreq/$_best_pol/scaling_max_freq" ]; then
    _cur="$(int_or "$(read_line "/sys/devices/system/cpu/cpufreq/$_best_pol/scaling_max_freq")" 0)"
    echo "${_best_pol}|${_cur}"
  else
    echo "|0"
  fi
}

detect_gpu_max_mhz() {
  if [ -r /sys/kernel/gpu/gpu_max_clock ]; then
    _v="$(int_or "$(read_line /sys/kernel/gpu/gpu_max_clock)" 0)"
    [ "$_v" -gt 10000000 ] && _v=$((_v / 1000000))
    [ "$_v" -gt 10000 ] && _v=$((_v / 1000))
    echo "$_v"
    return 0
  fi
  if [ -r /sys/class/kgsl/kgsl-3d0/max_gpuclk ]; then
    _v="$(int_or "$(read_line /sys/class/kgsl/kgsl-3d0/max_gpuclk)" 0)"
    [ "$_v" -gt 10000000 ] && _v=$((_v / 1000000))
    [ "$_v" -gt 10000 ] && _v=$((_v / 1000))
    echo "$_v"
    return 0
  fi
  echo 0
}

ensure_sensor_conf() {
  if [ ! -f "$SENSOR_CONF" ] && [ -r "$MODDIR/sensor_probe.sh" ]; then
    sh "$MODDIR/sensor_probe.sh" "$SENSOR_CONF" >/dev/null 2>&1 || true
  fi
  SENSOR_MODE="NONE"
  SENSOR_IIO_NODE=""
  SENSOR_ADC_DIR="ASC"
  SENSOR_POINTS=0
  SENSOR_ADC_TABLE=""
  [ -f "$SENSOR_CONF" ] && . "$SENSOR_CONF" 2>/dev/null || true
}

adc_to_deci_c() {
  _x="$1"
  set -- $SENSOR_ADC_TABLE
  [ "$#" -ge 4 ] || return 1
  _prev_a="$1"; _prev_t="$2"
  shift 2
  if [ "$SENSOR_ADC_DIR" = "DESC" ]; then
    [ "$_x" -ge "$_prev_a" ] && { echo "$_prev_t"; return 0; }
    while [ "$#" -ge 2 ]; do
      _cur_a="$1"; _cur_t="$2"; shift 2
      if [ "$_x" -ge "$_cur_a" ]; then
        _span=$((_prev_a - _cur_a))
        [ "$_span" -eq 0 ] && { echo "$_cur_t"; return 0; }
        _diff=$((_prev_a - _x))
        _tspan=$((_cur_t - _prev_t))
        if [ "$_tspan" -ge 0 ]; then
          echo $((_prev_t + (_diff * _tspan + _span / 2) / _span))
        else
          echo $((_prev_t - (_diff * (-_tspan) + _span / 2) / _span))
        fi
        return 0
      fi
      _prev_a="$_cur_a"; _prev_t="$_cur_t"
    done
  else
    [ "$_x" -le "$_prev_a" ] && { echo "$_prev_t"; return 0; }
    while [ "$#" -ge 2 ]; do
      _cur_a="$1"; _cur_t="$2"; shift 2
      if [ "$_x" -le "$_cur_a" ]; then
        _span=$((_cur_a - _prev_a))
        [ "$_span" -eq 0 ] && { echo "$_cur_t"; return 0; }
        _diff=$((_x - _prev_a))
        _tspan=$((_cur_t - _prev_t))
        if [ "$_tspan" -ge 0 ]; then
          echo $((_prev_t + (_diff * _tspan + _span / 2) / _span))
        else
          echo $((_prev_t - (_diff * (-_tspan) + _span / 2) / _span))
        fi
        return 0
      fi
      _prev_a="$_cur_a"; _prev_t="$_cur_t"
    done
  fi
  echo "$_prev_t"
}

read_real_batt_temp() {
  _fb="$1"
  ensure_sensor_conf
  if [ "$SENSOR_MODE" = "IIO_DT" ] && [ -r "$SENSOR_IIO_NODE" ] && [ -n "$SENSOR_ADC_TABLE" ]; then
    _raw_adc="$(read_line "$SENSOR_IIO_NODE")"
    if is_int "$_raw_adc"; then
      _t="$(adc_to_deci_c "$_raw_adc" 2>/dev/null)" || _t=""
      if is_int "$_t"; then
        echo "$_t"
        return 0
      fi
    fi
  fi
  if [ "$SENSOR_MODE" = "SPLIT_WPC" ] && [ -r "$SYS_BATT/batt_wpc_temp" ]; then
    _wpc="$(read_line "$SYS_BATT/batt_wpc_temp")"
    is_int "$_wpc" && { echo "$_wpc"; return 0; }
  fi
  if [ -r "$SYS_BATT/batt_temp_raw" ]; then
    _rt="$(read_line "$SYS_BATT/batt_temp_raw")"
    is_int "$_rt" && { echo "$_rt"; return 0; }
  fi
  int_or "$(read_line "$SYS_BATT/batt_temp")" "$_fb"
}

load_conf() {
  mkdir -p "$CONF_DIR"
  chmod 0755 "$CONF_DIR" 2>/dev/null || true
  if [ ! -f "$CONF" ] && [ -f "$MODDIR/config.default.sh" ]; then
    cat "$MODDIR/config.default.sh" > "$CONF"
    chmod 0644 "$CONF"
  fi

  MODE="C"
  CHARGING_GUARD=1
  BATT_HARD_LIMIT=460
  SIOP_LOCK=1
  DISABLE_GOS=1
  DISABLE_LIGHT_MODE=1
  SUPER_FAST_CHG=1
  DISABLE_BTCON=1
  QI2_MPP_UNLOCK=1
  QI2_MAG_COVER=1
  DC_STEP_UNLOCK=1
  HIGH_TOUCH_SAMPLING=1

  [ -f "$CONF" ] && . "$CONF" 2>/dev/null || true

  case "$MODE" in
    B|C|STOCK) ;;
    *) MODE="C" ;;
  esac

  CHARGING_GUARD="$(int_or "$CHARGING_GUARD" 1)"
  [ "$CHARGING_GUARD" -ne 0 ] && CHARGING_GUARD=1 || CHARGING_GUARD=0
  BATT_HARD_LIMIT="$(int_or "$BATT_HARD_LIMIT" 460)"
  [ "$BATT_HARD_LIMIT" -lt 420 ] && BATT_HARD_LIMIT=420
  [ "$BATT_HARD_LIMIT" -gt 480 ] && BATT_HARD_LIMIT=480
  SIOP_LOCK="$(int_or "$SIOP_LOCK" 1)"
  [ "$SIOP_LOCK" -ne 0 ] && SIOP_LOCK=1 || SIOP_LOCK=0
  DISABLE_GOS="$(int_or "$DISABLE_GOS" 1)"
  [ "$DISABLE_GOS" -ne 0 ] && DISABLE_GOS=1 || DISABLE_GOS=0
  DISABLE_LIGHT_MODE="$(int_or "$DISABLE_LIGHT_MODE" 1)"
  [ "$DISABLE_LIGHT_MODE" -ne 0 ] && DISABLE_LIGHT_MODE=1 || DISABLE_LIGHT_MODE=0
  SUPER_FAST_CHG="$(int_or "$SUPER_FAST_CHG" 1)"
  [ "$SUPER_FAST_CHG" -ne 0 ] && SUPER_FAST_CHG=1 || SUPER_FAST_CHG=0
  DISABLE_BTCON="$(int_or "$DISABLE_BTCON" 1)"
  [ "$DISABLE_BTCON" -ne 0 ] && DISABLE_BTCON=1 || DISABLE_BTCON=0
  QI2_MPP_UNLOCK="$(int_or "$QI2_MPP_UNLOCK" 1)"
  [ "$QI2_MPP_UNLOCK" -ne 0 ] && QI2_MPP_UNLOCK=1 || QI2_MPP_UNLOCK=0
  QI2_MAG_COVER="$(int_or "$QI2_MAG_COVER" 1)"
  [ "$QI2_MAG_COVER" -ne 0 ] && QI2_MAG_COVER=1 || QI2_MAG_COVER=0
  DC_STEP_UNLOCK="$(int_or "$DC_STEP_UNLOCK" 1)"
  [ "$DC_STEP_UNLOCK" -ne 0 ] && DC_STEP_UNLOCK=1 || DC_STEP_UNLOCK=0
  HIGH_TOUCH_SAMPLING="$(int_or "$HIGH_TOUCH_SAMPLING" 1)"
  [ "$HIGH_TOUCH_SAMPLING" -ne 0 ] && HIGH_TOUCH_SAMPLING=1 || HIGH_TOUCH_SAMPLING=0
  [ "$MODE" != STOCK ] || stock_options
}

stock_options() {
  CHARGING_GUARD=0
  SIOP_LOCK=0
  QI2_MAG_COVER=0
  HIGH_TOUCH_SAMPLING=0
  DISABLE_LIGHT_MODE=0
  SUPER_FAST_CHG=0
}

save_conf() {
  mkdir -p "$CONF_DIR"
  cat > "$CONF.tmp.$$" <<EOF
MODE="$MODE"
CHARGING_GUARD=$CHARGING_GUARD
BATT_HARD_LIMIT=$BATT_HARD_LIMIT
SIOP_LOCK=$SIOP_LOCK
DISABLE_GOS=$DISABLE_GOS
DISABLE_LIGHT_MODE=$DISABLE_LIGHT_MODE
SUPER_FAST_CHG=$SUPER_FAST_CHG
DISABLE_BTCON=$DISABLE_BTCON
QI2_MPP_UNLOCK=$QI2_MPP_UNLOCK
QI2_MAG_COVER=$QI2_MAG_COVER
DC_STEP_UNLOCK=$DC_STEP_UNLOCK
HIGH_TOUCH_SAMPLING=$HIGH_TOUCH_SAMPLING
EOF
  [ "$?" = 0 ] && chmod 0644 "$CONF.tmp.$$" && mv -f "$CONF.tmp.$$" "$CONF" || {
    echo '配置保存失败，未确认切换。' >&2
    exit 1
  }
}

mercury_dst_dir() {
  if [ -d "$MODDIR/system/vendor/etc" ]; then
    echo "$MODDIR/system/vendor/etc"
  elif [ -d "$MODDIR/vendor/etc" ]; then
    echo "$MODDIR/vendor/etc"
  elif [ -x "$NM_BIN" ] && [ ! -f /data/adb/modules/nomount/disable ]; then
    echo "$MODDIR/vendor/etc"
  else
    echo "$MODDIR/system/vendor/etc"
  fi
}

ns1_cmp_s() {
  if nsenter -t 1 -m -- true >/dev/null 2>&1; then
    nsenter -t 1 -m -- cmp -s "$1" "$2" 2>/dev/null
  else
    cmp -s "$1" "$2" 2>/dev/null
  fi
}

ns1_stat_id() {
  if nsenter -t 1 -m -- true >/dev/null 2>&1; then
    nsenter -t 1 -m -- stat -c '%d:%i' "$1" 2>/dev/null
  else
    stat -c '%d:%i' "$1" 2>/dev/null
  fi
}

is_mercury_mounted() {
  _d="$(mercury_dst_dir)"
  _dst_m="$_d/mercury.json"
  if [ -x "$NM_BIN" ] && [ ! -f /data/adb/modules/nomount/disable ]; then
    case "$("$NM_BIN" rule list 2>/dev/null)" in
      *"/vendor/etc/mercury.json -> $_dst_m"*) return 0 ;;
    esac
  fi
  if { grep -qF " /vendor/etc/mercury.json " /proc/1/mounts 2>/dev/null || grep -qF " /vendor/etc/mercury.json " /proc/mounts 2>/dev/null; } && [ -r "$_dst_m" ] && ns1_cmp_s /vendor/etc/mercury.json "$_dst_m"; then
    return 0
  fi
  _v_id="$(ns1_stat_id /vendor/etc/mercury.json)"
  _m_id="$(ns1_stat_id "$_dst_m")"
  if [ -n "$_v_id" ] && [ -n "$_m_id" ] && [ "$_v_id" = "$_m_id" ]; then
    return 0
  fi
  if [ "$MODE" != "STOCK" ] && [ -r "$_dst_m" ] && [ -r "$MODDIR/presets/mercury_stock.json" ]; then
    if ns1_cmp_s /vendor/etc/mercury.json "$_dst_m" && ! ns1_cmp_s /vendor/etc/mercury.json "$MODDIR/presets/mercury_stock.json"; then
      return 0
    fi
  fi
  return 1
}

ensure_mercury_mount() {
  MERCURY_JUST_MOUNTED=0
  [ -r "$MODDIR/presets/mercury_stock.json" ] && [ -f /vendor/etc/mercury.json ] || return 0
  _d="$(mercury_dst_dir)"
  _dst_m="$_d/mercury.json"
  _dst_h="$_d/mercury_hv.json"
  [ -r "$_dst_m" ] || return 0

  chmod 0644 "$_dst_m" 2>/dev/null || true
  chcon u:object_r:vendor_configs_file:s0 "$_dst_m" 2>/dev/null || true
  [ -r "$_dst_h" ] && {
    chmod 0644 "$_dst_h" 2>/dev/null || true
    chcon u:object_r:vendor_configs_file:s0 "$_dst_h" 2>/dev/null || true
  }

  if [ -x "$NM_BIN" ] && [ ! -f /data/adb/modules/nomount/disable ]; then
    _rules="$("$NM_BIN" rule list 2>/dev/null || true)"
    if ! printf '%s\n' "$_rules" | grep -qF "/vendor/etc/mercury.json -> $_dst_m"; then
      "$NM_BIN" rule del /vendor/etc/mercury.json >/dev/null 2>&1 || true
      "$NM_BIN" rule add /vendor/etc/mercury.json "$_dst_m" >/dev/null 2>&1 && MERCURY_JUST_MOUNTED=1 || true
    fi
    if [ -r "$_dst_h" ] && [ -f /vendor/etc/mercury_hv.json ]; then
      if ! printf '%s\n' "$_rules" | grep -qF "/vendor/etc/mercury_hv.json -> $_dst_h"; then
        "$NM_BIN" rule del /vendor/etc/mercury_hv.json >/dev/null 2>&1 || true
        "$NM_BIN" rule add /vendor/etc/mercury_hv.json "$_dst_h" >/dev/null 2>&1 && MERCURY_JUST_MOUNTED=1 || true
      fi
    fi
    return 0
  fi

  if ! is_mercury_mounted || ! ns1_cmp_s /vendor/etc/mercury.json "$_dst_m"; then
    if grep -qF " /vendor/etc/mercury.json " /proc/1/mounts 2>/dev/null || grep -qF " /vendor/etc/mercury.json " /proc/mounts 2>/dev/null; then
      nsenter -t 1 -m -- umount /vendor/etc/mercury.json >/dev/null 2>&1 || umount /vendor/etc/mercury.json >/dev/null 2>&1 || true
    fi
    if nsenter -t 1 -m -- mount -o bind "$_dst_m" /vendor/etc/mercury.json >/dev/null 2>&1 || \
       mount -o bind "$_dst_m" /vendor/etc/mercury.json >/dev/null 2>&1; then
      MERCURY_JUST_MOUNTED=1
    fi
  fi
  if [ -r "$_dst_h" ] && [ -f /vendor/etc/mercury_hv.json ]; then
    if ! ns1_cmp_s /vendor/etc/mercury_hv.json "$_dst_h"; then
      if grep -qF " /vendor/etc/mercury_hv.json " /proc/1/mounts 2>/dev/null || grep -qF " /vendor/etc/mercury_hv.json " /proc/mounts 2>/dev/null; then
        nsenter -t 1 -m -- umount /vendor/etc/mercury_hv.json >/dev/null 2>&1 || umount /vendor/etc/mercury_hv.json >/dev/null 2>&1 || true
      fi
      if nsenter -t 1 -m -- mount -o bind "$_dst_h" /vendor/etc/mercury_hv.json >/dev/null 2>&1 || \
         mount -o bind "$_dst_h" /vendor/etc/mercury_hv.json >/dev/null 2>&1; then
        MERCURY_JUST_MOUNTED=1
      fi
    fi
  fi
}

apply_mercury() {
  [ -r "$MODDIR/presets/mercury_stock.json" ] || return 0
  case "$MODE" in
    B)
      src_m="$MODDIR/presets/mercury_b.json"
      src_h="$MODDIR/presets/mercury_hv_b.json"
      ;;
    STOCK)
      src_m="$MODDIR/presets/mercury_stock.json"
      src_h="$MODDIR/presets/mercury_hv_stock.json"
      ;;
    *)
      src_m="$MODDIR/presets/mercury_c.json"
      src_h="$MODDIR/presets/mercury_hv_c.json"
      ;;
  esac

  _d="$(mercury_dst_dir)"
  mkdir -p "$_d"
  dst_m="$_d/mercury.json"
  dst_h="$_d/mercury_hv.json"

  if [ -r "$src_m" ]; then
    cat "$src_m" > "$dst_m"
    chown 0:0 "$dst_m" 2>/dev/null || true
    chmod 0644 "$dst_m" 2>/dev/null || true
    chcon u:object_r:vendor_configs_file:s0 "$dst_m" 2>/dev/null || true
  fi
  if [ -r "$src_h" ]; then
    cat "$src_h" > "$dst_h"
    chown 0:0 "$dst_h" 2>/dev/null || true
    chmod 0644 "$dst_h" 2>/dev/null || true
    chcon u:object_r:vendor_configs_file:s0 "$dst_h" 2>/dev/null || true
  fi
}

apply_sdhms_flags() {
  if [ "$MODE" = "C" ]; then
    for f in "$SDHMS_FLAG1" "$SDHMS_FLAG2"; do
      if [ -d /data/data/com.sec.android.sdhms ]; then
        : > "$f" 2>/dev/null || true
        chown 1000:1000 "$f" 2>/dev/null || true
        chmod 0644 "$f" 2>/dev/null || true
        chcon --reference=/data/data/com.sec.android.sdhms "$f" 2>/dev/null || chcon u:object_r:system_app_data_file:s0 "$f" 2>/dev/null || true
      fi
    done
    for f in "$SYS_FLAG1" "$SYS_FLAG2" "$SYS_FLAG3"; do
      : > "$f" 2>/dev/null || true
      chown 1000:1000 "$f" 2>/dev/null || true
      chmod 0644 "$f" 2>/dev/null || true
    done
  else
    rm -f "$SDHMS_FLAG1" "$SDHMS_FLAG2" "$SYS_FLAG1" "$SYS_FLAG2" "$SYS_FLAG3"
  fi
}

restart_thermal_stack() {
  _tsvc="$(detect_thermal_svc)"
  stop "$_tsvc" 2>/dev/null || killall vendor.samsung.hardware.thermal-service 2>/dev/null || true
  sleep 0.3
  start "$_tsvc" 2>/dev/null || true
  sleep 0.3
  killall com.sec.android.sdhms 2>/dev/null || am force-stop com.sec.android.sdhms 2>/dev/null || true
}

apply_btcon() {
  setprop persist.vendor.btcon.disable "$DISABLE_BTCON" 2>/dev/null || true
}

apply_gos() {
  if [ "$DISABLE_GOS" -eq 1 ]; then
    pm disable-user --user 0 com.samsung.android.game.gos >/dev/null 2>&1 || true
  else
    pm enable com.samsung.android.game.gos >/dev/null 2>&1 || true
  fi
}

apply_light_mode() {
  if [ "$DISABLE_LIGHT_MODE" -eq 1 ]; then
    settings put global restricted_device_performance 0,0 >/dev/null
  else
    settings put global restricted_device_performance 1,1 >/dev/null
  fi
}

apply_super_fast_chg() {
  if [ "$SUPER_FAST_CHG" -eq 1 ]; then
    settings put system super_fast_charging 1 >/dev/null || return 1
    settings put system adaptive_fast_charging 1 >/dev/null
  else
    settings put system super_fast_charging 0 >/dev/null
  fi
}

preference_failure() {
  [ -e "$PREF_DIR/error" ] || save_record "$PREF_DIR/error" '系统偏好写入失败，请切换原厂模式重试恢复。'
  cat "$PREF_DIR/error" >&2
  exit 1
}

prepare_preferences() {
  [ "$MODE" != STOCK ] || return 0
  case "$1" in
    DISABLE_LIGHT_MODE)
      backup_preferences global.restricted_device_performance || preference_failure
      return 0
      ;;
    SUPER_FAST_CHG) set -- system.super_fast_charging ;;
    all) set -- global.restricted_device_performance system.super_fast_charging ;;
    *) return 0 ;;
  esac
  if [ "$SUPER_FAST_CHG" = 1 ]; then
    set -- "$@" system.adaptive_fast_charging
  fi
  backup_preferences "$@" || preference_failure
}

apply_siop_once() {
  if [ "$SIOP_LOCK" -eq 1 ] && [ -w "$SYS_BATT/siop_level" ]; then
    echo 100 > "$SYS_BATT/siop_level" 2>/dev/null || true
  fi
}

qi2_ko_is_loaded() {
  grep -q '^qi2_mpp_unlock ' /proc/modules 2>/dev/null
}

dc_step_ko_is_loaded() {
  grep -q '^dc_step_unlock ' /proc/modules 2>/dev/null
}

is_ksu_late_load() {
  [ -x /data/adb/ksud ] || return 1
  _kinfo="$(/data/adb/ksud debug info 2>/dev/null)"
  if [ -n "$_kinfo" ]; then
    case "$_kinfo" in
      *"late_load: true"*|*"runtime_mode: late-load"*) return 0 ;;
      *) return 1 ;;
    esac
  fi
  [ -f /data/adb/ksu/KernelSU_越狱 ] && return 0
  return 1
}

apply_qi2() {
  if [ "$QI2_MPP_UNLOCK" -eq 1 ]; then
    if [ -r "$QI2_KO" ] && ! qi2_ko_is_loaded; then
      _err="$(insmod "$QI2_KO" 2>&1)" || {
        [ -n "$_err" ] && echo "$(date '+%F %T') insmod qi2 ($QI2_KO_SRC): $_err" >> "$CONF_DIR/lkm.log" 2>/dev/null || true
      }
    fi
  else
    if qi2_ko_is_loaded; then
      rmmod qi2_mpp_unlock 2>/dev/null || true
    fi
  fi

  if [ -w "$SYS_BATT/mag_cover" ]; then
    cur_mc="$(read_line "$SYS_BATT/mag_cover")"
    if [ "$cur_mc" != "$QI2_MAG_COVER" ]; then
      echo "$QI2_MAG_COVER" > "$SYS_BATT/mag_cover" 2>/dev/null || true
    fi
  fi
}

apply_dc_step() {
  if [ "$DC_STEP_UNLOCK" -eq 1 ]; then
    if [ -r "$DC_STEP_KO" ] && ! dc_step_ko_is_loaded; then
      _err="$(insmod "$DC_STEP_KO" 2>&1)" || {
        [ -n "$_err" ] && echo "$(date '+%F %T') insmod dc ($DC_KO_SRC): $_err" >> "$CONF_DIR/lkm.log" 2>/dev/null || true
      }
      [ -w "$SYS_BATT/update" ] && echo 1 > "$SYS_BATT/update" 2>/dev/null || true
    fi
  else
    if dc_step_ko_is_loaded; then
      rmmod dc_step_unlock 2>/dev/null || true
      [ -w "$SYS_BATT/update" ] && echo 1 > "$SYS_BATT/update" 2>/dev/null || true
    fi
  fi
}

send_tsp_broadcast() {
  _en="$1"
  if [ "$_en" = "1" ]; then
    _gm="1"; _sr="1,2"; _fr="1"
  else
    _gm="0"; _sr="0"; _fr="0"
  fi
  if [ -x /system/bin/cmd ]; then
    /system/bin/cmd activity broadcast --user 0 --async \
      -a com.samsung.android.game.gos.action.TSP \
      --es set_game_mode "$_gm" \
      --es set_scan_rate "$_sr" \
      --es set_fast_response "$_fr" >/dev/null 2>&1 || true
  elif [ -x /system/bin/am ]; then
    /system/bin/am broadcast --user 0 \
      -a com.samsung.android.game.gos.action.TSP \
      --es set_game_mode "$_gm" \
      --es set_scan_rate "$_sr" \
      --es set_fast_response "$_fr" >/dev/null 2>&1 || true
  fi
}

apply_touch_sampling() {
  [ -r /sys/class/sec/tsp/cmd_list ] || return 0
  if [ "$HIGH_TOUCH_SAMPLING" -eq 1 ]; then
    if [ "$1" = "pulse" ]; then
      send_tsp_broadcast 0
      sleep 0.35
    fi
    send_tsp_broadcast 1
  else
    send_tsp_broadcast 0
  fi
}

apply_system_tweaks() {
  apply_btcon
  apply_gos
  if [ "$MODE" = STOCK ]; then
    restore_preferences || _recovery_rc=1
  else
    apply_light_mode && apply_super_fast_chg || preference_failure
  fi
  apply_siop_once
  apply_qi2
  apply_dc_step
  apply_touch_sampling pulse
}

guard_pid_alive() {
  [ -f "$GUARD_PID" ] || return 1
  gpid=""
  read -r gpid < "$GUARD_PID" 2>/dev/null || true
  is_int "$gpid" || return 1
  kill -0 "$gpid" 2>/dev/null || return 1
  if [ -r "/proc/$gpid/cmdline" ]; then
    case "$(tr '\0' ' ' < "/proc/$gpid/cmdline" 2>/dev/null)" in
      *charging_guard.sh*) return 0 ;;
    esac
  fi
  return 1
}

acquire_guard_lock() {
  mkdir -p "$CONF_DIR"
  _try=0
  _empty_tries=0
  while [ "$_try" -lt 30 ]; do
    if mkdir "$GUARD_LOCK" 2>/dev/null; then
      echo "$$" > "$GUARD_LOCK/pid" 2>/dev/null || true
      return 0
    fi
    _lpid=""
    [ -r "$GUARD_LOCK/pid" ] && { read -r _lpid < "$GUARD_LOCK/pid" 2>/dev/null || true; }
    if is_int "$_lpid" && kill -0 "$_lpid" 2>/dev/null; then
      _l_alive=1
      if [ -d /proc ]; then
        _l_alive=0
        if [ -r "/proc/$_lpid/cmdline" ]; then
          case "$(tr '\0' ' ' < "/proc/$_lpid/cmdline" 2>/dev/null)" in
            *ctl.sh*) _l_alive=1 ;;
          esac
        fi
      fi
      if [ "$_l_alive" -eq 0 ]; then
        rm -rf "$GUARD_LOCK" 2>/dev/null || true
      else
        sleep 0.1
      fi
    elif is_int "$_lpid"; then
      rm -rf "$GUARD_LOCK" 2>/dev/null || true
    else
      _empty_tries=$((_empty_tries + 1))
      if [ "$_empty_tries" -ge 5 ]; then
        rm -rf "$GUARD_LOCK" 2>/dev/null || true
        _empty_tries=0
      else
        sleep 0.1
      fi
    fi
    _try=$((_try + 1))
  done
  return 1
}

release_guard_lock() {
  _lpid=""
  [ -r "$GUARD_LOCK/pid" ] && { read -r _lpid < "$GUARD_LOCK/pid" 2>/dev/null || true; }
  if [ -z "$_lpid" ] || [ "$_lpid" = "$$" ]; then
    rm -rf "$GUARD_LOCK" 2>/dev/null || true
  fi
}

manage_guard() {
  acquire_guard_lock || { echo '无法确认守护是否已停止。' >&2; return 1; }
  _guard_rc=0
  if [ "$CHARGING_GUARD" -eq 1 ] || [ "$SIOP_LOCK" -eq 1 ] || [ "$QI2_MAG_COVER" -eq 1 ] || [ "$HIGH_TOUCH_SAMPLING" -eq 1 ]; then
    if guard_pid_alive; then
      gpid=""
      read -r gpid < "$GUARD_PID" 2>/dev/null || true
      is_int "$gpid" && kill -USR1 "$gpid" 2>/dev/null || true
    else
      rm -f "$GUARD_PID"
      CONF_DIR="$CONF_DIR" nohup sh "$MODDIR/charging_guard.sh" </dev/null >/dev/null 2>&1 &
      _w=0
      while [ "$_w" -lt 10 ]; do
        sleep 0.1
        guard_pid_alive && break
        _w=$((_w + 1))
      done
    fi
  else
    _stop_result=''
    guard_failed && _stop_result=retry
    if guard_pid_alive; then
      gpid=""
      read -r gpid < "$GUARD_PID" 2>/dev/null || true
      is_int "$gpid" && kill "$gpid" 2>/dev/null || true
      sleep 0.3
      is_int "$gpid" && kill -0 "$gpid" 2>/dev/null && kill -9 "$gpid" 2>/dev/null || true
    fi
    pkill -f "[f]k-samsung/charging_guard.sh" 2>/dev/null || true
    if guard_pid_alive; then
      _stop_result=failed
    else
      rm -f "$GUARD_PID"
      rm -rf "$GUARD_RUN_LOCK" 2>/dev/null || true
    fi
    if [ "$_stop_result" != retry ] && guard_failed; then _stop_result=failed; fi
    record_stop "$SYS_BATT" "$_stop_result" || _guard_rc=1
  fi
  release_guard_lock
  return "$_guard_rc"
}

prepare_reboot_cleanup() {
  if guard_pid_alive; then
    gpid=""
    read -r gpid < "$GUARD_PID" 2>/dev/null || true
    is_int "$gpid" && kill "$gpid" 2>/dev/null || true
    sleep 0.2
  fi
  pkill -f "[f]k-samsung/charging_guard.sh" 2>/dev/null || true
  rm -f "$GUARD_PID"
  rm -rf "$GUARD_RUN_LOCK" 2>/dev/null || true
  _stop_result=''
  guard_failed && _stop_result=failed
  record_stop "$SYS_BATT" "$_stop_result" || return 1
  sync
}

export_diag() {
  load_conf
  ensure_sensor_conf
  _model="$(getprop ro.product.model 2>/dev/null | tr ' /:' '___')"
  [ -z "$_model" ] && _model="galaxy"
  _out="${1:-/sdcard/Download/fk-samsung_diag_${_model}.txt}"
  mkdir -p "$(dirname "$_out")" 2>/dev/null || true
  {
    echo "=== fk-samsung Diagnostic ==="
    echo "date: $(date 2>/dev/null)"
    echo "model: $(getprop ro.product.model 2>/dev/null)"
    echo "device: $(getprop ro.product.device 2>/dev/null)"
    echo "board/hardware: $(getprop ro.hardware 2>/dev/null) / $(getprop ro.soc.model 2>/dev/null)"
    echo "android/oneui: $(getprop ro.build.version.release 2>/dev/null) / $(getprop ro.build.version.oneui 2>/dev/null)"
    echo "fingerprint: $(getprop ro.build.fingerprint 2>/dev/null)"
    echo "uname_r: $KVER"
    echo "thermal_svc: $(detect_thermal_svc)"
    echo "config: MODE=$MODE GUARD=$CHARGING_GUARD LIMIT=$BATT_HARD_LIMIT SIOP=$SIOP_LOCK SFC=$SUPER_FAST_CHG DC=$DC_STEP_UNLOCK QI2=$QI2_MPP_UNLOCK MAG=$QI2_MAG_COVER TSP=$HIGH_TOUCH_SAMPLING"
    echo "guard: alive=$(guard_pid_alive && echo yes || echo no) state=$(read_line "$GUARD_STATE")"
    echo "live_temps: batt=$(read_line "$SYS_BATT/batt_temp") chg=$(read_line "$SYS_BATT/chg_temp") dchg=$(read_line "$SYS_BATT/dchg_temp") usb=$(read_line "$SYS_BATT/usb_temp") lrp=$(read_line "$SYS_BATT/lrp") siop=$(read_line "$SYS_BATT/siop_level")"
    echo "batt_temp_test: $(read_line "$SYS_BATT/batt_temp_test")"
    echo "charging: status=$(read_line "$SYS_BATT/status") type=$(read_line "$SYS_BATT/charge_type") hv=$(read_line "$SYS_BATT/hv_charger_status") dc_stat=$(read_line "$SYS_BATT/direct_charging_chg_status") dc_step=$(read_line "$SYS_BATT/direct_charging_step") afc_dis=$(read_line "$SYS_BATT/afc_disable") sfc=$(settings get system super_fast_charging 2>/dev/null)"
    echo "lkm: dc_loaded=$(dc_step_ko_is_loaded && echo yes || echo no) dc_match=$([ -r "$DC_STEP_KO" ] && echo yes || echo no) dc_src=$DC_KO_SRC qi2_loaded=$(qi2_ko_is_loaded && echo yes || echo no) qi2_match=$([ -r "$QI2_KO" ] && echo yes || echo no) qi2_src=$QI2_KO_SRC"
    echo "mercury_vendor: $(ls -la /vendor/etc/mercury*.json 2>/dev/null | tr '\n' ';')"
    echo "mercury_mount_check: dst=$(mercury_dst_dir) mounts=$(grep mercury /proc/1/mounts 2>/dev/null | tr '\n' ';') nm=$([ -x "$NM_BIN" ] && "$NM_BIN" rule list 2>/dev/null | grep mercury | tr '\n' ';')"
    echo "mercury_inode: sys=$(ns1_stat_id /vendor/etc/mercury.json) mod=$(ns1_stat_id "$(mercury_dst_dir)/mercury.json")"
    echo "sensor_mode: $SENSOR_MODE | points: $SENSOR_POINTS | iio: $SENSOR_IIO_NODE"
    echo "has_batt_temp_test: $([ -w "$SYS_BATT/batt_temp_test" ] && echo yes || echo no)"
    echo "has_mag_cover: $([ -w "$SYS_BATT/mag_cover" ] && echo yes || echo no)"
    echo "battery_modules: $(find /vendor/lib/modules /vendor_dlkm/lib/modules /lib/modules \( -iname "*battery*" -o -iname "*mfc*" -o -iname "*direct*chg*" -o -iname "*pca*" -o -iname "*s2m*" -o -iname "*cps*" -o -iname "*wpc*" -o -iname "*wireless*" \) 2>/dev/null | tr '\n' ' ')"
    echo "dt_mpp_disable: $(find /sys/firmware/devicetree/base -name "*mpp_disable*" 2>/dev/null | tr '\n' ' ')"
    echo "wc_ic_chip_id: $(read_line "$SYS_BATT/wc_ic_chip_id") | wpc_op_mode: $(read_line "$SYS_BATT/wpc_op_mode")"
    echo "dt_temp_tables: $(find /sys/firmware/devicetree/base -name "*temp_table*" 2>/dev/null | tr '\n' ' ')"
    _cpu_lims=""
    for _p in /sys/devices/system/cpu/cpufreq/policy*; do
      [ -r "$_p/scaling_max_freq" ] || continue
      _cpu_lims="${_cpu_lims:+$_cpu_lims }$(basename "$_p"):$(read_line "$_p/scaling_max_freq")/$(read_line "$_p/cpuinfo_max_freq")"
    done
    echo "cpu_limits: $_cpu_lims"
    echo "gpu_max_clock: $(detect_gpu_max_mhz)M (raw=$(read_line /sys/kernel/gpu/gpu_max_clock))"
    echo "power_settings: low_power=$(settings get global low_power 2>/dev/null) light=$(settings get global restricted_device_performance 2>/dev/null) sdhms_flags=$(ls -laZ /data/data/com.sec.android.sdhms/ssrm.disable /data/system/ssrm.disable 2>/dev/null | tr '\n' ';')"
    _cool_act=""
    for _cd in /sys/class/thermal/cooling_device*; do
      [ -r "$_cd/cur_state" ] || continue
      _cs="$(int_or "$(read_line "$_cd/cur_state")" 0)"
      if [ "$_cs" -gt 0 ]; then
        _cool_act="${_cool_act:+$_cool_act }$(read_line "$_cd/type")=${_cs}/$(read_line "$_cd/max_state")"
      fi
    done
    echo "active_cooling: ${_cool_act:-none}"
    _other_mods=""
    for _md in /data/adb/modules/*; do
      [ -d "$_md" ] || continue
      [ -f "$_md/disable" ] || [ -f "$_md/remove" ] && continue
      _other_mods="${_other_mods:+$_other_mods }$(basename "$_md")"
    done
    echo "other_modules: $_other_mods"
    echo "--- lkm_dmesg ---"
    dmesg 2>/dev/null | grep -E 'qi2_mpp_unlock|dc_step_unlock' | tail -n 10 || true
    if [ -r "$AUTO_KO_DIR/autopatch.log" ]; then
      echo "--- autopatch_log ---"
      tail -n 15 "$AUTO_KO_DIR/autopatch.log" 2>/dev/null || true
    fi
    if [ -r "$CONF_DIR/lkm.log" ]; then
      echo "--- lkm_log ---"
      tail -n 10 "$CONF_DIR/lkm.log" 2>/dev/null || true
    fi
  } > "$_out"
  printf '{"ok":true,"path":"%s"}\n' "$(json_str "$_out")"
}

print_status_json() {
  load_conf
  ensure_sensor_conf

  model="$(json_str "$(getprop ro.product.model 2>/dev/null)")"
  device="$(json_str "$(getprop ro.product.device 2>/dev/null)")"
  oneui="$(json_str "$(getprop ro.build.version.oneui 2>/dev/null)")"
  android_ver="$(json_str "$(getprop ro.build.version.release 2>/dev/null)")"
  thermal_svc="$(json_str "$(detect_thermal_svc)")"

  real_batt_t="$(int_or "$(read_real_batt_temp -999)" -999)"
  rep_batt_t="$(int_or "$(read_line "$SYS_BATT/batt_temp")" -999)"
  chg_t="$(int_or "$(read_line "$SYS_BATT/chg_temp")" -999)"
  usb_t="$(int_or "$(read_line "$SYS_BATT/usb_temp")" -999)"
  lrp_t="$(int_or "$(read_line "$SYS_BATT/lrp")" -999)"
  siop_lvl="$(int_or "$(read_line "$SYS_BATT/siop_level")" 100)"
  batt_stat="$(json_str "$(read_line "$SYS_BATT/status")")"
  cap="$(int_or "$(read_line "$SYS_BATT/capacity")" 0)"
  volt_uv="$(int_or "$(read_line "$SYS_BATT/voltage_now")" 0)"
  curr_ua="$(read_line "$SYS_BATT/batt_current_ua_now")"
  [ -z "$curr_ua" ] && curr_ua="$(read_line "$SYS_BATT/current_now")"
  curr_ua="$(int_or "$curr_ua" 0)"
  chg_type="$(json_str "$(read_line "$SYS_BATT/charge_type")")"

  guard_running="false"
  guard_pid_alive && guard_running="true"

  g_state="UNKNOWN"
  if [ -r "$GUARD_STATE" ]; then
    raw_gs="$(read_line "$GUARD_STATE")"
    case "$raw_gs" in STATE=*) g_state="$(json_str "${raw_gs#STATE=}")" ;; esac
  fi
  clamped=$(clamp_status "$SYS_BATT/batt_temp_test")
  pref_error=''
  if [ -e "$PREF_DIR/error" ]; then
    pref_error=$(read_line "$PREF_DIR/error")
    pref_error=${pref_error:-偏好恢复状态未知}
  elif [ "$MODE" = STOCK ]; then
    for _file in "$PREF_DIR/global.restricted_device_performance" "$PREF_DIR/system.super_fast_charging" "$PREF_DIR/system.adaptive_fast_charging"; do
      [ ! -e "$_file" ] || pref_error='偏好恢复尚未完成'
    done
  fi
  legacy_prefs=false
  [ -f "$CONF_DIR/preferences.tracked" ] || legacy_prefs=true

  ssrm_dis="false"
  [ -f "$SDHMS_FLAG1" ] && ssrm_dis="true"
  sdhms_pid="$(int_or "$(pidof com.sec.android.sdhms 2>/dev/null | awk '{print $1}')" 0)"

  gos_dis="false"
  if [ -x /system/bin/pm ]; then
    case "$(pm list packages -d com.samsung.android.game.gos 2>/dev/null)" in
      *com.samsung.android.game.gos*) gos_dis="true" ;;
    esac
  fi

  light_raw="$(json_str "$(settings get global restricted_device_performance 2>/dev/null)")"
  sfc_raw="$(json_str "$(settings get system super_fast_charging 2>/dev/null)")"
  btcon_dis="false"
  [ "$(getprop persist.vendor.btcon.disable 2>/dev/null)" = "1" ] && btcon_dis="true"

  has_mercury="false"
  [ -r /vendor/etc/mercury.json ] && [ -r "$MODDIR/presets/mercury_stock.json" ] && has_mercury="true"
  has_batt_test="false"
  [ -w "$SYS_BATT/batt_temp_test" ] && has_batt_test="true"
  has_mag_cover="false"
  [ -w "$SYS_BATT/mag_cover" ] && has_mag_cover="true"

  mount_backend="magic_mount"
  if [ -x "$NM_BIN" ] && [ ! -f /data/adb/modules/nomount/disable ]; then
    mount_backend="nomount"
  elif grep -qF " /vendor/etc/mercury.json " /proc/1/mounts 2>/dev/null || grep -qF " /vendor/etc/mercury.json " /proc/mounts 2>/dev/null; then
    mount_backend="bind_mount"
  fi

  nomount_act="false"
  if [ "$has_mercury" = "false" ]; then
    nomount_act="true"
  elif is_mercury_mounted; then
    nomount_act="true"
  fi

  ksu_late="false"
  is_ksu_late_load && ksu_late="true"

  _cpu_info="$(detect_big_cpu_freq)"
  cpu_pol="$(printf '%s' "$_cpu_info" | cut -d'|' -f1)"
  cpu_big="$(int_or "$(printf '%s' "$_cpu_info" | cut -d'|' -f2)" 0)"
  gpu_max="$(detect_gpu_max_mhz)"

  qi2_loaded="false"
  qi2_ko_is_loaded && qi2_loaded="true"
  qi2_kver_ok="false"
  [ -r "$QI2_KO" ] && qi2_kver_ok="true"
  dc_step_loaded="false"
  dc_step_ko_is_loaded && dc_step_loaded="true"
  dc_kver_ok="false"
  [ -r "$DC_STEP_KO" ] && dc_kver_ok="true"

  mag_cover_live="$(int_or "$(read_line "$SYS_BATT/mag_cover")" 0)"
  wpc_op_mode="$(int_or "$(read_line "$SYS_BATT/wpc_op_mode")" 0)"
  wpc_qi_ver="$(int_or "$(read_line "$SYS_BATT/wpc_qi_ver")" 0)"
  wpc_auth_mode="$(int_or "$(read_line "$SYS_BATT/wpc_auth_mode")" 0)"
  wc_op_freq="$(int_or "$(read_line "$SYS_BATT/wc_op_freq")" 0)"
  wc_vout="$(int_or "$(read_line "$SYS_BATT/wc_vout")" 0)"
  wc_vrect="$(int_or "$(read_line "$SYS_BATT/wc_vrect")" 0)"
  w_online="$(int_or "$(read_line /sys/class/power_supply/wireless/online)" 0)"
  dc_step="$(int_or "$(read_line "$SYS_BATT/direct_charging_step")" -1)"
  dc_chg_stat="$(json_str "$(read_line "$SYS_BATT/direct_charging_chg_status")")"

  has_tsp="false"
  tsp_caps=""
  tsp_game_live=-1
  tsp_ta_live=-1
  if [ -r /sys/class/sec/tsp/cmd_list ]; then
    has_tsp="true"
    _tcl="$(cat /sys/class/sec/tsp/cmd_list 2>/dev/null)"
    case "$_tcl" in *set_game_mode*) tsp_caps="${tsp_caps:+$tsp_caps+}game" ;; esac
    case "$_tcl" in *set_fast_response*) tsp_caps="${tsp_caps:+$tsp_caps+}fast" ;; esac
    case "$_tcl" in *set_scan_rate*) tsp_caps="${tsp_caps:+$tsp_caps+}scan" ;; esac
  fi
  if [ -r /sys/class/sec/tsp/debug_info ]; then
    _tdi="$(grep -m1 'EVENT_STATUS:' /sys/class/sec/tsp/debug_info 2>/dev/null)"
    case "$_tdi" in
      *"GAME:1"*) tsp_game_live=1 ;;
      *"GAME:0"*) tsp_game_live=0 ;;
    esac
    case "$_tdi" in
      *"TA:1"*) tsp_ta_live=1 ;;
      *"TA:0"*) tsp_ta_live=0 ;;
    esac
  fi

  cat <<EOF
{
  "model": "$model",
  "device": "$device",
  "oneui": "$oneui",
  "android_ver": "$android_ver",
  "kver": "$(json_str "$KVER")",
  "thermal_svc": "$thermal_svc",
  "mount_backend": "$mount_backend",
  "has_mercury": $has_mercury,
  "has_batt_temp_test": $has_batt_test,
  "has_mag_cover": $has_mag_cover,
  "sensor_mode": "$(json_str "$SENSOR_MODE")",
  "sensor_points": $(int_or "$SENSOR_POINTS" 0),
  "mode": "$(json_str "$MODE")",
  "charging_guard": $CHARGING_GUARD,
  "batt_hard_limit": $BATT_HARD_LIMIT,
  "siop_lock": $SIOP_LOCK,
  "disable_gos": $DISABLE_GOS,
  "disable_light_mode": $DISABLE_LIGHT_MODE,
  "super_fast_chg": $SUPER_FAST_CHG,
  "disable_btcon": $DISABLE_BTCON,
  "qi2_mpp_unlock": $QI2_MPP_UNLOCK,
  "qi2_mag_cover": $QI2_MAG_COVER,
  "qi2_ko_loaded": $qi2_loaded,
  "qi2_kver_match": $qi2_kver_ok,
  "dc_step_unlock": $DC_STEP_UNLOCK,
  "dc_step_ko_loaded": $dc_step_loaded,
  "dc_kver_match": $dc_kver_ok,
  "high_touch_sampling": $HIGH_TOUCH_SAMPLING,
  "has_tsp": $has_tsp,
  "tsp_caps": "$(json_str "$tsp_caps")",
  "tsp_game_live": $tsp_game_live,
  "tsp_ta_live": $tsp_ta_live,
  "direct_charging_step": $dc_step,
  "direct_charging_chg_status": "$dc_chg_stat",
  "mag_cover_live": $mag_cover_live,
  "wpc_op_mode": $wpc_op_mode,
  "wpc_qi_ver": $wpc_qi_ver,
  "wpc_auth_mode": $wpc_auth_mode,
  "wc_op_freq": $wc_op_freq,
  "wc_vout": $wc_vout,
  "wc_vrect": $wc_vrect,
  "wireless_online": $w_online,
  "real_batt_temp": $real_batt_t,
  "reported_batt_temp": $rep_batt_t,
  "chg_temp": $chg_t,
  "usb_temp": $usb_t,
  "lrp_temp": $lrp_t,
  "siop_level": $siop_lvl,
  "batt_status": "$batt_stat",
  "capacity": $cap,
  "voltage_uv": $volt_uv,
  "current_ua": $curr_ua,
  "charge_type": "$chg_type",
  "guard_running": $guard_running,
  "guard_state": "$g_state",
  "clamped": $clamped,
  "preference_error": "$(json_str "$pref_error")",
  "legacy_preferences": $legacy_prefs,
  "ssrm_disabled": $ssrm_dis,
  "sdhms_pid": $sdhms_pid,
  "gos_disabled": $gos_dis,
  "light_mode_raw": "$light_raw",
  "super_fast_raw": "$sfc_raw",
  "btcon_disabled": $btcon_dis,
  "nomount_active": $nomount_act,
  "ksu_late_load": $ksu_late,
  "cpu_big_policy": "$(json_str "$cpu_pol")",
  "cpu_big_limit": $cpu_big,
  "gpu_max_clock": $gpu_max
}
EOF
}

require_recovered() {
  if guard_failed || [ -e "$PREF_DIR/error" ]; then
    echo '上次恢复未确认，请先选择原厂模式重试。' >&2
    exit 1
  fi
}

_recovery_rc=0
cmd="$1"
case "$cmd" in
  mode)
    target="$2"
    load_conf
    [ "$target" = STOCK ] || require_recovered
    case "$target" in
      C)
        MODE="C"
        CHARGING_GUARD=1
        BATT_HARD_LIMIT=460
        SIOP_LOCK=1
        DISABLE_GOS=1
        DISABLE_LIGHT_MODE=1
        SUPER_FAST_CHG=1
        DISABLE_BTCON=1
        QI2_MPP_UNLOCK=1
        QI2_MAG_COVER=1
        DC_STEP_UNLOCK=1
        HIGH_TOUCH_SAMPLING=1
        ;;
      B)
        MODE="B"
        CHARGING_GUARD=1
        BATT_HARD_LIMIT=440
        SIOP_LOCK=1
        DISABLE_GOS=1
        DISABLE_LIGHT_MODE=1
        SUPER_FAST_CHG=1
        DISABLE_BTCON=1
        QI2_MPP_UNLOCK=1
        QI2_MAG_COVER=1
        DC_STEP_UNLOCK=1
        HIGH_TOUCH_SAMPLING=1
        ;;
      STOCK)
        MODE="STOCK"
        stock_options
        DISABLE_GOS=0
        DISABLE_BTCON=0
        QI2_MPP_UNLOCK=0
        DC_STEP_UNLOCK=0
        ;;
      *)
        echo '{"error":"invalid mode"}'
        exit 1
        ;;
    esac
    prepare_preferences all
    save_conf
    if [ "$MODE" = STOCK ]; then manage_guard || _recovery_rc=1; fi
    apply_mercury
    ensure_mercury_mount
    apply_sdhms_flags
    restart_thermal_stack
    ensure_auto_ko
    apply_system_tweaks
    if [ "$MODE" != STOCK ]; then manage_guard || _recovery_rc=1; fi
    print_status_json
    exit "$_recovery_rc"
    ;;

  set)
    key="$2"
    val="$3"
    load_conf
    [ "$MODE" != STOCK ] || { echo '原厂模式下不修改系统设置。' >&2; exit 1; }
    require_recovered
    is_int "$val" || { echo '{"error":"invalid value"}'; exit 1; }
    case "$key" in
      CHARGING_GUARD) [ "$val" -ne 0 ] && CHARGING_GUARD=1 || CHARGING_GUARD=0; save_conf; manage_guard ;;
      BATT_HARD_LIMIT)
        [ "$val" -lt 420 ] && val=420
        [ "$val" -gt 480 ] && val=480
        BATT_HARD_LIMIT="$val"; save_conf; manage_guard
        ;;
      SIOP_LOCK) [ "$val" -ne 0 ] && SIOP_LOCK=1 || SIOP_LOCK=0; save_conf; apply_siop_once; manage_guard ;;
      DISABLE_GOS) [ "$val" -ne 0 ] && DISABLE_GOS=1 || DISABLE_GOS=0; save_conf; apply_gos ;;
      DISABLE_LIGHT_MODE) [ "$val" -ne 0 ] && DISABLE_LIGHT_MODE=1 || DISABLE_LIGHT_MODE=0; prepare_preferences "$key"; save_conf; apply_light_mode || preference_failure ;;
      SUPER_FAST_CHG) [ "$val" -ne 0 ] && SUPER_FAST_CHG=1 || SUPER_FAST_CHG=0; prepare_preferences "$key"; save_conf; apply_super_fast_chg || preference_failure ;;
      DISABLE_BTCON) [ "$val" -ne 0 ] && DISABLE_BTCON=1 || DISABLE_BTCON=0; save_conf; apply_btcon ;;
      QI2_MPP_UNLOCK) [ "$val" -ne 0 ] && QI2_MPP_UNLOCK=1 || QI2_MPP_UNLOCK=0; save_conf; [ "$QI2_MPP_UNLOCK" -eq 1 ] && ensure_auto_ko; apply_qi2 ;;
      QI2_MAG_COVER) [ "$val" -ne 0 ] && QI2_MAG_COVER=1 || QI2_MAG_COVER=0; save_conf; apply_qi2; manage_guard ;;
      DC_STEP_UNLOCK) [ "$val" -ne 0 ] && DC_STEP_UNLOCK=1 || DC_STEP_UNLOCK=0; save_conf; [ "$DC_STEP_UNLOCK" -eq 1 ] && ensure_auto_ko; apply_dc_step ;;
      HIGH_TOUCH_SAMPLING) [ "$val" -ne 0 ] && HIGH_TOUCH_SAMPLING=1 || HIGH_TOUCH_SAMPLING=0; save_conf; apply_touch_sampling pulse; manage_guard ;;
      *) echo '{"error":"invalid key"}'; exit 1 ;;
    esac
    [ "$?" -eq 0 ] || exit 1
    print_status_json
    ;;

  apply)
    phase="$2"
    load_conf
    [ "$MODE" = STOCK ] || require_recovered
    if [ "$phase" = boot ] || [ "$phase" = hot ]; then
      if [ "$MODE" = STOCK ]; then
        manage_guard || _recovery_rc=1
      else
        prepare_preferences all
      fi
    fi
    case "$phase" in
      postfs)
        apply_mercury
        apply_sdhms_flags
        apply_btcon
        ;;
      boot)
        apply_mercury
        ensure_mercury_mount
        apply_sdhms_flags
        if [ "$MODE" != "STOCK" ] && { is_ksu_late_load || [ "${MERCURY_JUST_MOUNTED:-0}" -eq 1 ]; }; then
          restart_thermal_stack
        fi
        ensure_auto_ko
        apply_system_tweaks
        if [ "$MODE" != STOCK ]; then manage_guard || _recovery_rc=1; fi
        ;;
      hot)
        apply_mercury
        ensure_mercury_mount
        apply_sdhms_flags
        restart_thermal_stack
        ensure_auto_ko
        apply_system_tweaks
        if [ "$MODE" != STOCK ]; then manage_guard || _recovery_rc=1; fi
        print_status_json
        ;;
      *) echo '{"error":"invalid phase"}'; exit 1 ;;
    esac
    exit "$_recovery_rc"
    ;;

  status)
    print_status_json
    ;;

  export_diag)
    export_diag "$2"
    ;;

  status_text)
    load_conf
    ensure_sensor_conf
    real_t="$(int_or "$(read_real_batt_temp 0)" 0)"
    rep_t="$(int_or "$(read_line "$SYS_BATT/batt_temp")" 0)"
    siop_lvl="$(int_or "$(read_line "$SYS_BATT/siop_level")" 100)"
    g_st="UNKNOWN"
    [ -r "$GUARD_STATE" ] && g_st="$(read_line "$GUARD_STATE")"
    echo "- 机型: $(getprop ro.product.model) | 当前模式: $MODE | ssrm.disable: $([ -f "$SDHMS_FLAG1" ] && echo ON || echo OFF)"
    echo "- 温度探测: $SENSOR_MODE (${SENSOR_POINTS}点) | 真实电池: $(fmt_deci "$real_t")°C (上报: $(fmt_deci "$rep_t")°C)"
    echo "- SIOP档位: ${siop_lvl}% | 快充守护: $g_st (红线 $(fmt_deci "$BATT_HARD_LIMIT")°C)"
    [ ! -e "$PREF_DIR/error" ] || cat "$PREF_DIR/error" >&2
    [ -f "$CONF_DIR/preferences.tracked" ] || echo '- 旧版修改前的偏好未知，请人工核对。'
    echo "- 内核扩展: DC阶梯=$(dc_step_ko_is_loaded && echo ON || echo SKIP) · Qi2=$(qi2_ko_is_loaded && echo ON || echo SKIP) · 触控高采样=$([ "$HIGH_TOUCH_SAMPLING" -eq 1 ] && echo ON || echo OFF)"
    ;;

  soft_reboot)
    [ -x /data/adb/ksud ] || { echo '{"error":"ksud not found"}'; exit 1; }
    prepare_reboot_cleanup || exit 1
    setsid sh -c 'sleep 0.4; /data/adb/ksud soft-reboot' </dev/null >/dev/null 2>&1 &
    echo '{"ok":true,"action":"soft_reboot"}'
    ;;

  hard_reboot)
    prepare_reboot_cleanup || exit 1
    rmmod qi2_mpp_unlock 2>/dev/null || true
    rmmod dc_step_unlock 2>/dev/null || true
    setsid sh -c 'sleep 0.4; svc power reboot 2>/dev/null || /system/bin/reboot' </dev/null >/dev/null 2>&1 &
    echo '{"ok":true,"action":"hard_reboot"}'
    ;;

  *)
    echo "Usage: ctl.sh {mode <B|C|STOCK>|set <KEY> <VAL>|apply <postfs|boot|hot>|status|export_diag|status_text|soft_reboot|hard_reboot}"
    exit 1
    ;;
esac
