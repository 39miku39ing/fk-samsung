#!/system/bin/sh
# Universal Samsung Galaxy One UI Installer (Magisk / KernelSU / APatch / NoMount)

MFR="$(getprop ro.product.manufacturer)"
BRAND="$(getprop ro.product.brand)"
MODEL="$(getprop ro.product.model)"
DEVICE="$(getprop ro.product.device)"
KVER="$(uname -r 2>/dev/null)"

ui_print "- 项目: fk-samsung | 作者: @爱丽数码"
ui_print "- 设备识别: $MODEL ($DEVICE · $MFR / $BRAND)"
case "${MFR}${BRAND}" in
  *samsung*|*Samsung*|*SAMSUNG*)
    ui_print "- 已确认三星 Galaxy 设备，开始动态适配本机硬件与温控..."
    ;;
  *)
    ui_print "! 警告: 非三星设备 ($MFR/$BRAND)，One UI 专属项将自动跳过"
    ;;
esac

CONF_DIR="/data/adb/fk-samsung"
BACKUP_DIR="$CONF_DIR/stock_backup"
if [ -x /data/adb/modules/nomount/bin/nm ] && [ ! -f /data/adb/modules/nomount/disable ]; then
  VENDOR_ETC_DIR="$MODPATH/vendor/etc"
  MERCURY_PREFIX="$MODPATH/vendor"
else
  VENDOR_ETC_DIR="$MODPATH/system/vendor/etc"
  MERCURY_PREFIX="$MODPATH/system/vendor"
fi
mkdir -p "$CONF_DIR" "$BACKUP_DIR" "$MODPATH/presets" "$VENDOR_ETC_DIR"
chmod 0755 "$CONF_DIR" "$BACKUP_DIR"

# Auto-migrate legacy typo module (fk_sansung -> fk-samsung) before backing up /vendor/etc/mercury*.json
LEGACY_CONF="/data/adb/fk_sansung"
LEGACY_MOD="/data/adb/modules/fk_sansung"
if [ -d "$LEGACY_CONF" ] || [ -d "$LEGACY_MOD" ]; then
  pkill -f "[f]k_sansung/charging_guard.sh" 2>/dev/null || true
  [ -w /sys/class/power_supply/battery/batt_temp_test ] && {
    echo "b -300" > /sys/class/power_supply/battery/batt_temp_test 2>/dev/null || true
    echo "w -300" > /sys/class/power_supply/battery/batt_temp_test 2>/dev/null || true
    echo "d -300" > /sys/class/power_supply/battery/batt_temp_test 2>/dev/null || true
    echo "s -300" > /sys/class/power_supply/battery/batt_temp_test 2>/dev/null || true
    echo "r 0" > /sys/class/power_supply/battery/batt_temp_test 2>/dev/null || true
    [ -w /sys/class/power_supply/battery/update ] && echo 1 > /sys/class/power_supply/battery/update 2>/dev/null || true
  }
  if [ -d "$LEGACY_CONF/stock_backup" ]; then
    for _m in mercury.json mercury_hv.json; do
      if [ -s "$LEGACY_CONF/stock_backup/$_m" ] && [ ! -s "$BACKUP_DIR/$_m" ]; then
        cp -f "$LEGACY_CONF/stock_backup/$_m" "$BACKUP_DIR/$_m"
        chmod 0644 "$BACKUP_DIR/$_m"
      fi
    done
  fi
  if [ -s "$LEGACY_CONF/config.sh" ] && [ ! -s "$CONF_DIR/config.sh" ]; then
    cp -f "$LEGACY_CONF/config.sh" "$CONF_DIR/config.sh"
    chmod 0644 "$CONF_DIR/config.sh"
  fi
  if [ -d "$LEGACY_MOD" ]; then
    : > "$LEGACY_MOD/disable" 2>/dev/null || true
    : > "$LEGACY_MOD/remove" 2>/dev/null || true
  fi
  ui_print "- 已检测到旧版 fk_sansung，已迁移原厂备份并标记自动清理"
fi

if [ ! -f "$CONF_DIR/config.sh" ]; then
  # Upgrades cannot reconstruct preferences changed before tracking began.
  touch "$CONF_DIR/preferences.tracked" || ui_print '! 偏好跟踪标记保存失败'
  cat "$MODPATH/config.default.sh" > "$CONF_DIR/config.sh"
  chmod 0644 "$CONF_DIR/config.sh"
  ui_print "- 已初始化默认配置: Plan C (满血性能与快充)"
else
  ui_print "- 检测到已有配置，已保留用户设置"
fi

