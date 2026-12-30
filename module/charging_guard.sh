#!/system/bin/sh
# Universal Charging Safety Guard Daemon for Samsung Galaxy One UI
# Supports:
#   - IIO_DT: Auto-calibrated hardware ADC thermistor + DT lookup table (wired & wireless bypass)
#   - SPLIT_WPC: Unspoofed batt_wpc_temp cutoff + wired-only bypass (b/d/r 290, no w spoof)
#   - NONE: SIOP_LOCK + mag_cover keepalive only (no blind temperature clamping)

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
GUARD_LOCK="$CONF_DIR/guard.run.lock"
LOCK_OWNED=0

SYS_BATT="/sys/class/power_supply/battery"
NODE_TEST="$SYS_BATT/batt_temp_test"
NODE_BATT_T="$SYS_BATT/batt_temp"
NODE_WPC_T="$SYS_BATT/batt_wpc_temp"
NODE_CHG_T="$SYS_BATT/chg_temp"
NODE_DCHG_T="$SYS_BATT/dchg_temp"
NODE_USB_T="$SYS_BATT/usb_temp"
NODE_LRP="$SYS_BATT/lrp"
NODE_UPDATE="$SYS_BATT/update"
NODE_STATUS="$SYS_BATT/status"
NODE_SIOP="$SYS_BATT/siop_level"
NODE_MAG_COVER="$SYS_BATT/mag_cover"
NODE_W_ONLINE="/sys/class/power_supply/wireless/online"
NODE_TSP_CMD_LIST="/sys/class/sec/tsp/cmd_list"
NODE_SCREEN=""
for _sn in /sys/class/backlight/panel/brightness /sys/class/backlight/panel0-backlight/brightness /sys/class/sec/tsp/enabled; do
  if [ -r "$_sn" ]; then
    NODE_SCREEN="$_sn"
    break
  fi
done

CLAMP_TEMP=290
MIN_ENGAGE_BATT=250
ENGAGE_TEMP=310
RELEASE_LOW_TEMP=270
ENGAGE_CHG_TEMP=380
RELEASE_CHG_TEMP=330
ENGAGE_DCHG_TEMP=400
ENGAGE_LRP_TEMP=335
CHG_HARD_LIMIT=600
USB_HARD_LIMIT=470
MIN_CLAMP_TICKS=15

CLAMPED=0
WPC_CLAMPED=0
DCHG_CLAMPED=0
LRP_CLAMPED=0
SUB_CLAMPED=0
CLAMP_TICKS=0
LRP_VERIFIED=0
LAST_REAL_T=""
RELOAD=1
LAST_STATE=""
FINAL_STATE=0
TSP_SCREEN_WAS_OFF=0
TSP_APPLIED=0

SENSOR_MODE="NONE"
SENSOR_IIO_NODE=""
SENSOR_ADC_DIR="ASC"
SENSOR_ADC_TABLE=""

write_state() {
  if [ "$1" != "$LAST_STATE" ]; then
    save_record "$GUARD_STATE" "STATE=$1" || return 1
    LAST_STATE="$1"
  fi
}

release_all_clamps() {
  _cause="${2:-STOP}"
  _had=0
  { [ "$CLAMPED" -ne 0 ] || [ "$WPC_CLAMPED" -ne 0 ] || [ "$DCHG_CLAMPED" -ne 0 ] || [ "$LRP_CLAMPED" -ne 0 ] || [ "$SUB_CLAMPED" -ne 0 ]; } && _had=1
  _recorded=1
  write_state "${_cause}_PENDING" || _recorded=0
  if ! release_overrides "$SYS_BATT" "$1" "$_had" || [ "$_recorded" = 0 ]; then
    FINAL_STATE=1
    write_state "${_cause}_FAILED"
    exit 1
  fi
  CLAMPED=0
  WPC_CLAMPED=0
  DCHG_CLAMPED=0
  LRP_CLAMPED=0
  SUB_CLAMPED=0
  CLAMP_TICKS=0
  [ "$_cause" = STOP ] || FINAL_STATE=1
  write_state "${_cause}_RELEASED" || { FINAL_STATE=1; exit 1; }
}

