#!/system/bin/sh
# Auto-detect & verify real battery thermistor source from Device Tree + IIO on any Samsung Galaxy
# Writes verified config into <output_conf> (default: /data/adb/fk-samsung/sensor.conf)

OUT_CONF="${1:-/data/adb/fk-samsung/sensor.conf}"
SYS_BATT="/sys/class/power_supply/battery"
DT_ROOT="/sys/firmware/devicetree/base"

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

read_line() {
  _v=""
  if [ -r "$1" ]; then
    read -r _v < "$1" 2>/dev/null || true
  fi
  echo "$_v"
}

decode_dt_words() {
  _f="$1"
  _signed="$2"
  [ -r "$_f" ] || return 1
  od -An -tx1 -v "$_f" 2>/dev/null | awk -v signed_flag="$_signed" '
    BEGIN {
      for (i = 0; i < 16; i++) {
        h[sprintf("%x", i)] = i
        h[sprintf("%X", i)] = i
      }
      n = 0
    }
    {
      for (i = 1; i <= NF; i++) b[n++] = $i
    }
    END {
      if (n < 8 || (n % 4) != 0) exit 1
      cnt = int(n / 4)
      for (k = 0; k < cnt; k++) {
        j = k * 4
        b0 = h[substr(b[j],1,1)]*16 + h[substr(b[j],2,1)]
        b1 = h[substr(b[j+1],1,1)]*16 + h[substr(b[j+1],2,1)]
        b2 = h[substr(b[j+2],1,1)]*16 + h[substr(b[j+2],2,1)]
        b3 = h[substr(b[j+3],1,1)]*16 + h[substr(b[j+3],2,1)]
        val = ((b0 * 256 + b1) * 256 + b2) * 256 + b3
        if (signed_flag == 1 && b0 >= 128) val -= 4294967296
        printf "%s%.0f", (k > 0 ? " " : ""), val
      }
    }
  '
}

build_pair_table() {
  _adcs="$1"
  _temps="$2"
  awk -v adcs="$_adcs" -v temps="$_temps" '
    BEGIN {
      na = split(adcs, a, /[ \t]+/)
      nt = split(temps, t, /[ \t]+/)
      if (na < 4 || na != nt) exit 1
      for (i = 1; i <= na; i++) {
        an[i] = a[i] + 0
      }
      dir = ""
      for (i = 2; i <= na; i++) {
        if (an[i] != an[i-1]) {
          dir = (an[i] > an[i-1]) ? "ASC" : "DESC"
          break
        }
      }
      if (dir == "") dir = (an[na] >= an[1]) ? "ASC" : "DESC"
      for (i = 2; i <= na; i++) {
        if (dir == "ASC" && an[i] < an[i-1]) exit 1
        if (dir == "DESC" && an[i] > an[i-1]) exit 1
      }
      out = ""
      for (i = 1; i <= na; i++) {
        out = out (i > 1 ? " " : "") a[i] " " t[i]
      }
      print dir "|" na "|" a[1] "|" a[na] "|" out
    }
  '
}

interp_adc() {
  _raw="$1"
  _dir="$2"
  _tbl="$3"
  awk -v x="$_raw" -v dir="$_dir" -v tbl="$_tbl" '
    BEGIN {
      m = split(tbl, v, /[ \t]+/)
      if (m < 4 || (m % 2) != 0) exit 1
      n = int(m / 2)
      for (i = 1; i <= n; i++) {
        a[i] = v[i*2 - 1] + 0.0
        t[i] = v[i*2] + 0.0
      }
      if (dir == "ASC") {
        if (x <= a[1]) { printf "%.0f", t[1]; exit 0 }
        if (x >= a[n]) { printf "%.0f", t[n]; exit 0 }
        for (i = 2; i <= n; i++) {
          if (x <= a[i]) {
            span = a[i] - a[i-1]
            res = (span == 0) ? t[i] : t[i-1] + ((x - a[i-1]) * (t[i] - t[i-1])) / span
            printf "%.0f", res
            exit 0
          }
        }
      } else {
        if (x >= a[1]) { printf "%.0f", t[1]; exit 0 }
        if (x <= a[n]) { printf "%.0f", t[n]; exit 0 }
        for (i = 2; i <= n; i++) {
          if (x >= a[i]) {
            span = a[i-1] - a[i]
            res = (span == 0) ? t[i] : t[i-1] + ((a[i-1] - x) * (t[i] - t[i-1])) / span
            printf "%.0f", res
            exit 0
          }
        }
      }
    }
  '
}

