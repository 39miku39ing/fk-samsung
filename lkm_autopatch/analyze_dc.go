package main

import (
	"encoding/binary"
	"errors"
	"fmt"
	"sort"
	"strings"
)

type DCConfig struct {
	Magic           uint32
	OffCableType    uint32
	OffStepChgStep  uint32
	OffStepChgNum   uint32
	OffDCStepChg    uint32
	OffDCVfloatChg  uint32
	OffDCIinCnt     uint32
	OffAgeDataLen   uint32
	OffDCIout       uint32
	OffDCVf         uint32
	OffDCCvol       uint32
	OffDCCvolSub    uint32
	OffDCCsoc       uint32
	OffSCCurr       uint32
	OffSCVf         uint32
	OffSCCond       uint32
	OffSCCondSub    uint32
	OffSCCsoc       uint32
}

func (c DCConfig) Bytes() []byte {
	buf := make([]byte, 72)
	vals := []uint32{
		c.Magic, c.OffCableType, c.OffStepChgStep, c.OffStepChgNum,
		c.OffDCStepChg, c.OffDCVfloatChg, c.OffDCIinCnt, c.OffAgeDataLen,
		c.OffDCIout, c.OffDCVf, c.OffDCCvol, c.OffDCCvolSub,
		c.OffDCCsoc, c.OffSCCurr, c.OffSCVf, c.OffSCCond,
		c.OffSCCondSub, c.OffSCCsoc,
	}
	for i, v := range vals {
		binary.LittleEndian.PutUint32(buf[i*4:(i+1)*4], v)
	}
	return buf
}

func u32At(b []byte, off uint64) uint32 {
	return binary.LittleEndian.Uint32(b[off : off+4])
}

func isBL(w uint32) bool {
	return (w & 0xfc000000) == 0x94000000
}

func isBranchOrCall(w uint32) bool {
	return (w&0x7c000000) == 0x14000000 || // B, BL
		(w&0xff000010) == 0x54000000 || // B.cond
		(w&0x7e000000) == 0x34000000 || // CBZ, CBNZ
		(w&0x7e000000) == 0x36000000 || // TBZ, TBNZ
		(w&0xfe000000) == 0xd6000000 // BR, BLR, RET, ...
}

