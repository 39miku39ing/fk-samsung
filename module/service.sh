#!/system/bin/sh
MODDIR="${0%/*}"
i=0
while [ "$(getprop sys.boot_completed)" != "1" ] && [ "$i" -lt 90 ]; do
  sleep 1
  i=$((i + 1))
done
sleep 3
sh "$MODDIR/ctl.sh" apply boot >/dev/null 2>&1