release_clamp() {
  if [ "$CLAMPED" -ne 0 ] || [ "$WPC_CLAMPED" -ne 0 ] || [ "$DCHG_CLAMPED" -ne 0 ] || [ "$LRP_CLAMPED" -ne 0 ] || [ "$SUB_CLAMPED" -ne 0 ]; then
    release_all_clamps "$1"
  fi
}

engage_clamps() {
  _changed=0
  if [ -w "$NODE_TEST" ]; then
    if [ "$CLAMPED" -ne 1 ]; then
      echo "b $CLAMP_TEMP" > "$NODE_TEST" 2>/dev/null || true
      CLAMPED=1
      _changed=1
    fi
    if [ "$LRP_CLAMPED" -ne 1 ]; then
      echo "r $CLAMP_TEMP" > "$NODE_TEST" 2>/dev/null || true
      LRP_CLAMPED=1
      _changed=1
    fi
    if [ "$DCHG_CLAMPED" -ne 1 ]; then
      echo "d $CLAMP_TEMP" > "$NODE_TEST" 2>/dev/null || true
      DCHG_CLAMPED=1
      _changed=1
    fi
    if [ "$SUB_CLAMPED" -ne 1 ]; then
      echo "s $CLAMP_TEMP" > "$NODE_TEST" 2>/dev/null || true
      SUB_CLAMPED=1
      _changed=1
    fi
    if [ "$SENSOR_MODE" = "IIO_DT" ]; then
      if [ "$WPC_CLAMPED" -ne 1 ]; then
        echo "w $CLAMP_TEMP" > "$NODE_TEST" 2>/dev/null || true
        WPC_CLAMPED=1
        _changed=1
      fi
    elif [ "$WPC_CLAMPED" -ne 0 ]; then
      echo "w -300" > "$NODE_TEST" 2>/dev/null || true
      WPC_CLAMPED=0
      _changed=1
    fi
    if [ "$CLAMPED" -eq 1 ] && [ "$_changed" -eq 0 ]; then
      _traw=""
      [ -r "$NODE_TEST" ] && { read -r _traw < "$NODE_TEST" 2>/dev/null || true; }
      set -- $_traw
      if is_int "$1" && [ "$1" -ne "$CLAMP_TEMP" ]; then
        echo "b $CLAMP_TEMP" > "$NODE_TEST" 2>/dev/null || true
        echo "r $CLAMP_TEMP" > "$NODE_TEST" 2>/dev/null || true
        echo "d $CLAMP_TEMP" > "$NODE_TEST" 2>/dev/null || true
        echo "s $CLAMP_TEMP" > "$NODE_TEST" 2>/dev/null || true
        [ "$SENSOR_MODE" = "IIO_DT" ] && echo "w $CLAMP_TEMP" > "$NODE_TEST" 2>/dev/null || true
        _changed=1
      fi
      if [ "$LRP_CLAMPED" -eq 1 ] && [ -r "$NODE_LRP" ]; then
        _clrp=""
        read -r _clrp < "$NODE_LRP" 2>/dev/null || true
        if is_int "$_clrp"; then
          if [ "$_clrp" -eq "$CLAMP_TEMP" ]; then
            LRP_VERIFIED=1
          elif [ "$LRP_VERIFIED" -eq 1 ]; then
            echo "r $CLAMP_TEMP" > "$NODE_TEST" 2>/dev/null || true
            _changed=1
          fi
        fi
      fi
    fi
  fi
  if [ "$_changed" -eq 1 ] && [ -w "$NODE_UPDATE" ]; then
    echo 1 > "$NODE_UPDATE" 2>/dev/null || true
  fi
}

