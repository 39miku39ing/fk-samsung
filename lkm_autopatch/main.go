package main

import (
	"embed"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"sort"
	"strings"
)

//go:embed templates/*.ko
var tplFS embed.FS

func writeAtomic(dst string, data []byte) error {
	if err := os.MkdirAll(filepath.Dir(dst), 0755); err != nil {
		return err
	}
	tmp := dst + ".tmp"
	if err := os.WriteFile(tmp, data, 0644); err != nil {
		return err
	}
	return os.Rename(tmp, dst)
}

func runDC(inPath, outPath, expectedKver string) error {
	raw, err := os.ReadFile(inPath)
	if err != nil {
		return err
	}
	ef, err := ParseELF(raw)
	if err != nil {
		return err
	}
	meta, err := ExtractKernelMeta(ef)
	if err != nil {
		return err
	}
	if expectedKver != "" && !strings.HasPrefix(meta.Vermagic, expectedKver+" ") {
		return fmt.Errorf("vermagic %q does not match running kernel %q", meta.Vermagic, expectedKver)
	}
	cfg, err := ExtractDCOffsets(ef)
	if err != nil {
		return err
	}

	tplName := "templates/tpl_dc_kcfi.ko"
	if meta.Is515CFI {
		tplName = "templates/tpl_dc_515.ko"
	}
	tplRaw, err := tplFS.ReadFile(tplName)
	if err != nil {
		return err
	}

	desc := "Auto-adapted One UI Wired PPS DC Step Charging Live Unlock"
	outBytes, err := PatchTemplate(tplRaw, "dc_step_unlock", desc, "dc_cfg", cfg.Bytes(), meta)
	if err != nil {
		return err
	}
	if err := writeAtomic(outPath, outBytes); err != nil {
		return err
	}
	fmt.Printf("dc ok: cable=0x%x step=0x%x dc_step=0x%x age=0x%x iout=0x%x vf=0x%x cvol=0x%x cvol_sub=0x%x csoc=0x%x sc=0x%x/0x%x/0x%x/0x%x/0x%x\n",
		cfg.OffCableType, cfg.OffStepChgStep, cfg.OffDCStepChg, cfg.OffAgeDataLen,
		cfg.OffDCIout, cfg.OffDCVf, cfg.OffDCCvol, cfg.OffDCCvolSub, cfg.OffDCCsoc,
		cfg.OffSCCurr, cfg.OffSCVf, cfg.OffSCCond, cfg.OffSCCondSub, cfg.OffSCCsoc)
	return nil
}

func runQi2(inPath, outPath, expectedKver string) error {
	raw, err := os.ReadFile(inPath)
	if err != nil {
		return err
	}
	ef, err := ParseELF(raw)
	if err != nil {
		return err
	}
	meta, err := ExtractKernelMeta(ef)
	if err != nil {
		return err
	}
	if expectedKver != "" && !strings.HasPrefix(meta.Vermagic, expectedKver+" ") {
		return fmt.Errorf("vermagic %q does not match running kernel %q", meta.Vermagic, expectedKver)
	}
	cfg, err := ExtractQi2Offsets(ef, meta)
	if err != nil {
		return err
	}

	tplRaw, err := tplFS.ReadFile("templates/tpl_qi2_kcfi.ko")
	if err != nil {
		return err
	}

	desc := "Auto-adapted One UI Qi2 MPP Live Unlock"
	outBytes, err := PatchTemplate(tplRaw, "qi2_mpp_unlock", desc, "qi2_cfg", cfg.Bytes(), meta)
	if err != nil {
		return err
	}
	if err := writeAtomic(outPath, outBytes); err != nil {
		return err
	}
	fmt.Printf("qi2 ok: pdata=0x%x mpp=0x%x max_cnt=0x%x epp=0x%x/0x%x/0x%x/0x%x\n",
		cfg.OffPdata, cfg.OffMppDisable, cfg.OffMaxCnt,
		cfg.OffEppInit, cfg.OffEppMid1, cfg.OffEppMid2, cfg.OffEppFinal)
	return nil
}

func findModuleFilesIn(roots []string, prefixes []string) []string {
	lowerPrefixes := make([]string, len(prefixes))
	for i, p := range prefixes {
		lowerPrefixes[i] = strings.ToLower(p)
	}
	var all []string
	seen := make(map[string]bool)
	for _, root := range roots {
		var matches []string
		_ = filepath.WalkDir(root, func(path string, d fs.DirEntry, err error) error {
			if err != nil || d.IsDir() {
				return nil
			}
			base := strings.ToLower(d.Name())
			if !strings.HasSuffix(base, ".ko") {
				return nil
			}
			for _, p := range lowerPrefixes {
				if strings.HasPrefix(base, p) {
					matches = append(matches, path)
					break
				}
			}
			return nil
		})
		sort.Strings(matches)
		for _, m := range matches {
			if !seen[m] {
				seen[m] = true
				all = append(all, m)
			}
		}
	}
	return all
}

func findModuleFiles(prefixes []string) []string {
	roots := []string{"/vendor_dlkm/lib/modules", "/vendor/lib/modules", "/lib/modules"}
	return findModuleFilesIn(roots, prefixes)
}

func findModuleFile(prefixes []string) string {
	files := findModuleFiles(prefixes)
	if len(files) == 0 {
		return ""
	}
	return files[0]
}

