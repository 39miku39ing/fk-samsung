#!/system/bin/sh
# Shared by the guard, controller and uninstaller. Backups are data, never sourced.
GUARD_STATE="$CONF_DIR/guard.state"
PREF_DIR="$CONF_DIR/preferences"

save_record() {
  (umask 077; printf '%s\n' "$2" > "$1.tmp.$$" && mv -f "$1.tmp.$$" "$1")
}

# Only the six-field layout is understood. Report just the observable channels;
# an absent, truncated or unfamiliar readout is not evidence of recovery.
clamp_status() {
  _raw=$(cat "$1" 2>/dev/null) || { echo null; return; }
  case "$_raw" in ''|*[!0-9[:blank:]-]*) echo null; return ;; esac
  set -- $_raw
  [ "$#" -eq 6 ] || { echo null; return; }
  for _field do
    case "${_field#-}" in ''|*[!0-9]*) echo null; return ;; esac
  done
  _active=false
  for _field in "$1" "$3" "$5" "$6"; do
    [ "$_field" = -300 ] && continue
    [ "$_field" -gt -300 ] && [ "$_field" -le 900 ] || { echo null; return; }
    _active=true
  done
  echo "$_active"
}

# Existing release commands only. Never discard a failed write on a good read.
release_overrides() {
  _release_rc=0
  if [ -w "$1/batt_temp_test" ]; then
    for _reset in 'b -300' 'w -300' 'd -300' 's -300' 'r 0'; do
      echo "$_reset" > "$1/batt_temp_test" || _release_rc=1
    done
  else
    _release_rc=1
  fi
  if [ -n "$2" ] && [ -e "$1/lrp" ]; then
    if [ -w "$1/lrp" ]; then
      echo "$2" > "$1/lrp" || _release_rc=1
    else
      _release_rc=1
    fi
  fi
  if [ "$3" = 1 ] && [ -e "$1/update" ]; then
    [ -w "$1/update" ] && echo 1 > "$1/update" || _release_rc=1
  fi
  [ "$_release_rc" = 0 ] && [ "$(clamp_status "$1/batt_temp_test")" = false ]
}

guard_failed() {
  case "$(cat "$GUARD_STATE" 2>/dev/null)" in STATE=*_FAILED|STATE=*_PENDING) return 0 ;; esac
  return 1
}

record_stop() {
  _stop_state=$(cat "$GUARD_STATE" 2>/dev/null)
  case "$_stop_state" in
    STATE=TRIPPED*) _reason=TRIPPED ;;
    STATE=FAILSAFE*) _reason=FAILSAFE ;;
    *) _reason=STOP ;;
  esac
  if [ ! -e "$1/batt_temp_test" ] && [ "$_reason" = STOP ] && ! guard_failed && [ "$_stop_state" != STATE=BYPASS ] && [ "${2:-}" != failed ]; then
    save_record "$GUARD_STATE" STATE=OFF
    return
  fi
  if [ -w "$1/batt_temp_test" ] && release_overrides "$1" '' 1 && [ "${2:-}" != failed ]; then
    save_record "$GUARD_STATE" STATE=OFF
    return
  fi
  save_record "$GUARD_STATE" "STATE=${_reason}_FAILED"
  echo '守护停止或温度恢复未确认。' >&2
  return 1
}

# Cross-check list and get: `get` alone conflates a missing key and literal null.
read_preference() {
  _list=$(settings list "$1" 2>/dev/null) || return 1
  _row=$(printf '%s\n' "$_list" | awk -v k="$2=" '
    index($0,k)==1 { n++; value=substr($0,length(k)+1) }
    /^[^=]+=/ { valid++ }
    END { if (!valid || n>1) exit 1; print (n ? "value:" value : "absent") }') || return 1
  _value=$(settings get "$1" "$2" 2>/dev/null) || return 1
  case "$_row" in
    absent) [ "$_value" = null ] || return 1 ;;
    *) [ "$_row" = "value:$_value" ] || return 1 ;;
  esac
  printf '%s\n' "$_row"
}

backup_preference() {
  _file="$PREF_DIR/$1.$2"
  if [ ! -e "$_file" ]; then
    _original=$(read_preference "$1" "$2") || return 1
    # Publish a complete first snapshot without replacing a concurrent writer's.
    save_record "$_file.new.$$" "$_original" || return 1
    ln "$_file.new.$$" "$_file" 2>/dev/null || [ -f "$_file" ] || return 1
    rm -f "$_file.new.$$"
  fi
  _original=$(cat "$_file") || return 1
  case "$_original" in absent|value:*) return 0 ;; *) return 1 ;; esac
}

backup_preferences() {
  (umask 077; mkdir -p "$PREF_DIR") || return 1
  for _pref do
    if ! backup_preference "${_pref%%.*}" "${_pref#*.}"; then
      save_record "$PREF_DIR/error" "备份失败：$_pref"
      echo "偏好备份失败，已停止应用：$_pref" >&2
      return 1
    fi
  done
}

restore_preference() {
  _file="$PREF_DIR/$1.$2"
  [ -e "$_file" ] || return 0
  _original=$(cat "$_file") || return 1
  _current=$(read_preference "$1" "$2") || return 1
  if [ "$_current" != "$_original" ]; then
    case "$_original" in
      absent) settings delete "$1" "$2" >/dev/null || return 1 ;;
      value:*) settings put "$1" "$2" "${_original#value:}" >/dev/null || return 1 ;;
      *) return 1 ;;
    esac
    [ "$(read_preference "$1" "$2")" = "$_original" ] || return 1
  fi
  # Retire verified records individually, so a retry cannot undo later user edits.
  mv -f "$_file" "$_file.restored"
}

restore_preferences() {
  (umask 077; mkdir -p "$PREF_DIR") || return 1
  save_record "$PREF_DIR/error" '偏好恢复待核验' || return 1
  _failed=''
  for _pref in global.restricted_device_performance system.super_fast_charging system.adaptive_fast_charging; do
    restore_preference "${_pref%%.*}" "${_pref#*.}" || _failed="$_failed $_pref"
  done
  if [ -n "$_failed" ]; then
    save_record "$PREF_DIR/error" "恢复未确认：$_failed"
    echo "恢复未确认，保留备份：$_failed" >&2
    return 1
  fi
  rm -f "$PREF_DIR/error"
}
