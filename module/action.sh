#!/system/bin/sh
MODDIR="${0%/*}"

echo "=== fk-samsung 当前运行状态 (by @爱丽数码) ==="
sh "$MODDIR/ctl.sh" status_text
echo "- 提示: 点击模块旁的【<> WebUI】按钮可切换 Plan C / Plan B / 原厂模式、调整安全红线与导出诊断信息。"
