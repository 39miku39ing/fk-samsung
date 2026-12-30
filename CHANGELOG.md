# 更新日志 (Changelog)

## v1.2.4 (2026-12-30)

- **保护与恢复状态分层核验**：新增 `recovery.sh` 共享恢复核验层；电池读数异常或高温保护触发后立即停止守护，并将“触发保护”“已确认恢复”“恢复失败/待核验”分层展示，避免回读失败时误报原厂直通。
- **系统偏好安全备份与共享回滚**：首次修改 `restricted_device_performance`、`super_fast_charging`、`adaptive_fast_charging` 前原子保存原值及键存在性；切回原厂模式与模块卸载共用恢复核验流程，失败或延迟等待启动时保留备份记录且不误报成功。
- **开源工程化整理**：整合 `lkm_autopatch` Go 源码与 ARM64 汇编模板至同一仓库，新增一键可复现构建脚本 `scripts/build.sh`、GitHub Actions CI 与模块在线更新清单 `update.json`。

## v1.2.3 (2026-12-24)

- **稳定性与安全修复**：
  - `uninstall.sh` 终止守护进程前严格校验数字 PID 与 `/proc/$PID/cmdline`，并将 GOS 恢复与 TSP 重置延迟至系统 `sys.boot_completed=1` 后执行；
  - 修复 `IIO_DT` 模式下传感器临时读取失败引发的周期性保护振荡；
  - 全面修复无末尾换行 sysfs 节点在 POSIX/mksh 下 `read -r` 返回非零导致的误清零问题；
  - 修复 `ctl.sh` GPU 频率单位换算（Hz/kHz/MHz）、跨 mount namespace 挂载状态检测、单实例原子锁与 JSON 数值转义；
  - `tools/patch_mercury.awk` 支持科学计数法浮点数及紧凑单行 JSON 格式；
  - `customize.sh` 仅在成功生成或确认处于完整 Android 环境时写入 `.tried` 标记，避免 Recovery 环境下永久锁死自动适配。
- **`lkm_autopatch` 内核安全加固**：
  - `pdataOff` 与 `OffDCStepChg` 分析排除 `SP` 寄存器并止步于 `BL`/分支边界、投票择优；
  - 兼容 Linux 6.12+ 扩展 `modversions`，清空版本节区时同步清除 `SHF_ALLOC` 标志；
  - `tpl_qi2_kcfi.S` 卸载时完整恢复原始 `mpp_disable` 值。

## v1.2.2 (2026-12-21)

- **集成强制触控高采样率（TSP）**：支持所有模式默认开启及 WebUI 独立热切换，走原生 `com.samsung.android.game.gos.action.TSP` 广播；
- **零开销亮屏脉冲保活**：`charging_guard.sh` 在息屏→亮屏跃迁时自动触发 `0 → 0.35s → 1` 脉冲，避免与第三方模块冲突；
- **遥测增强**：WebUI 与诊断导出补齐 `high_touch_sampling`、`tsp_caps`、`tsp_game_live`、`tsp_ta_live` 状态。

## v1.2.1 (2026-12-14)

- **内置跨内核 LKM 自动适配引擎 (`lkm_autopatch`)**：无需针对每个小版本内核手动编译，安装或 OTA 后自动解析本机 `sec-battery.ko` 与设备树对应无线充驱动，毫秒级生成适配当前内核的 `dc_step_unlock.ko` / `qi2_mpp_unlock.ko`，遇到结构变化或非 GKI 内核自动安全跳过。
- **Mercury v1/v2 双格式兼容**：修复 S20 等早期 One UI Mercury v1 与 S25 系列 Mercury v2 同时兼容问题，并增强高通老平台 VADC 热敏识别。

## v1.0.x ~ v1.2.0 (2026-11-25 ~ 2026-12-13)

- 从 Galaxy S25 Edge 专用温控解除与快充解锁模块演进为三星 One UI 全系通用模块 `fk-samsung`；
- 实现安装时动态备份并偏移本机 `mercury*.json`（Plan B `-8°C` / Plan C `-14°C` / 原厂）、设备树 ADC 热敏曲线解析与 46°C 硬红线守护、KernelSU/Magisk WebUI 控制台、预置多款三星旗舰内核 `.ko` 模块。