cleanup() {
  _exit_code=$?
  trap - EXIT INT TERM HUP
  _cur_pid=""
  [ -r "$GUARD_PID" ] && { read -r _cur_pid < "$GUARD_PID" 2>/dev/null || true; }
  if [ "$LOCK_OWNED" -eq 1 ] && { [ -z "$_cur_pid" ] || [ "$_cur_pid" = "$$" ]; }; then
    if [ "$FINAL_STATE" -eq 0 ]; then
      if [ ! -e "$NODE_TEST" ] && [ "$CLAMPED" -eq 0 ]; then
        write_state OFF
      else
        case "$LAST_STATE" in
          *_PENDING) _cleanup_reason=${LAST_STATE%_PENDING} ;;
          *) _cleanup_reason=STOP ;;
        esac
        if release_overrides "$SYS_BATT" "$LAST_REAL_T" 1 && [ "$_cleanup_reason" = STOP ]; then
          write_state OFF
        else
          write_state "${_cleanup_reason}_FAILED"
          _exit_code=1
        fi
      fi
    fi
    rm -f "$GUARD_PID"
  fi
  if [ "$LOCK_OWNED" -eq 1 ]; then
    _lpid=""
    [ -r "$GUARD_LOCK/pid" ] && { read -r _lpid < "$GUARD_LOCK/pid" 2>/dev/null || true; }
    if [ -z "$_lpid" ] || [ "$_lpid" = "$$" ]; then
      rm -rf "$GUARD_LOCK" 2>/dev/null || true
    fi
    LOCK_OWNED=0
  fi
  exit "$_exit_code"
}

trap cleanup EXIT INT TERM HUP
trap 'RELOAD=1' USR1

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
  if [ "$SENSOR_MODE" = "IIO_DT" ]; then
    if [ -r "$SENSOR_IIO_NODE" ] && [ -n "$SENSOR_ADC_TABLE" ]; then
      _raw_adc=""
      read -r _raw_adc < "$SENSOR_IIO_NODE" 2>/dev/null || true
      if is_int "$_raw_adc"; then
        _t="$(adc_to_deci_c "$_raw_adc" 2>/dev/null)" || return 1
        if is_int "$_t"; then
          echo "$_t"
          return 0
        fi
      fi
    fi
    return 1
  fi
  if [ "$SENSOR_MODE" = "SPLIT_WPC" ]; then
    if [ "$WPC_CLAMPED" -eq 0 ] && [ -r "$NODE_WPC_T" ]; then
      _fb=""
      read -r _fb < "$NODE_WPC_T" 2>/dev/null || true
      if is_int "$_fb"; then
        echo "$_fb"
        return 0
      fi
    fi
  fi
  return 1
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

tsp_pulse_enable() {
  [ -r "$NODE_TSP_CMD_LIST" ] || return 0
  send_tsp_broadcast 0
  sleep 0.35
  send_tsp_broadcast 1
}

load_cfg() {
  CHARGING_GUARD=1
  BATT_HARD_LIMIT=460
  SIOP_LOCK=1
  QI2_MAG_COVER=1
  HIGH_TOUCH_SAMPLING=1
  [ -f "$CONF" ] && . "$CONF" 2>/dev/null || true

  if [ ! -f "$SENSOR_CONF" ] && [ -x "$MODDIR/sensor_probe.sh" -o -f "$MODDIR/sensor_probe.sh" ]; then
    sh "$MODDIR/sensor_probe.sh" "$SENSOR_CONF" >/dev/null 2>&1 || true
  fi
  SENSOR_MODE="NONE"
  SENSOR_IIO_NODE=""
  SENSOR_ADC_DIR="ASC"
  SENSOR_ADC_TABLE=""
  [ -f "$SENSOR_CONF" ] && . "$SENSOR_CONF" 2>/dev/null || true

  is_int "$BATT_HARD_LIMIT" || BATT_HARD_LIMIT=460
  [ "$BATT_HARD_LIMIT" -lt 420 ] && BATT_HARD_LIMIT=420
  [ "$BATT_HARD_LIMIT" -gt 480 ] && BATT_HARD_LIMIT=480
  is_int "$CHARGING_GUARD" || CHARGING_GUARD=1
  is_int "$SIOP_LOCK" || SIOP_LOCK=1
  is_int "$QI2_MAG_COVER" || QI2_MAG_COVER=1
  is_int "$HIGH_TOUCH_SAMPLING" || HIGH_TOUCH_SAMPLING=1
  [ "$HIGH_TOUCH_SAMPLING" -ne 1 ] && TSP_APPLIED=0
  RELOAD=0
}