# Reference real battery temp from unspoofed sysfs (if currently clamped, prefer batt_temp_raw / un-clamped channel)
REF_TEMP=""
_wpc_t="$(read_line "$SYS_BATT/batt_wpc_temp")"
_bat_t="$(read_line "$SYS_BATT/batt_temp")"
_raw_t="$(read_line "$SYS_BATT/batt_temp_raw")"
_test_raw="$(read_line "$SYS_BATT/batt_temp_test")"
_b_clamped=0
_w_clamped=0
if [ -n "$_test_raw" ]; then
  set -- $_test_raw
  is_int "$1" && [ "$1" -gt -300 ] && [ "$1" -lt 901 ] && _b_clamped=1
  is_int "$3" && [ "$3" -gt -300 ] && [ "$3" -lt 901 ] && _w_clamped=1
fi

if [ "$_b_clamped" -eq 0 ] && is_int "$_bat_t" && [ "$_bat_t" -gt -200 ] && [ "$_bat_t" -lt 850 ]; then
  REF_TEMP="$_bat_t"
elif is_int "$_raw_t" && [ "$_raw_t" -gt -200 ] && [ "$_raw_t" -lt 850 ]; then
  REF_TEMP="$_raw_t"
elif [ "$_w_clamped" -eq 0 ] && is_int "$_wpc_t" && [ "$_wpc_t" -gt -200 ] && [ "$_wpc_t" -lt 850 ] && [ "$_wpc_t" -ne 0 ]; then
  REF_TEMP="$_wpc_t"
fi

# Collect DT temp table dirs (prefer wpc_temp_table over main temp_table)
DT_DIRS=""
for _f in $(find "$DT_ROOT" \( -name "battery,wpc_temp_table_adc" -o -name "battery,temp_table_adc" \) 2>/dev/null); do
  _dn="${_f%/*}"
  case " $DT_DIRS " in
    *" $_dn "*) ;;
    *) DT_DIRS="$DT_DIRS $_dn" ;;
  esac
done

# Collect IIO thermistor inputs sorted by priority: wpc > bat/batt
IIO_WPC=""
IIO_BAT=""
for _p in /sys/bus/iio/devices/iio:device*/in_temp*input /sys/bus/iio/devices/iio:device*/in_voltage*input; do
  [ -r "$_p" ] || continue
  case "$_p" in
    *wpc*thm*|*wpc*therm*) IIO_WPC="$IIO_WPC $_p" ;;
    *bat_thm*|*batt*thm*|*bat_therm*|*batt*therm*) IIO_BAT="$IIO_BAT $_p" ;;
  esac
done

FOUND_MODE=""
FOUND_IIO=""
FOUND_DIR=""
FOUND_TABLE=""
FOUND_POINTS=0
FOUND_EST=""

