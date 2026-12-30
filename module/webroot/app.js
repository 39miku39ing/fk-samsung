(() => {
  const CTL = "/data/adb/modules/fk-samsung/ctl.sh";
  let isBusy = false;
  let pendingRead = null;
  let cbCounter = 0;
  let dcKverMatched = false;
  let qi2KverMatched = false;
  let hasBattTempTest = false;
  let hasMagCover = false;
  let hasTsp = false;
  let sensorMode = "NONE";
  let isLateLoad = false;
  let stockMode = false;

  function toast(msg) {
    try {
      if (typeof ksu !== "undefined" && typeof ksu.toast === "function") {
        ksu.toast(String(msg));
      }
    } catch (_) {}
  }

  function execKsu(cmd) {
    return new Promise((resolve, reject) => {
      if (typeof ksu === "undefined" || typeof ksu.exec !== "function") {
        reject(new Error("KernelSU JS API 不可用"));
        return;
      }
      const cbName = "__univ_cb_" + Date.now() + "_" + (++cbCounter);
      const timer = setTimeout(() => {
        delete window[cbName];
        reject(new Error("执行超时"));
      }, 15000);

      window[cbName] = (errno, stdout, stderr) => {
        clearTimeout(timer);
        delete window[cbName];
        if (Number(errno) !== 0) {
          reject(new Error((stderr || stdout || ("exit " + errno)).trim()));
        } else {
          resolve(String(stdout || ""));
        }
      };

      try {
        ksu.exec(cmd, "{}", cbName);
      } catch (err) {
        clearTimeout(timer);
        delete window[cbName];
        reject(err);
      }
    });
  }

  async function runCtl(args) {
    const out = await execKsu(`sh ${CTL} ${args}`);
    const trimmed = out.trim();
    const start = trimmed.indexOf("{");
    if (start >= 0) return JSON.parse(trimmed.slice(start));
    throw new Error("未收到有效状态");
  }

  function fmtDeci(v) {
    const n = Number(v);
    if (!Number.isFinite(n) || n <= -900) return "--";
    return (n / 10).toFixed(1);
  }

  function fmtFreq(khz) {
    const n = Number(khz);
    if (!Number.isFinite(n) || n <= 0) return "--";
    return (n / 1000000).toFixed(2) + "G";
  }

  function setBusy(busy) {
    isBusy = busy;
    if (busy) pendingRead = null; // 写入前发出的状态请求不再有效
    document.querySelectorAll(".mode-card, .toggle input, #rngHardLimit, #btnReapply, #btnReboot, #btnExportDiag").forEach((el) => {
      if (stockMode && el.tagName === "INPUT") el.disabled = true;
      else if (el.id === "swQi2Unlock" && !qi2KverMatched) el.disabled = true;
      else if (el.id === "swDcStepUnlock" && !dcKverMatched) el.disabled = true;
      else if (el.id === "swQi2MagCover" && !hasMagCover) el.disabled = true;
      else if (el.id === "swTouchSampling" && !hasTsp) el.disabled = true;
      else if ((el.id === "swChargingGuard" || el.id === "rngHardLimit") && (!hasBattTempTest || sensorMode === "NONE")) el.disabled = true;
      else el.disabled = busy;
    });
    const refBtn = document.getElementById("btnRefresh");
    if (refBtn) refBtn.classList.toggle("spinning", busy);
  }

  function renderCapPill(id, text, cls) {
    const el = document.getElementById(id);
    if (!el) return;
    el.textContent = text;
    el.className = "badge-mini " + (cls || "");
  }

  function renderStatus(s) {
    if (!s || !s.mode) throw new Error("状态未知");
    stockMode = s.mode === "STOCK";

    const oneuiTxt = s.oneui ? `One UI ${s.oneui}` : `Android ${s.android_ver || "--"}`;
    const mountTxt = (s.mount_backend === "nomount") ? "NoMount" : ((s.mount_backend === "bind_mount") ? "Bind Mount" : "Magic Mount");
    document.getElementById("deviceSubtitle").textContent =
      `${s.model || "Galaxy"} (${s.device || "--"}) · ${oneuiTxt} · ${mountTxt}`;

    const badge = document.getElementById("modeBadge");
    if (s.mode === "C") { badge.textContent = "Plan C · 极限"; badge.className = "badge badge-c"; }
    else if (s.mode === "B") { badge.textContent = "Plan B · 温和"; badge.className = "badge badge-b"; }
    else { badge.textContent = "原厂 Stock"; badge.className = "badge badge-stock"; }

    document.querySelectorAll(".mode-card").forEach((card) => {
      card.classList.toggle("active", card.getAttribute("data-mode") === s.mode);
    });

    hasBattTempTest = Boolean(s.has_batt_temp_test);
    hasMagCover = Boolean(s.has_mag_cover);
    hasTsp = Boolean(s.has_tsp);
    sensorMode = s.sensor_mode || "NONE";
    qi2KverMatched = Boolean(s.qi2_kver_match);
    dcKverMatched = Boolean(s.dc_kver_match);
    isLateLoad = Boolean(s.ksu_late_load);

    // Capability strip
    renderCapPill("capMercury", s.has_mercury ? "Mercury: 已动态生成" : "Mercury: 本机无此文件", s.has_mercury ? "ok" : "");
    if (sensorMode === "IIO_DT") {
      renderCapPill("capSensor", `温度探测: DT+IIO (${s.sensor_points}点)`, "ok");
    } else if (sensorMode === "SPLIT_WPC") {
      renderCapPill("capSensor", "温度探测: 独立WPC通道", "warn");
    } else {
      renderCapPill("capSensor", "温度探测: 未支持伪装", "");
    }
    renderCapPill("capDcStep", dcKverMatched ? "DC阶梯插件: 已匹配" : "DC阶梯插件: 无对应内核", dcKverMatched ? "ok" : "");
    renderCapPill("capQi2", qi2KverMatched ? "Qi2插件: 已匹配" : (hasMagCover ? "Qi2: 仅磁吸模拟 (无LKM)" : "Qi2: 无"), qi2KverMatched ? "ok" : (hasMagCover ? "warn" : ""));

    const banner = document.getElementById("nomountBanner");
    banner.classList.toggle("hidden", !s.has_mercury || Boolean(s.nomount_active) || s.mode === "STOCK");
    document.getElementById("btnReboot").textContent = isLateLoad ? "软重启 (保持越狱)" : "重启设备";
    document.getElementById("btnBannerReboot").textContent = "立即热挂载";

    // Mode descriptions
    if (!s.has_mercury) {
      document.getElementById("descModeC").innerHTML = "启用 <code>ssrm.disable</code> 绕过 SDHMS 温控，禁用 GOS，开启满血快充守护（本机无 mercury.json，自动跳过）。";
      document.getElementById("descModeB").innerHTML = "保留 SDHMS 与系统过热关机保护，温和解锁快充与基础性能限制。";
    }

    // Guard pill & descriptions
    const pill = document.getElementById("guardPill");
    const gs = s.guard_state || "UNKNOWN";
    const alarm = gs.startsWith("TRIPPED") ? "温度告警，已触发保护" :
      gs.startsWith("FAILSAFE") ? "读数异常，已触发保护" : "";
    const failed = /_(FAILED|PENDING)$/.test(gs);
    const released = gs.endsWith("_RELEASED") && s.clamped === false;
    const warnings = [];
    if (failed || (alarm && !released) || (stockMode && (s.guard_running || s.clamped === true))) {
      warnings.push("守护停止或温度恢复未确认，请选择原厂模式重试。");
    } else if (stockMode && (s.clamped !== false || gs === "UNKNOWN")) {
      warnings.push("守护或温度回读未知，无法确认恢复。");
    }
    if (s.preference_error) warnings.push(s.preference_error + "。请在原厂模式重试。");
    if (s.legacy_preferences) warnings.push("旧版修改前的性能和充电偏好未知，请人工核对。");
    const warning = document.getElementById("recoveryWarning");
    warning.textContent = warnings.join(" ");
    warning.classList.toggle("hidden", !warnings.length);
    if (stockMode && warnings.length) badge.textContent = "原厂 · 待核对";
    if (alarm || failed) {
      const result = gs.endsWith("_FAILED") ? "恢复或核验失败" : released ? "可读通道已恢复" : "恢复未确认";
      pill.textContent = `${alarm || "停止守护"} · ${result}`;
      pill.className = "badge-mini danger";
    }
    else if (gs === "BYPASS" && s.guard_running && s.clamped === true) { pill.textContent = "守护: 温度干预中"; pill.className = "badge-mini warn"; }
    else if (gs === "NO_SENSOR") { pill.textContent = "守护: 仅SIOP锁定(无副热敏)"; pill.className = "badge-mini warn"; }
    else if (gs === "IDLE" || gs === "SIOP_ONLY") { pill.textContent = s.guard_running ? "守护: 待命监控中" : "守护: 未运行"; pill.className = s.guard_running ? "badge-mini warn" : "badge-mini"; }
    else if (gs === "OFF" && !s.guard_running) { pill.textContent = "守护: 未运行"; pill.className = "badge-mini"; }
    else { pill.textContent = "守护: 状态未知"; pill.className = "badge-mini warn"; }

    const descCg = document.getElementById("descChargingGuard");
    if (sensorMode === "IIO_DT") {
      descCg.textContent = `已自动匹配本机设备树 ${s.sensor_points} 点 ADC 表 + IIO 硬件热敏，实时监控真实温度，31°C / IC 38°C / 直充 40°C / LRP 33.5°C 起同步解锁 b/w/d/r/s 五通道至 29.0°C，彻底绕过 45W/60W 亮屏与 LRP 限流。`;
    } else if (sensorMode === "SPLIT_WPC") {
      descCg.textContent = "未匹配 IIO+DT 节点，已自动切换至「有线同步解锁 b/d/r/s 至 29.0°C、无线 WPC 保真监控」安全模式。";
    } else {
      descCg.textContent = "当前机型缺少独立第二热敏或 batt_temp_test 节点，为防盲目伪装已自动禁用温度墙伪装（SIOP=100% 仍有效）。";
    }

    document.getElementById("valRealBatt").textContent = fmtDeci(s.real_batt_temp) + " °C";
    const clampText = s.clamped === true ? "检测到温度干预" : s.clamped !== false ? "回读未知" :
      failed ? "恢复未确认" : "可读通道未见干预";
    document.getElementById("subBattClamp").textContent = `上报: ${fmtDeci(s.reported_batt_temp)}°C (${clampText})`;
    document.getElementById("valChgUsb").textContent = `${fmtDeci(s.chg_temp)} / ${fmtDeci(s.usb_temp)} °C`;
    document.getElementById("valLrpSiop").textContent = `${fmtDeci(s.lrp_temp)} °C / ${s.siop_level}%`;
    document.getElementById("subNomount").textContent = s.has_mercury ? `Mercury: ${s.nomount_active ? "已挂载" : "待重启"}` : "Mercury: 未启用";

    const powerW = Math.abs((Number(s.voltage_uv) / 1e6) * (Number(s.current_ua) / 1e6));
    const currMa = Math.round(Number(s.current_ua) / 1000);
    document.getElementById("valPower").textContent = Number.isFinite(powerW) ? `${powerW.toFixed(1)} W` : "-- W";
    document.getElementById("subChargeDetail").textContent = `${currMa}mA · ${s.capacity}% · ${s.batt_status || "--"}`;

    document.getElementById("valSdhms").textContent = s.ssrm_disabled ? "已绕过 (ssrm.disable)" : "运行中 (受控)";
    document.getElementById("subSdhmsPid").textContent = `PID: ${s.sdhms_pid || "--"} · GOS: ${s.gos_disabled ? "禁用" : "启用"}`;

    const gpuStr = s.gpu_max_clock > 0 ? `${s.gpu_max_clock}M` : "--";
    document.getElementById("valClocks").textContent = `${fmtFreq(s.cpu_big_limit)} / ${gpuStr}`;
    const light = String(s.light_mode_raw || "");
    document.getElementById("subLightMode").textContent = `轻度模式: ${light.startsWith("1") ? "开启(受限)" : light.startsWith("0") ? "关闭(标准)" : "未知"}`;

    // Toggles
    const swCg = document.getElementById("swChargingGuard");
    swCg.checked = !alarm && !failed && Number(s.charging_guard) === 1 && hasBattTempTest && sensorMode !== "NONE";
    swCg.disabled = !hasBattTempTest || sensorMode === "NONE";

    const rng = document.getElementById("rngHardLimit");
    rng.disabled = !hasBattTempTest || sensorMode === "NONE";
    if (document.activeElement !== rng) {
      rng.value = String(s.batt_hard_limit || 460);
      document.getElementById("hardLimitVal").textContent = `${fmtDeci(rng.value)} °C`;
    }

    document.getElementById("swSiopLock").checked = Number(s.siop_lock) === 1;
    document.getElementById("swDisableGos").checked = Number(s.disable_gos) === 1;
    document.getElementById("swDisableLight").checked = stockMode ? light.startsWith("0") : Number(s.disable_light_mode) === 1;
    document.getElementById("swSuperFast").checked = stockMode ? s.super_fast_raw === "1" : Number(s.super_fast_chg) === 1;
    document.getElementById("swDisableBtcon").checked = Number(s.disable_btcon) === 1;

    const swTsp = document.getElementById("swTouchSampling");
    const descTsp = document.getElementById("descTouchSampling");
    if (swTsp) {
      swTsp.checked = Number(s.high_touch_sampling) === 1 && hasTsp;
      swTsp.disabled = !hasTsp;
    }
    if (descTsp) {
      if (!hasTsp) {
        descTsp.textContent = "本机未检测到 /sys/class/sec/tsp/cmd_list 节点，已自动禁用。";
      } else {
        const capsTxt = s.tsp_caps ? `支持 ${s.tsp_caps}` : "原生 HAL";
        const gameTxt = Number(s.tsp_game_live) === 1 ? "GAME:1" : (Number(s.tsp_game_live) === 0 ? "GAME:0" : "待机");
        if (Number(s.high_touch_sampling) === 1) {
          descTsp.textContent = Number(s.tsp_ta_live) === 1
            ? `已开启 (${gameTxt} · ${capsTxt})。当前充电抗噪模式 (TA:1) 受触控固件限制，拔线后自动恢复满血采样率，亮屏自动脉冲保活。`
            : `已生效 (${gameTxt} · ${capsTxt})。通过原生 HAL 通道保活，亮屏自动脉冲重开（不依赖 SDHMS/GOS/LSPosed）。`;
        } else {
          descTsp.textContent = `已关闭 (${gameTxt} · ${capsTxt})，当前使用系统默认触控采样策略。`;
        }
      }
    }

    const swDc = document.getElementById("swDcStepUnlock");
    swDc.checked = Number(s.dc_step_unlock) === 1 && dcKverMatched;
    swDc.disabled = !dcKverMatched;
    document.getElementById("descDcStep").innerHTML = dcKverMatched
      ? `已加载本机内核扩展 (模块: ${s.dc_step_ko_loaded ? "已加载" : "未加载"}${s.direct_charging_chg_status ? " · " + s.direct_charging_chg_status : ""})。`
      : `当前内核 (<code>${s.kver || "--"}</code>) 暂无匹配 <code>dc_step_unlock.ko</code>，已安全禁用以保稳定。`;

    const swQi2 = document.getElementById("swQi2Unlock");
    swQi2.checked = Number(s.qi2_mpp_unlock) === 1 && qi2KverMatched;
    swQi2.disabled = !qi2KverMatched;

    const swMc = document.getElementById("swQi2MagCover");
    swMc.checked = Number(s.qi2_mag_cover) === 1 && hasMagCover;
    swMc.disabled = !hasMagCover;
    if (!hasMagCover) {
      document.getElementById("descMagCover").textContent = "本机无 /sys/class/power_supply/battery/mag_cover 节点，已自动隐藏模拟。";
    }
    document.getElementById("qi2KverWarn").classList.toggle("hidden", qi2KverMatched);

    const opMap = { 0: "待机/未连接", 1: "BPP (5W)", 2: "PPDE (三星快充)", 3: "Qi1 EPP", 4: "Qi2 MPP" };
    const opMode = Number(s.wpc_op_mode || 0);
    const opName = opMap[opMode] || ("模式 " + opMode);
    const qi2Pill = document.getElementById("qi2Pill");
    if (!qi2KverMatched && !hasMagCover) { qi2Pill.textContent = "当前机型无支持节点"; qi2Pill.className = "badge-mini"; }
    else if (Number(s.wireless_online) === 1 && opMode === 4) { qi2Pill.textContent = "Qi2 MPP 激活"; qi2Pill.className = "badge-mini ok"; }
    else if (s.qi2_ko_loaded) { qi2Pill.textContent = "已解锁 · 待无线充"; qi2Pill.className = "badge-mini ok"; }
    else if (Number(s.mag_cover_live) === 1) { qi2Pill.textContent = "仅磁吸模拟 · 未解MPP"; qi2Pill.className = "badge-mini warn"; }
    else { qi2Pill.textContent = "已关闭"; qi2Pill.className = "badge-mini"; }

    document.getElementById("valQi2Proto").textContent = `${opName} · ${s.wc_op_freq || 0} kHz`;
    document.getElementById("subQi2Auth").textContent = `Qi版本: ${s.wpc_qi_ver || 0} · 认证: ${s.wpc_auth_mode || 0}`;
    document.getElementById("valQi2Volt").textContent = `${(Number(s.wc_vout || 0) / 1000).toFixed(1)} / ${(Number(s.wc_vrect || 0) / 1000).toFixed(1)} V`;
    document.getElementById("subQi2Lock").textContent = `LKM: ${s.qi2_ko_loaded ? "已加载" : "未加载"} · mag_cover: ${Number(s.mag_cover_live) === 1 ? "ON" : "OFF"}`;

    const now = new Date();
    document.getElementById("lastUpdateText").textContent =
      `更新于 ${String(now.getHours()).padStart(2, "0")}:${String(now.getMinutes()).padStart(2, "0")}:${String(now.getSeconds()).padStart(2, "0")}`;
    if (!isBusy) setBusy(false);
    return warnings.join(" ");
  }

  async function refreshStatus(silent = false, force = false) {
    if ((isBusy || pendingRead) && !force) return;
    const request = {};
    pendingRead = request;
    try {
      const s = await runCtl("status");
      if (pendingRead === request) renderStatus(s);
    } catch (e) {
      if (pendingRead === request) {
        renderCapPill("guardPill", "守护: 读取失败，状态未知", "danger");
        document.getElementById("subBattClamp").textContent = "温度回读未知";
        if (!silent) toast("读取状态失败: " + e.message);
      }
    } finally {
      if (pendingRead === request) pendingRead = null;
    }
  }

  async function switchMode(targetMode) {
    if (isBusy) return;
    setBusy(true);
    try {
      const warning = renderStatus(await runCtl(`mode ${targetMode}`));
      toast(warning || `已热切换至 ${targetMode === "STOCK" ? "原厂模式" : "Plan " + targetMode}`);
    } catch (e) { toast("切换未确认: " + e.message); await refreshStatus(false, true); }
    finally { setBusy(false); }
  }

  async function setOption(key, val, okMsg) {
    if (isBusy) return;
    setBusy(true);
    try {
      const warning = renderStatus(await runCtl(`set ${key} ${val}`));
      if (warning || okMsg) toast(warning || okMsg);
    } catch (e) { toast("设置失败: " + e.message); await refreshStatus(false, true); }
    finally { setBusy(false); }
  }

  function openRebootModal() {
    document.getElementById("modalTitle").textContent = isLateLoad ? "确认执行软重启？" : "确认重启设备？";
    document.getElementById("modalDesc").textContent = isLateLoad
      ? "检测到 KernelSU 越狱 (late-load) 模式，将执行 ksud soft-reboot 保持 Root 并刷新挂载。"
      : "重启前将尝试停止守护并核验温度回读。";
    document.getElementById("btnModalConfirm").textContent = isLateLoad ? "确定软重启" : "确定重启";
    document.getElementById("confirmModal").classList.remove("hidden");
  }

  function bindEvents() {
    document.getElementById("btnRefresh").addEventListener("click", () => refreshStatus(false));
    document.querySelectorAll(".mode-card").forEach((card) => {
      card.addEventListener("click", () => {
        const m = card.getAttribute("data-mode");
        if (m) switchMode(m);
      });
    });
    document.querySelectorAll(".toggle input[data-key]").forEach((input) => {
      input.addEventListener("change", () => setOption(input.getAttribute("data-key"), input.checked ? 1 : 0, "已保存并应用"));
    });
    const rng = document.getElementById("rngHardLimit");
    rng.addEventListener("input", () => { document.getElementById("hardLimitVal").textContent = `${fmtDeci(rng.value)} °C`; });
    rng.addEventListener("change", () => setOption("BATT_HARD_LIMIT", rng.value, `红线已设为 ${fmtDeci(rng.value)} °C`));

    document.getElementById("btnExportDiag").addEventListener("click", async () => {
      try {
        const res = await runCtl("export_diag");
        toast("已导出诊断文件: " + (res.path || "/sdcard/Download/"));
      } catch (e) { toast("导出失败: " + e.message); }
    });

    document.getElementById("btnReapply").addEventListener("click", async () => {
      if (isBusy) return;
      setBusy(true);
      try { toast(renderStatus(await runCtl("apply hot")) || "已重新应用当前策略"); }
      catch (e) { toast("应用失败: " + e.message); await refreshStatus(false, true); }
      finally { setBusy(false); }
    });

    document.getElementById("btnReboot").addEventListener("click", openRebootModal);
    document.getElementById("btnBannerReboot").addEventListener("click", async () => {
      if (isBusy) return;
      setBusy(true);
      try {
        const s = await runCtl("apply hot");
        renderStatus(s);
        if (s && s.nomount_active) {
          toast("已热挂载 Mercury 偏移并重启温控栈");
        } else {
          openRebootModal();
        }
      } catch (e) {
        toast("热挂载失败: " + e.message);
        openRebootModal();
      } finally {
        setBusy(false);
      }
    });
    document.getElementById("btnModalCancel").addEventListener("click", () => document.getElementById("confirmModal").classList.add("hidden"));
    document.getElementById("btnModalConfirm").addEventListener("click", async () => {
      document.getElementById("confirmModal").classList.add("hidden");
      setBusy(true);
      try { await execKsu(`sh ${CTL} ${isLateLoad ? "soft_reboot" : "hard_reboot"}`); }
      catch (e) { toast("重启指令异常: " + e.message); setBusy(false); }
    });
  }

  document.addEventListener("DOMContentLoaded", () => {
    bindEvents();
    refreshStatus(true);
    setInterval(() => { if (!document.hidden && !isBusy) refreshStatus(true); }, 2500);
  });
})();