func ExtractDCOffsets(ef *ELFFile) (*DCConfig, error) {
	funcs := make(map[string]Symbol)
	for _, s := range ef.Symbols {
		if validFuncSym(ef, s) {
			funcs[s.Name] = s
		}
	}

	getFunc := func(name string) ([]byte, uint64, uint64, map[uint64]Rela, bool) {
		f, ok := funcs[name]
		if !ok {
			return nil, 0, 0, nil, false
		}
		sec := ef.Sections[f.Shndx]
		return sec.Data, f.Val, f.Val + f.Size, ef.RelasByTarget[sec.Idx], true
	}

	cfg := &DCConfig{Magic: 0x464B4443}

	// 1. sec_bat_reset_step_charging
	sb, st, en, _, ok := getFunc("sec_bat_reset_step_charging")
	if !ok {
		return nil, errors.New("missing sec_bat_reset_step_charging")
	}
	movRegs := make(map[uint32]uint32)
	neg1Reg := uint32(99)
	for pc := st; pc+4 <= en; pc += 4 {
		w := u32At(sb, pc)
		if (w&0xff800000) == 0x12800000 && ((w>>5)&0xffff) == 0 && ((w>>21)&3) == 0 {
			neg1Reg = w & 31
		} else if (w&0xff800000) == 0x52800000 && ((w>>21)&3) == 0 {
			movRegs[w&31] = (w >> 5) & 0xffff
		} else if (w & 0xffc00000) == 0xb9000000 {
			rt := w & 31
			imm := ((w >> 10) & 0xfff) << 2
			if rt == neg1Reg && cfg.OffStepChgStep == 0 && imm >= 0x800 && imm <= 0x3000 {
				cfg.OffStepChgStep = imm
				cfg.OffStepChgNum = imm + 4
			}
		} else if (w&0xffe00c00) == 0x38200800 && (w&31) == 31 {
			rm := (w >> 16) & 31
			if v, ok := movRegs[rm]; ok && v >= 0x800 && v <= 0x3000 && cfg.OffDCVfloatChg == 0 {
				cfg.OffDCVfloatChg = v
				cfg.OffDCIinCnt = v + 4
			}
		} else if (w&0xffc00000) == 0x39000000 && (w&31) == 31 {
			imm := (w >> 10) & 0xfff
			if imm >= 0x800 && imm <= 0x3000 && cfg.OffDCVfloatChg == 0 {
				cfg.OffDCVfloatChg = imm
				cfg.OffDCIinCnt = imm + 4
			}
		}
	}

	// 2. sec_bat_check_dc_step_charging
	sb, st, en, _, ok = getFunc("sec_bat_check_dc_step_charging")
	if !ok {
		return nil, errors.New("missing sec_bat_check_dc_step_charging")
	}
	dcLdr64 := make(map[uint32]bool)
	preIncRegs := make(map[uint32]bool)
	proEnd := st + 0x180
	if proEnd > en {
		proEnd = en
	}
	for pc := st; pc+4 <= proEnd; pc += 4 {
		w := u32At(sb, pc)
		if (w&0xffe00c00) == 0xf8400c00 && ((w>>12)&0x1ff) == 8 {
			preIncRegs[(w>>5)&31] = true
		}
		if (w&0xffc00000) == 0xb9800000 && cfg.OffAgeDataLen == 0 {
			imm := ((w >> 10) & 0xfff) << 2
			if imm >= 0x500 && imm <= 0x1200 {
				cfg.OffAgeDataLen = imm - 4
			}
		}
		if (w&0xffc0001f) == 0x7100001f && ((w>>10)&0xfff) == 0x29 && cfg.OffCableType == 0 {
			cmpR := (w >> 5) & 31
			for back := uint64(4); back < 52 && pc >= st+back; back += 4 {
				pw := u32At(sb, pc-back)
				if (pw&0xffc00000) == 0xb9400000 && (pw&31) == cmpR {
					rn := (pw >> 5) & 31
					imm := ((pw >> 10) & 0xfff) << 2
					if imm >= 0x400 && imm <= 0x1800 {
						if preIncRegs[rn] {
							imm += 8
						}
						cfg.OffCableType = imm
						break
					}
				}
			}
		}
	}
	for pc := st; pc+4 <= en; pc += 4 {
		w := u32At(sb, pc)
		if (w & 0xffc00000) == 0xf9400000 {
			imm := ((w >> 10) & 0xfff) << 3
			if imm >= 0x100 && imm <= 0x800 {
				dcLdr64[imm] = true
			}
		}
	}

	scLdr64 := make(map[uint32]bool)
	if ssb, sst, sen, _, ok := getFunc("sec_bat_check_step_charging"); ok {
		for pc := sst; pc+4 <= sen; pc += 4 {
			w := u32At(ssb, pc)
			if (w & 0xffc00000) == 0xf9400000 {
				imm := ((w >> 10) & 0xfff) << 3
				if imm >= 0x100 && imm <= 0x800 {
					scLdr64[imm] = true
				}
			}
		}
	}

	// 3. Direct helper extraction for 6.6 / 6.12+ split parsers (immune to string folding)
	extractAddX3 := func(fnName string) uint32 {
		fb, fst, fen, _, ok := getFunc(fnName)
		if !ok {
			return 0
		}
		limit := fst + 0x60
		if limit > fen {
			limit = fen
		}
		for pc := fst; pc+4 <= limit; pc += 4 {
			w := u32At(fb, pc)
			if (w & 0xff800000) == 0x91000000 {
				rd, rn := w&31, (w>>5)&31
				sh := (w >> 22) & 1
				imm := ((w >> 10) & 0xfff) << (12 * sh)
				if rn != 31 && rd == 3 && imm >= 0x100 && imm <= 0x800 && (imm&7) == 0 {
					return imm
				}
			}
		}
		return 0
	}

	if v := extractAddX3("parse_volt_condition"); v != 0 && dcLdr64[v] {
		cfg.OffDCCvol = v
	}
	if v := extractAddX3("parse_soc_condition"); v != 0 && dcLdr64[v] {
		cfg.OffDCCsoc = v
	}
	if v := extractAddX3("parse_fv_condition"); v != 0 && dcLdr64[v] {
		cfg.OffDCVf = v
	}
	if fb, fst, fen, frels, ok := getFunc("parse_iout_condition"); ok {
		for pc := fst; pc+4 <= fen; pc += 4 {
			if _, isRel := frels[pc]; isRel {
				continue
			}
			w := u32At(fb, pc)
			if (w & 0xffc00000) == 0xf9000000 {
				rt, rn := w&31, (w>>5)&31
				imm := ((w >> 10) & 0xfff) << 3
				if rn != 31 && rt == 0 && imm >= 0x100 && imm <= 0x800 && dcLdr64[imm] {
					if pc >= fst+4 && isBL(u32At(fb, pc-4)) || pc >= fst+8 && isBL(u32At(fb, pc-8)) {
						cfg.OffDCIout = imm
						break
					}
				}
			}
		}
	}

	// 4. DT-string pass (5.15/6.1 inline parsers + dual-cell _sub + sc_* + dc_step_chg_step)
	type cand struct {
		dist uint64
		imm  uint32
	}
	assignField := func(sval string, val uint32) {
		switch sval {
		case "battery,dc_step_chg_step":
			if cfg.OffDCStepChg == 0 {
				cfg.OffDCStepChg = val
			}
		case "battery,dc_step_chg_val_iout":
			if cfg.OffDCIout == 0 {
				cfg.OffDCIout = val
			}
		case "battery,dc_step_chg_val_vfloat":
			if cfg.OffDCVf == 0 {
				cfg.OffDCVf = val
			}
		case "battery,dc_step_chg_cond_vol":
			if cfg.OffDCCvol == 0 {
				cfg.OffDCCvol = val
			}
		case "battery,dc_step_chg_cond_vol_sub":
			if cfg.OffDCCvolSub == 0 {
				cfg.OffDCCvolSub = val
			}
		case "battery,dc_step_chg_cond_soc":
			if cfg.OffDCCsoc == 0 {
				cfg.OffDCCsoc = val
			}
		case "battery,step_chg_curr":
			if cfg.OffSCCurr == 0 {
				cfg.OffSCCurr = val
			}
		case "battery,step_chg_vfloat":
			if cfg.OffSCVf == 0 {
				cfg.OffSCVf = val
			}
		case "battery,step_chg_cond":
			if cfg.OffSCCond == 0 {
				cfg.OffSCCond = val
			}
		case "battery,step_chg_cond_sub":
			if cfg.OffSCCondSub == 0 {
				cfg.OffSCCondSub = val
			}
		case "battery,step_chg_cond_soc":
			if cfg.OffSCCsoc == 0 {
				cfg.OffSCCsoc = val
			}
		}
	}

	var searchFuncs []string
	for fn := range funcs {
		if fn == "sec_dc_step_charging_dt" || fn == "sec_step_charging_dt" ||
			strings.HasPrefix(fn, "parse_") ||
			(strings.Contains(fn, "dc_step_chg") && strings.Contains(fn, "dt")) ||
			strings.Contains(fn, "step_charging_dt") {
			searchFuncs = append(searchFuncs, fn)
		}
	}
	sort.Strings(searchFuncs)

	for _, fn := range searchFuncs {
		fb, fst, fen, frels, _ := getFunc(fn)
		var sites []struct {
			off uint64
			str string
		}
		for rOff, r := range frels {
			if rOff < fst || rOff >= fen || r.Type != rAArch64AdrPrelPgHi21 {
				continue
			}
			if int(r.SymIdx) >= len(ef.Symbols) {
				continue
			}
			sym := ef.Symbols[r.SymIdx]
			tsec, ok := validDataSection(ef, sym.Shndx)
			if !ok {
				continue
			}
			if !strings.Contains(tsec.Name, "rodata") && !strings.Contains(tsec.Name, "str") {
				continue
			}
			soff := int64(sym.Val) + r.Addend
			if soff < 0 || soff >= int64(len(tsec.Data)) {
				continue
			}
			sval := readCStr(tsec.Data, int(soff))
			if strings.HasPrefix(sval, "battery,dc_step_chg_") || strings.HasPrefix(sval, "battery,step_chg_") {
				sites = append(sites, struct {
					off uint64
					str string
				}{rOff, sval})
			}
		}
		sort.Slice(sites, func(i, j int) bool { return sites[i].off < sites[j].off })

		for _, site := range sites {
			if site.str == "battery,dc_step_chg_step" {
				type stepCand struct {
					afterSite bool
					dist      uint64
					imm       uint32
				}
				var stepCands []stepCand
				matchStepImm := func(w uint32) (uint32, bool) {
					if (w&0xff800000) == 0x52800000 && ((w>>21)&3) == 0 {
						imm := (w >> 5) & 0xffff
						if imm >= 0x800 && imm <= 0x3000 {
							return imm, true
						}
					}
					if (w & 0xff800000) == 0x91000000 {
						rd, rn := w&31, (w>>5)&31
						sh := (w >> 22) & 1
						imm := ((w >> 10) & 0xfff) << (12 * sh)
						if rn != 31 && rd != 31 && imm >= 0x800 && imm <= 0x3000 {
							return imm, true
						}
					}
					return 0, false
				}
				// Forward scan from site.off up to +28, stopping at BL
				for d := uint64(4); d <= 28 && site.off+d+4 <= fen; d += 4 {
					upc := site.off + d
					w := u32At(fb, upc)
					if isBL(w) {
						break
					}
					if _, isRel := frels[upc]; isRel {
						continue
					}
					if imm, ok := matchStepImm(w); ok {
						stepCands = append(stepCands, stepCand{afterSite: true, dist: d, imm: imm})
					}
				}
				// Backward scan from site.off down to -24, stopping at BL
				for d := uint64(4); d <= 24 && site.off >= fst+d; d += 4 {
					upc := site.off - d
					if upc+4 > fen {
						continue
					}
					w := u32At(fb, upc)
					if isBL(w) {
						break
					}
					if _, isRel := frels[upc]; isRel {
						continue
					}
					if imm, ok := matchStepImm(w); ok {
						stepCands = append(stepCands, stepCand{afterSite: false, dist: d, imm: imm})
					}
				}
				if len(stepCands) > 0 {
					sort.Slice(stepCands, func(i, j int) bool {
						if stepCands[i].afterSite != stepCands[j].afterSite {
							return stepCands[i].afterSite
						}
						return stepCands[i].dist < stepCands[j].dist
					})
					assignField(site.str, stepCands[0].imm)
				}
				continue
			}

			var candsA, candsB []cand
			for d := int64(-32); d <= 80; d += 4 {
				pc := int64(site.off) + d
				if pc < int64(fst) || pc+4 > int64(fen) {
					continue
				}
				upc := uint64(pc)
				if _, isRel := frels[upc]; isRel {
					continue
				}
				w := u32At(fb, upc)
				if (w&0xff800000) == 0x91000000 && d >= -20 && d <= 28 {
					rd, rn := w&31, (w>>5)&31
					sh := (w >> 22) & 1
					imm := ((w >> 10) & 0xfff) << (12 * sh)
					if rn != 31 && (rd == 2 || rd == 3 || rd == 4) && imm >= 0x100 && imm <= 0x800 && (imm&7) == 0 {
						hasBL := false
						for b := uint64(4); b <= 28 && upc+b+4 <= fen; b += 4 {
							if isBL(u32At(fb, upc+b)) {
								hasBL = true
								break
							}
						}
						if hasBL {
							dist := uint64(d)
							if d < 0 {
								dist = uint64(-d)
							}
							candsA = append(candsA, cand{dist, imm})
						}
					}
				}
				if (w & 0xffc00000) == 0xf9000000 {
					rt, rn := w&31, (w>>5)&31
					imm := ((w >> 10) & 0xfff) << 3
					if rn != 31 && rt == 0 && imm >= 0x100 && imm <= 0x800 {
						hasBL := false
						for b := uint64(4); b <= 20 && upc >= fst+b; b += 4 {
							if isBL(u32At(fb, upc-b)) {
								hasBL = true
								break
							}
						}
						if hasBL {
							dist := uint64(d)
							if d < 0 {
								dist = uint64(-d)
							}
							candsB = append(candsB, cand{dist, imm})
						}
					}
				}
			}
			sort.Slice(candsA, func(i, j int) bool { return candsA[i].dist < candsA[j].dist })
			sort.Slice(candsB, func(i, j int) bool { return candsB[i].dist < candsB[j].dist })
			allC := append(candsA, candsB...)
			refSet := scLdr64
			if strings.HasPrefix(site.str, "battery,dc_step_chg_") {
				refSet = dcLdr64
			}
			picked := uint32(0)
			for _, c := range allC {
				if refSet[c.imm] {
					picked = c.imm
					break
				}
			}
			if picked == 0 && len(allC) > 0 {
				picked = allC[0].imm
			}
			if picked != 0 {
				assignField(site.str, picked)
			}
		}
	}

	// 5. Strict safety validation gate
	if cfg.OffCableType == 0 || cfg.OffStepChgStep == 0 || cfg.OffDCStepChg == 0 ||
		cfg.OffDCVfloatChg == 0 || cfg.OffDCIinCnt == 0 || cfg.OffAgeDataLen == 0 || cfg.OffDCIout == 0 {
		return nil, fmt.Errorf("missing mandatory DC offsets: %+v", *cfg)
	}
	if !dcLdr64[cfg.OffDCIout] {
		return nil, fmt.Errorf("dc_iout 0x%x not verified in sec_bat_check_dc_step_charging", cfg.OffDCIout)
	}
	if (cfg.OffDCIout & 7) != 0 {
		return nil, fmt.Errorf("dc_iout 0x%x unaligned", cfg.OffDCIout)
	}

	// Sanitize optional DC offsets: must be in dcLdr64 and distinct from all other table offsets
	seen := map[uint32]bool{cfg.OffDCIout: true}
	checkOpt := func(ptr *uint32, reqSet map[uint32]bool) {
		v := *ptr
		if v == 0 {
			return
		}
		if (v&7) != 0 || seen[v] || (len(reqSet) > 0 && !reqSet[v]) {
			*ptr = 0
			return
		}
		seen[v] = true
	}
	checkOpt(&cfg.OffDCVf, dcLdr64)
	checkOpt(&cfg.OffDCCvol, dcLdr64)
	checkOpt(&cfg.OffDCCvolSub, dcLdr64)
	checkOpt(&cfg.OffDCCsoc, dcLdr64)
	checkOpt(&cfg.OffSCCurr, scLdr64)
	checkOpt(&cfg.OffSCVf, scLdr64)
	checkOpt(&cfg.OffSCCond, scLdr64)
	checkOpt(&cfg.OffSCCondSub, nil) // sub-cell may be checked in a helper or main check
	checkOpt(&cfg.OffSCCsoc, scLdr64)

	return cfg, nil
}