acquire_singleton_lock() {
  mkdir -p "$CONF_DIR"
  _try=0
  _empty_tries=0
  while [ "$_try" -lt 10 ]; do
    if mkdir "$GUARD_LOCK" 2>/dev/null; then
      echo "$$" > "$GUARD_LOCK/pid" 2>/dev/null || true
      echo "$$" > "$GUARD_PID" 2>/dev/null || true
      LOCK_OWNED=1
      return 0
    fi
    _opid=""
    [ -r "$GUARD_LOCK/pid" ] && { read -r _opid < "$GUARD_LOCK/pid" 2>/dev/null || true; }
    if is_int "$_opid" && kill -0 "$_opid" 2>/dev/null; then
      _alive_guard=1
      if [ -d /proc ]; then
        _alive_guard=0
        if [ -r "/proc/$_opid/cmdline" ]; then
          case "$(tr '\0' ' ' < "/proc/$_opid/cmdline" 2>/dev/null)" in
            *charging_guard.sh*) _alive_guard=1 ;;
          esac
        fi
      fi
      if [ "$_alive_guard" -eq 1 ]; then
        kill -USR1 "$_opid" 2>/dev/null || true
        return 1
      fi
      rm -rf "$GUARD_LOCK" 2>/dev/null || true
    elif is_int "$_opid"; then
      rm -rf "$GUARD_LOCK" 2>/dev/null || true
    else
      _empty_tries=$((_empty_tries + 1))
      if [ "$_empty_tries" -ge 3 ]; then
        rm -rf "$GUARD_LOCK" 2>/dev/null || true
        _empty_tries=0
      else
        sleep 0.2
      fi
    fi
    _try=$((_try + 1))
  done
  return 1
}

guard_failed && exit 1
acquire_singleton_lock || exit 0
load_cfg