# 1. Warn on conflicting thermal modules modifying mercury.json, then back up and dynamically patch THIS phone's own mercury*.json
CONFLICT_MODS=""
for _md in /data/adb/modules/*; do
  [ -d "$_md" ] || continue
  _mname="$(basename "$_md")"
  case "$_mname" in
    fk-samsung|fk_sansung) continue ;;
  esac
  [ -f "$_md/disable" ] || [ -f "$_md/remove" ] && continue
  if [ -e "$_md/system/vendor/etc/mercury.json" ] || [ -e "$_md/vendor/etc/mercury.json" ]; then
    CONFLICT_MODS="${CONFLICT_MODS:+$CONFLICT_MODS, }$_mname"
  fi
done
if [ -x /data/adb/modules/nomount/bin/nm ] && [ ! -f /data/adb/modules/nomount/disable ]; then
  _nm_m="$(/data/adb/modules/nomount/bin/nm rule list 2>/dev/null | grep -F "/vendor/etc/mercury.json" || true)"
  if [ -n "$_nm_m" ]; then
    case "$_nm_m" in
      *"/fk-samsung/"*|*"/fk_sansung/"*) ;;
      *) CONFLICT_MODS="${CONFLICT_MODS:+$CONFLICT_MODS, }nomount规则" ;;
    esac
  fi
fi
if [ -n "$CONFLICT_MODS" ]; then
  ui_print "! 警告: 检测到冲突温控模块 ($CONFLICT_MODS) 也修改了 mercury.json，建议卸载冲突模块并重启后再刷入！"
fi

PATCH_AWK="$MODPATH/tools/patch_mercury.awk"
HAS_MERCURY=0

patch_one_mercury() {
  _name="$1"
  _src_sys="/vendor/etc/$_name.json"
  _bak="$BACKUP_DIR/$_name.json"

  if [ ! -s "$_bak" ] && [ -s "$_src_sys" ]; then
    cp -f "$_src_sys" "$_bak"
    chmod 0644 "$_bak"
  fi
  [ -s "$_bak" ] || return 1

  cat "$_bak" > "$MODPATH/presets/${_name}_stock.json"
  if ! awk -v delta=8.0 -f "$PATCH_AWK" "$_bak" > "$MODPATH/presets/${_name}_b.json" || \
     ! awk -v delta=14.0 -f "$PATCH_AWK" "$_bak" > "$MODPATH/presets/${_name}_c.json"; then
    rm -f "$MODPATH/presets/${_name}_b.json" "$MODPATH/presets/${_name}_c.json" "$MODPATH/presets/${_name}_stock.json"
    return 1
  fi

  if [ ! -s "$MODPATH/presets/${_name}_b.json" ] || [ ! -s "$MODPATH/presets/${_name}_c.json" ]; then
    rm -f "$MODPATH/presets/${_name}_b.json" "$MODPATH/presets/${_name}_c.json" "$MODPATH/presets/${_name}_stock.json"
    return 1
  fi
  if cmp -s "$MODPATH/presets/${_name}_stock.json" "$MODPATH/presets/${_name}_c.json"; then
    rm -f "$MODPATH/presets/${_name}_b.json" "$MODPATH/presets/${_name}_c.json" "$MODPATH/presets/${_name}_stock.json"
    return 1
  fi
  return 0
}

if patch_one_mercury "mercury"; then
  HAS_MERCURY=1
  patch_one_mercury "mercury_hv" || true
  ui_print "- Mercury 动态偏移生成成功 (-8°C / -14°C)"
else
  ui_print "- 本机无兼容 mercury.json（或无需偏移），将使用 SDHMS + 内核限流解锁方案"
  rm -rf "$MODPATH/vendor" "$MODPATH/system"
fi

# 2. Apply preset matching config
. "$CONF_DIR/config.sh"
if [ "$HAS_MERCURY" -eq 1 ]; then
  case "$MODE" in
    B)
      cat "$MODPATH/presets/mercury_b.json" > "$VENDOR_ETC_DIR/mercury.json"
      [ -r "$MODPATH/presets/mercury_hv_b.json" ] && cat "$MODPATH/presets/mercury_hv_b.json" > "$VENDOR_ETC_DIR/mercury_hv.json"
      ;;
    STOCK)
      cat "$MODPATH/presets/mercury_stock.json" > "$VENDOR_ETC_DIR/mercury.json"
      [ -r "$MODPATH/presets/mercury_hv_stock.json" ] && cat "$MODPATH/presets/mercury_hv_stock.json" > "$VENDOR_ETC_DIR/mercury_hv.json"
      ;;
    *)
      cat "$MODPATH/presets/mercury_c.json" > "$VENDOR_ETC_DIR/mercury.json"
      [ -r "$MODPATH/presets/mercury_hv_c.json" ] && cat "$MODPATH/presets/mercury_hv_c.json" > "$VENDOR_ETC_DIR/mercury_hv.json"
      ;;
  esac
fi

# 3. Auto-probe and verify real battery thermistor from DT + IIO (clear any active spoof first)
[ -w /sys/class/power_supply/battery/batt_temp_test ] && {
  echo "b -300" > /sys/class/power_supply/battery/batt_temp_test 2>/dev/null || true
  echo "w -300" > /sys/class/power_supply/battery/batt_temp_test 2>/dev/null || true
  echo "d -300" > /sys/class/power_supply/battery/batt_temp_test 2>/dev/null || true
  echo "s -300" > /sys/class/power_supply/battery/batt_temp_test 2>/dev/null || true
  echo "r 0" > /sys/class/power_supply/battery/batt_temp_test 2>/dev/null || true
  [ -w /sys/class/power_supply/battery/update ] && echo 1 > /sys/class/power_supply/battery/update 2>/dev/null || true
}
PROBE_OUT="$(sh "$MODPATH/sensor_probe.sh" "$CONF_DIR/sensor.conf" 2>/dev/null)"
ui_print "- 电池热敏自检: $PROBE_OUT"

# 4. Report kernel plugin & hardware capability detection (auto-generate LKM if not in prebuilt whitelist)
[ -w /sys/class/power_supply/battery/mag_cover ] && MC_SUP="支持" || MC_SUP="无此节点"
[ -f "$MODPATH/tools/lkm_autopatch" ] && chmod 0755 "$MODPATH/tools/lkm_autopatch" 2>/dev/null || true
AUTO_KO_DIR="$CONF_DIR/auto_ko/$KVER"

PRE_DC=0; PRE_QI2=0
[ -r "$MODPATH/ko/$KVER/dc_step_unlock.ko" ] && PRE_DC=1
[ -r "$MODPATH/ko/$KVER/qi2_mpp_unlock.ko" ] && PRE_QI2=1

if { [ "$PRE_DC" -eq 0 ] || [ "$PRE_QI2" -eq 0 ]; } && [ -x "$MODPATH/tools/lkm_autopatch" ]; then
  rm -rf "$AUTO_KO_DIR" 2>/dev/null || true
  _ap_flags=""
  [ "$PRE_DC" -eq 1 ] && _ap_flags="$_ap_flags --skip-dc"
  [ "$PRE_QI2" -eq 1 ] && _ap_flags="$_ap_flags --skip-qi2"
  "$MODPATH/tools/lkm_autopatch" auto "$AUTO_KO_DIR" $_ap_flags >/dev/null 2>&1 || true

  _auto_ko_ok=0
  if [ -r "$AUTO_KO_DIR/dc_step_unlock.ko" ] || [ -r "$AUTO_KO_DIR/qi2_mpp_unlock.ko" ]; then
    _auto_ko_ok=1
  fi
  _in_android=0
  if [ "${BOOTMODE:-false}" = "true" ] || [ "$(getprop sys.boot_completed 2>/dev/null)" = "1" ]; then
    _in_android=1
  fi
  _has_vendor_mods=0
  if [ -n "$(find /vendor_dlkm/lib/modules /vendor/lib/modules -maxdepth 3 -name '*.ko' 2>/dev/null | head -n 1)" ]; then
    _has_vendor_mods=1
  fi
  if [ "$_auto_ko_ok" -eq 1 ] || { [ "$_in_android" -eq 1 ] && [ "$_has_vendor_mods" -eq 1 ]; }; then
    mkdir -p "$AUTO_KO_DIR" 2>/dev/null || true
    : > "$AUTO_KO_DIR/.tried" 2>/dev/null || true
  fi
fi

KO_LIST=""
if [ "$PRE_DC" -eq 1 ]; then
  KO_LIST="DC阶梯(预置)"
elif [ -r "$AUTO_KO_DIR/dc_step_unlock.ko" ]; then
  KO_LIST="DC阶梯(自动适配)"
fi
if [ "$PRE_QI2" -eq 1 ]; then
  KO_LIST="${KO_LIST:+$KO_LIST+}Qi2 MPP(预置)"
elif [ -r "$AUTO_KO_DIR/qi2_mpp_unlock.ko" ]; then
  KO_LIST="${KO_LIST:+$KO_LIST+}Qi2 MPP(自动适配)"
fi
if [ -n "$KO_LIST" ]; then
  KO_SUP="已就绪 ($KO_LIST)"
else
  KO_SUP="未匹配当前内核 ($KVER)，已安全跳过 .ko"
fi
ui_print "- Qi2 磁吸模拟: $MC_SUP | 底层 LKM 扩展: $KO_SUP"

set_perm_recursive "$MODPATH" 0 0 0755 0644
for s in "$MODPATH"/*.sh; do
  [ -f "$s" ] && chmod 0755 "$s"
done
[ -f "$MODPATH/tools/lkm_autopatch" ] && chmod 0755 "$MODPATH/tools/lkm_autopatch"

if [ "$HAS_MERCURY" -eq 1 ]; then
  chown -R 0:0 "$MERCURY_PREFIX" "$MODPATH/presets"
  chmod 0755 "$MERCURY_PREFIX" "$VENDOR_ETC_DIR"
  chmod 0644 "$VENDOR_ETC_DIR"/*.json "$MODPATH"/presets/*.json 2>/dev/null || true
  [ -d "$MODPATH/system" ] && chmod 0755 "$MODPATH/system" && chown 0:0 "$MODPATH/system"
  chcon u:object_r:vendor_file:s0 "$MERCURY_PREFIX" 2>/dev/null || true
  chcon u:object_r:vendor_configs_file:s0 "$VENDOR_ETC_DIR" "$VENDOR_ETC_DIR"/*.json 2>/dev/null || true
fi

ui_print "- 安装完成！请重启 1 次（KSU 越狱模式也可在 WebUI 直接点击一键热挂载或软重启）。"
