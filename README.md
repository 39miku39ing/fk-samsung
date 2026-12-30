<div align="center">

# fk-samsung · 三星 One UI 通用温控解除 & 满血快充 (WebUI)

**简体中文** | [English](README_EN.md) | [日本語](README_JA.md) | [한국어](README_KO.md)

[![Release](https://img.shields.io/github/v/release/39miku39ing/fk-samsung?style=flat-square)](https://github.com/39miku39ing/fk-samsung/releases)
[![License: GPL-3.0](https://img.shields.io/github/license/39miku39ing/fk-samsung?style=flat-square)](LICENSE)
[![Platform](https://img.shields.io/badge/Platform-Samsung%20One%20UI%20(Root)-1428A0?style=flat-square)](#兼容性说明)
[![CI](https://img.shields.io/github/actions/workflow/status/39miku39ing/fk-samsung/build.yml?style=flat-square&label=Build)](https://github.com/39miku39ing/fk-samsung/actions)

</div>

> **作者：@爱丽数码**  
> A universal Magisk / KernelSU / APatch / NoMount module for Samsung Galaxy One UI devices (Snapdragon & Exynos), providing dynamic Mercury thermal offset, hardware-thermistor-guarded fast charging, cross-kernel LKM auto-adaptation (`lkm_autopatch`), high touch sampling rate (TSP), and a real-time WebUI.

---

## 核心特性

1. **本机专属 Mercury 温控动态偏移（支持 v1 / v2）**
   - 安装时自动备份本机原厂 `/vendor/etc/mercury*.json`，通过 `patch_mercury.awk` 动态生成 **Plan B（`-8°C` 均衡）** 与 **Plan C（`-14°C` 满血）** 预设，无需硬编码机型配置。
   - 支持 WebUI 免重启热切换与一键还原原厂。
2. **跨内核底层快充 LKM 自动适配引擎（`lkm_autopatch`）**
   - 完整开源 Go + ARM64 汇编模板引擎（位于 [`lkm_autopatch/`](lkm_autopatch/)）。
   - 除内置多款旗舰机型预置 `.ko` 外，刷入或系统 OTA 后若当前内核不在预置列表中，会自动扫描 `/vendor_dlkm/lib/modules` 下的原厂 `sec-battery.ko` 及设备树对应无线充驱动，毫秒级解析结构偏移、校验 `vermagic` / KCFI / `MODVERSIONS` 并生成当前内核专属 `.ko`：
     - **有线 PPS DC 阶梯解锁 (`dc_step_unlock.ko`)**：解除有线快充阶梯降流限制（支持 25W/45W/60W 机型及折叠屏双电芯，卸载模块自动还原原厂参数）；
     - **Qi2 MPP 无线解锁 (`qi2_mpp_unlock.ko`)**：仅在设备树存在 `mpp_disable` 时按实际芯片自动解锁，并支持磁吸状态模拟。
   - 多重安全门禁：遇到结构变更、校验不通过或非 GKI 老内核时自动安全跳过，绝不盲写、绝不卡开机。
3. **真实电池热敏硬红线安全守护**
   - 安装时自动解析设备树（Device Tree）ADC 热敏曲线并匹配 IIO 真实电池温度节点（[`sensor_probe.sh`](module/sensor_probe.sh)）。
   - 守护进程 [`charging_guard.sh`](module/charging_guard.sh) 实时监控真实电芯温度，默认 `46.0°C`（可在 WebUI 自定义）硬红线自动熔断释放所有温度钳制，并通过 [`recovery.sh`](module/recovery.sh) 逐项回读核验恢复状态。
4. **One UI 通用开关与触控高采样率（TSP）**
   - 支持 SDHMS/SSRM 绕过、SIOP 档位锁定 100%、GOS 禁用/还原、轻度性能模式控制、超快充偏好管理（修改前原子备份原值，切原厂/卸载自动校验回滚）。
   - 集成强制触控高采样率（TSP）原生广播及息屏→亮屏零开销脉冲保活。
5. **内置可视化 WebUI**
   - 支持 KernelSU / APatch / WebUI X 直接打开，实时显示电池真实温度、充电功率、SIOP 档位、LKM 状态、TSP 状态与保护核验结果，支持一键导出诊断日志。

---

## 兼容性说明

- **Root 框架**：Magisk / KernelSU（含 late-load / 越狱模式）/ APatch / NoMount 均兼容。
- **预置 `.ko` 及实测机型**：
  - Galaxy S26 Ultra（One UI 8.5 / 9.0 · Linux 6.12，含 60W 有线 DC + Qi2）
  - Galaxy S25 Ultra / S25 Edge（One UI 8.5 / 9.0 · Linux 6.6，含 45W/25W 有线 DC + Qi2）
  - Galaxy S24 Ultra（One UI 8.5 · Linux 6.1）
  - Galaxy S23 Ultra（One UI 6.1 · Linux 5.15）
  - Galaxy Z Fold6 / Z Fold 新机（Linux 6.1 / 6.12，含折叠屏双电芯）
  - Galaxy S20 骁龙 865（Linux 4.19 移植 One UI 8.0：Mercury + SDHMS + IIO 热敏生效，非 GKI 内核自动跳过 `.ko`）
- **自动适配覆盖范围**：
  - 绝大多数搭载 GKI 内核（Linux 5.15 / 6.1 / 6.6 / 6.12+）的三星 Galaxy 骁龙 / 猎户座机型（S22~S26、Z Fold/Flip、Tab S 系列等）可通过内置 `lkm_autopatch` 自动生成当前内核 `.ko`。
  - Linux 4.19 / 5.4 等非 GKI 一体化老内核机型自动安全跳过 `.ko`，保留 Mercury + SDHMS + GOS + SIOP + TSP 全部用户态功能。

> 三星不同地区版本、运营商定制固件及第三方魔改内核差异较大，未在上表列出的组合无法保证 100% 全功能生效；如遇自动适配跳过或异常，请在 WebUI 点击「导出诊断」提交 Issue 反馈。

---

## 安装与使用

1. 前往 [Releases](https://github.com/39miku39ing/fk-samsung/releases) 下载最新的 `fk-samsung-v*.zip`。
2. 刷入前请先停用或卸载其他会修改 `mercury.json`、温控表或充电控制的同类模块，避免规则冲突。
3. 在 Magisk / KernelSU / APatch 中刷入模块并重启手机（KernelSU late-load 模式可在 WebUI 直接热挂载）。
4. 在 Root 管理器中点击模块 **WebUI**（或执行 `action.sh`）切换 **Plan C / Plan B / 原厂模式** 及微调各项开关。
5. 如需恢复原厂，可在 WebUI 直接切换至「原厂模式」，或在管理器中卸载模块并重启，系统将自动校验恢复备份的偏好与温控文件。

---

## 仓库结构

```text
fk-samsung/
├── module/                   # Magisk / KernelSU / APatch 模块主体
│   ├── META-INF/             # 刷机脚本入口
│   ├── ko/                   # 预置旗舰机型内核 .ko 及对应 .S 汇编源码
│   ├── tools/
│   │   └── patch_mercury.awk # Mercury v1/v2 动态温控偏移脚本
│   ├── webroot/              # KernelSU / Magisk WebUI 前端
│   ├── module.prop           # 模块元数据与 updateJson
│   ├── customize.sh          # 安装期自动备份、探测与跨内核 LKM 适配
│   ├── ctl.sh                # 模式热切换、状态遥测与诊断导出主控
│   ├── charging_guard.sh     # 真实电池热敏硬红线守护与 TSP 亮屏保活
│   ├── recovery.sh           # 共享恢复核验与系统偏好安全回滚库
│   ├── sensor_probe.sh       # 设备树 ADC 热敏曲线与 IIO 节点自动探测
│   ├── service.sh / action.sh / post-fs-data.sh / uninstall.sh
├── lkm_autopatch/            # 跨内核 LKM 自动适配引擎（Go + ARM64 汇编模板 + 单测）
├── scripts/
│   └── build.sh              # 一键测试、交叉编译 arm64 二进制并打包刷机 zip
├── .github/workflows/
│   └── build.yml             # CI 自动测试与 Tag 自动发布 Release
├── update.json               # Root 管理器在线更新清单
├── CHANGELOG.md
└── LICENSE                   # GNU GPL v3.0
```

---

## 从源码构建

环境要求：Go `1.22+`、`zip`、`sh`（可选 `node` 用于检查 WebUI JS 语法）。

```bash
# 运行全部单测、语法校验、交叉编译 linux/arm64 lkm_autopatch 并打包刷机 zip
./scripts/build.sh
```

构建完成后将在 `dist/` 生成 `fk-samsung-<version>.zip` 及其 `.sha256` 校验文件。如需单独运行跨内核引擎单元测试：

```bash
cd lkm_autopatch && go test -v ./...
```

---

## 免责声明与安全提示

- 本项目仅供技术研究与个人设备调优学习，使用前请充分了解解除温控与高功率快充可能带来的发热、功耗增加及电池寿命加速衰减风险。
- 建议高负载游戏或满血快充时配合散热背夹，或根据体感在 WebUI 切换至 **Plan B** / 下调安全硬红线温度。
- 使用本模块所产生的一切设备损坏、数据丢失或保修失效风险由使用者自行承担。

## 开源协议

本项目基于 [GNU General Public License v3.0](LICENSE) 协议开源。