while true; do
  [ "$RELOAD" -eq 1 ] && load_cfg

  if [ "$MODE" = STOCK ] || [ -e "$PREF_DIR/error" ] || { [ "$CHARGING_GUARD" -ne 1 ] && [ "$SIOP_LOCK" -ne 1 ] && [ "$QI2_MAG_COVER" -ne 1 ] && [ "$HIGH_TOUCH_SAMPLING" -ne 1 ]; }; then
    exit 0
  fi

  if [ "$HIGH_TOUCH_SAMPLING" -eq 1 ] && [ -r "$NODE_TSP_CMD_LIST" ] && [ -n "$NODE_SCREEN" ]; then
    _scr=""
    read -r _scr < "$NODE_SCREEN" 2>/dev/null || true
    if [ "$_scr" = "0" ]; then
      TSP_SCREEN_WAS_OFF=1
    elif is_int "$_scr" && [ "$_scr" -gt 0 ]; then
      if [ "$TSP_SCREEN_WAS_OFF" -eq 1 ]; then
        TSP_SCREEN_WAS_OFF=0
        tsp_pulse_enable
        TSP_APPLIED=1
      elif [ "$TSP_APPLIED" -eq 0 ]; then
        tsp_pulse_enable
        TSP_APPLIED=1
      fi
    fi
  fi

  W_ONLINE=""
  [ -r "$NODE_W_ONLINE" ] && { read -r W_ONLINE < "$NODE_W_ONLINE" 2>/dev/null || true; }
  is_int "$W_ONLINE" || W_ONLINE=0

  if [ "$QI2_MAG_COVER" -eq 1 ] && [ "$W_ONLINE" -ne 1 ] && [ -w "$NODE_MAG_COVER" ]; then
    CUR_MC=""
    read -r CUR_MC < "$NODE_MAG_COVER" 2>/dev/null || true
    if [ "$CUR_MC" = "0" ]; then
      echo 1 > "$NODE_MAG_COVER" 2>/dev/null || true
    fi
  fi

  STATUS=""
  [ -r "$NODE_STATUS" ] && { read -r STATUS < "$NODE_STATUS" 2>/dev/null || true; }
  if [ "$STATUS" != "Charging" ]; then
    release_clamp "$LAST_REAL_T"
    write_state "IDLE"
    if [ "$QI2_MAG_COVER" -eq 1 ] || [ "$HIGH_TOUCH_SAMPLING" -eq 1 ]; then
      sleep 2
    else
      sleep 5
    fi
    continue
  fi

  SIOP=""
  [ -r "$NODE_SIOP" ] && { read -r SIOP < "$NODE_SIOP" 2>/dev/null || true; }
  [ -z "$SIOP" ] && SIOP="100"
  if [ "$SIOP_LOCK" -eq 1 ] && [ -w "$NODE_SIOP" ] && [ "$SIOP" != "100" ]; then
    echo 100 > "$NODE_SIOP" 2>/dev/null || true
  fi

  if [ "$CHARGING_GUARD" -ne 1 ] || [ "$SENSOR_MODE" = "NONE" ] || [ ! -w "$NODE_TEST" ]; then
    release_clamp "$LAST_REAL_T"
    if [ "$CHARGING_GUARD" -eq 1 ] && [ "$SENSOR_MODE" = "NONE" ]; then
      write_state "NO_SENSOR"
    else
      write_state "SIOP_ONLY"
    fi
    sleep 3
    continue
  fi

  REAL_T="$(read_real_batt_temp || true)"
  CHG_T=""
  DCHG_T=""
  USB_T=""
  LRP_T=""
  [ -r "$NODE_CHG_T" ] && { read -r CHG_T < "$NODE_CHG_T" 2>/dev/null || true; }
  [ -r "$NODE_DCHG_T" ] && { read -r DCHG_T < "$NODE_DCHG_T" 2>/dev/null || true; }
  [ -r "$NODE_USB_T" ] && { read -r USB_T < "$NODE_USB_T" 2>/dev/null || true; }
  [ -r "$NODE_LRP" ] && { read -r LRP_T < "$NODE_LRP" 2>/dev/null || true; }
  [ -z "$CHG_T" ] && CHG_T="0"
  [ -z "$DCHG_T" ] && DCHG_T="0"
  [ -z "$USB_T" ] && USB_T="0"
  [ -z "$LRP_T" ] && LRP_T="0"

  if ! is_int "$REAL_T" || [ "$REAL_T" -lt -200 ] || [ "$REAL_T" -gt 900 ]; then
    release_all_clamps '' FAILSAFE
    exit 0
  fi
  LAST_REAL_T="$REAL_T"
  is_int "$CHG_T" || CHG_T=0
  is_int "$DCHG_T" || DCHG_T=0
  is_int "$USB_T" || USB_T=0
  is_int "$LRP_T" || LRP_T=0

  if [ "$REAL_T" -ge "$BATT_HARD_LIMIT" ] || [ "$CHG_T" -ge "$CHG_HARD_LIMIT" ] || [ "$USB_T" -ge "$USB_HARD_LIMIT" ]; then
    release_all_clamps "$REAL_T" TRIPPED
    exit 0
  fi

  if [ "$REAL_T" -lt "$MIN_ENGAGE_BATT" ]; then
    release_clamp "$REAL_T"
    write_state "IDLE"
  elif [ "$REAL_T" -ge "$ENGAGE_TEMP" ] || [ "$CHG_T" -ge "$ENGAGE_CHG_TEMP" ] || { [ "$DCHG_CLAMPED" -eq 0 ] && [ "$DCHG_T" -ge "$ENGAGE_DCHG_TEMP" ]; } || { [ "$LRP_CLAMPED" -eq 0 ] && [ "$LRP_T" -ge "$ENGAGE_LRP_TEMP" ]; }; then
    engage_clamps
    CLAMP_TICKS=$((CLAMP_TICKS + 1))
    write_state "BYPASS"
  elif [ "$REAL_T" -le "$RELEASE_LOW_TEMP" ] && [ "$CHG_T" -le "$RELEASE_CHG_TEMP" ] && [ "$CLAMP_TICKS" -ge "$MIN_CLAMP_TICKS" ]; then
    release_clamp "$REAL_T"
    write_state "IDLE"
  else
    if [ "$CLAMPED" -eq 1 ]; then
      engage_clamps
      CLAMP_TICKS=$((CLAMP_TICKS + 1))
      write_state "BYPASS"
    else
      write_state "IDLE"
    fi
  fi

  sleep 2
done