try_pair() {
  _iio="$1"
  _adc_f="$2"
  _dat_f="$3"
  [ -r "$_iio" ] && [ -r "$_adc_f" ] && [ -r "$_dat_f" ] || return 1

  _raw="$(read_line "$_iio" | tr -d ' \r\n')"
  is_int "$_raw" || return 1

  _adcs="$(decode_dt_words "$_adc_f" 0)" || return 1
  _temps="$(decode_dt_words "$_dat_f" 1)" || return 1
  _meta="$(build_pair_table "$_adcs" "$_temps")" || return 1

  _dir="$(printf '%s' "$_meta" | cut -d'|' -f1)"
  _cnt="$(printf '%s' "$_meta" | cut -d'|' -f2)"
  _a_first="$(printf '%s' "$_meta" | cut -d'|' -f3)"
  _a_last="$(printf '%s' "$_meta" | cut -d'|' -f4)"
  _tbl="$(printf '%s' "$_meta" | cut -d'|' -f5)"

  if [ "$_dir" = "ASC" ]; then
    _min_a="$_a_first"; _max_a="$_a_last"
  else
    _min_a="$_a_last"; _max_a="$_a_first"
  fi
  [ "$_raw" -ge "$_min_a" ] && [ "$_raw" -le "$_max_a" ] || return 1

  _est="$(interp_adc "$_raw" "$_dir" "$_tbl")" || return 1
  is_int "$_est" || return 1
  [ "$_est" -ge -150 ] && [ "$_est" -le 850 ] || return 1

  if is_int "$REF_TEMP"; then
    _diff=$((_est - REF_TEMP))
    [ "$_diff" -lt 0 ] && _diff=$((-_diff))
    [ "$_diff" -le 30 ] || return 1
  fi

  FOUND_MODE="IIO_DT"
  FOUND_IIO="$_iio"
  FOUND_DIR="$_dir"
  FOUND_TABLE="$_tbl"
  FOUND_POINTS="$_cnt"
  FOUND_EST="$_est"
  return 0
}

# Match BAT nodes against temp_table first, then WPC nodes against wpc_temp_table
for _d in $DT_DIRS; do
  for _iio in $IIO_BAT; do
    try_pair "$_iio" "$_d/battery,temp_table_adc" "$_d/battery,temp_table_data" && break 2
  done
  for _iio in $IIO_WPC; do
    try_pair "$_iio" "$_d/battery,wpc_temp_table_adc" "$_d/battery,wpc_temp_table_data" && break 2
  done
  for _iio in $IIO_BAT $IIO_WPC; do
    try_pair "$_iio" "$_d/battery,temp_table_adc" "$_d/battery,temp_table_data" && break 2
    try_pair "$_iio" "$_d/battery,wpc_temp_table_adc" "$_d/battery,wpc_temp_table_data" && break 2
  done
done

if [ -z "$FOUND_MODE" ]; then
  _wpc_ok=0
  if [ "$_w_clamped" -eq 0 ] && [ -w "$SYS_BATT/batt_temp_test" ] && [ -r "$SYS_BATT/batt_wpc_temp" ] && is_int "$_wpc_t" && [ "$_wpc_t" -gt -200 ] && [ "$_wpc_t" -lt 850 ]; then
    if [ "$_b_clamped" -eq 0 ] && is_int "$_bat_t" && [ "$_bat_t" -gt -200 ] && [ "$_bat_t" -lt 850 ]; then
      _wdiff=$((_wpc_t - _bat_t))
      [ "$_wdiff" -lt 0 ] && _wdiff=$((-_wdiff))
      [ "$_wdiff" -le 80 ] && _wpc_ok=1
    elif [ "$_wpc_t" -ne 0 ]; then
      _wpc_ok=1
    fi
  fi
  if [ "$_wpc_ok" -eq 1 ]; then
    FOUND_MODE="SPLIT_WPC"
    FOUND_EST="$_wpc_t"
  else
    FOUND_MODE="NONE"
  fi
fi

mkdir -p "$(dirname "$OUT_CONF")"
cat > "$OUT_CONF" <<EOF
SENSOR_MODE="$FOUND_MODE"
SENSOR_IIO_NODE="$FOUND_IIO"
SENSOR_ADC_DIR="$FOUND_DIR"
SENSOR_POINTS=$FOUND_POINTS
SENSOR_REF_TEMP="${REF_TEMP:-}"
SENSOR_PROBE_TEMP="${FOUND_EST:-}"
SENSOR_ADC_TABLE="$FOUND_TABLE"
EOF
chmod 0644 "$OUT_CONF"
echo "SENSOR_MODE=$FOUND_MODE POINTS=$FOUND_POINTS REF=${REF_TEMP:-NA} EST=${FOUND_EST:-NA} NODE=${FOUND_IIO:-NONE}"