func extractDTNodePrefix(node string) string {
	best := -1
	for _, sep := range []byte{'-', '_', '@'} {
		if idx := strings.IndexByte(node, sep); idx > 0 && (best < 0 || idx < best) {
			best = idx
		}
	}
	if best > 0 {
		return strings.ToLower(node[:best])
	}
	return strings.ToLower(node)
}

func findDTMppPrefixIn(base string) string {
	if _, err := os.Stat(base); err != nil {
		return ""
	}
	var prefix string
	var walk func(dir string, depth int)
	walk = func(dir string, depth int) {
		if prefix != "" || depth > 6 {
			return
		}
		entries, err := os.ReadDir(dir)
		if err != nil {
			return
		}
		for _, e := range entries {
			if e.Type()&os.ModeSymlink != 0 {
				continue
			}
			if !e.IsDir() {
				if e.Name() == "battery,mpp_disable" {
					prefix = extractDTNodePrefix(filepath.Base(dir))
					return
				}
				continue
			}
			walk(filepath.Join(dir, e.Name()), depth+1)
			if prefix != "" {
				return
			}
		}
	}
	walk(base, 0)
	return prefix
}

func findDTMppPrefix() string {
	return findDTMppPrefixIn("/sys/firmware/devicetree/base")
}

func runAuto(outDir, kver string, skipDC, skipQi2 bool) {
	_ = os.MkdirAll(outDir, 0755)
	if kver == "" {
		kver = runningKver()
	}
	var logLines []string
	logLines = append(logLines, "kver="+kver)

	dcStatus := "skip"
	dcOut := filepath.Join(outDir, "dc_step_unlock.ko")
	if skipDC {
		dcStatus = "prebuilt"
		logLines = append(logLines, "dc: skipped (prebuilt)")
	} else if _, err := os.Stat(dcOut); err == nil {
		dcStatus = "cached"
	} else {
		secKos := findModuleFiles([]string{"sec-battery.ko", "sec_battery.ko"})
		if len(secKos) == 0 {
			logLines = append(logLines, "dc: sec-battery.ko not found")
		} else {
			for _, secKo := range secKos {
				logLines = append(logLines, "dc: src="+secKo)
				if err := runDC(secKo, dcOut, kver); err != nil {
					logLines = append(logLines, "dc: err="+err.Error())
				} else {
					dcStatus = "ok"
					logLines = append(logLines, "dc: generated")
					break
				}
			}
		}
	}

	qi2Status := "skip"
	qi2Out := filepath.Join(outDir, "qi2_mpp_unlock.ko")
	if skipQi2 {
		qi2Status = "prebuilt"
		logLines = append(logLines, "qi2: skipped (prebuilt)")
	} else if _, err := os.Stat(qi2Out); err == nil {
		qi2Status = "cached"
	} else {
		prefix := findDTMppPrefix()
		if prefix == "" {
			logLines = append(logLines, "qi2: no battery,mpp_disable in DT")
		} else {
			wlKos := findModuleFiles([]string{prefix})
			if len(wlKos) == 0 {
				logLines = append(logLines, "qi2: driver not found for prefix="+prefix)
			} else {
				logLines = append(logLines, "qi2: prefix="+prefix)
				for _, wlKo := range wlKos {
					logLines = append(logLines, "qi2: src="+wlKo)
					if err := runQi2(wlKo, qi2Out, kver); err != nil {
						logLines = append(logLines, "qi2: err="+err.Error())
					} else {
						qi2Status = "ok"
						logLines = append(logLines, "qi2: generated")
						break
					}
				}
			}
		}
	}

	_ = os.WriteFile(filepath.Join(outDir, "autopatch.log"), []byte(strings.Join(logLines, "\n")+"\n"), 0644)
	fmt.Printf("DC=%s QI2=%s\n", dcStatus, qi2Status)
}

func main() {
	if len(os.Args) < 2 {
		fmt.Fprintln(os.Stderr, "usage: lkm_autopatch <dc|qi2|auto> ...")
		os.Exit(2)
	}
	switch os.Args[1] {
	case "dc":
		if len(os.Args) < 4 {
			fmt.Fprintln(os.Stderr, "usage: lkm_autopatch dc <sec-battery.ko> <out.ko>")
			os.Exit(2)
		}
		if err := runDC(os.Args[2], os.Args[3], ""); err != nil {
			fmt.Fprintln(os.Stderr, "dc error:", err)
			os.Exit(1)
		}
	case "qi2":
		if len(os.Args) < 4 {
			fmt.Fprintln(os.Stderr, "usage: lkm_autopatch qi2 <wireless.ko> <out.ko>")
			os.Exit(2)
		}
		if err := runQi2(os.Args[2], os.Args[3], ""); err != nil {
			fmt.Fprintln(os.Stderr, "qi2 error:", err)
			os.Exit(1)
		}
	case "auto":
		if len(os.Args) < 3 {
			fmt.Fprintln(os.Stderr, "usage: lkm_autopatch auto <out-dir> [--kver <kver>] [--skip-dc] [--skip-qi2]")
			os.Exit(2)
		}
		kver := ""
		skipDC := false
		skipQi2 := false
		for i := 3; i < len(os.Args); i++ {
			switch os.Args[i] {
			case "--kver":
				if i+1 < len(os.Args) {
					kver = os.Args[i+1]
					i++
				}
			case "--skip-dc":
				skipDC = true
			case "--skip-qi2":
				skipQi2 = true
			}
		}
		runAuto(os.Args[2], kver, skipDC, skipQi2)
	default:
		fmt.Fprintln(os.Stderr, "unknown command:", os.Args[1])
		os.Exit(2)
	}
}
