package main

import (
	"encoding/binary"
	"errors"
	"fmt"
	"sort"
	"strings"
)

type Qi2Config struct {
	Magic         uint32
	OffPdata      uint32
	OffMppDisable uint32
	OffMaxCnt     uint32
	OffEppInit    uint32
	OffEppMid1    uint32
	OffEppMid2    uint32
	OffEppFinal   uint32
}

func (c Qi2Config) Bytes() []byte {
	buf := make([]byte, 32)
	vals := []uint32{
		c.Magic, c.OffPdata, c.OffMppDisable, c.OffMaxCnt,
		c.OffEppInit, c.OffEppMid1, c.OffEppMid2, c.OffEppFinal,
	}
	for i, v := range vals {
		binary.LittleEndian.PutUint32(buf[i*4:(i+1)*4], v)
	}
	return buf
}

func ExtractQi2Offsets(ef *ELFFile, meta *KernelMeta) (*Qi2Config, error) {
	if meta.Is515CFI {
		return nil, errors.New("5.15 Clang CFI wireless template not supported")
	}

	dtMap := map[string]string{
		"battery,mpp_disable":       "mpp_disable",
		"battery,mpp_epp_max_count": "max_cnt",
		"battery,epp_time_init":     "epp_init",
		"battery,epp_time_mid_1":    "epp_mid1",
		"battery,epp_time_mid_2":    "epp_mid2",
		"battery,epp_time_final":    "epp_final",
		"battery,mpp_epp_time_init": "epp_init",
		"battery,mpp_epp_time_mid_1": "epp_mid1",
		"battery,mpp_epp_time_mid_2": "epp_mid2",
		"battery,mpp_epp_time_final": "epp_final",
	}

	found := make(map[string]uint32)
	var funcs []Symbol
	for _, s := range ef.Symbols {
		if validFuncSym(ef, s) {
			funcs = append(funcs, s)
		}
	}
	sort.Slice(funcs, func(i, j int) bool { return funcs[i].Val < funcs[j].Val })

	for _, f := range funcs {
		sec := ef.Sections[f.Shndx]
		fb := sec.Data
		rels := ef.RelasByTarget[sec.Idx]
		fst, fen := f.Val, f.Val+f.Size

		var relOffs []uint64
		for rOff := range rels {
			if rOff >= fst && rOff < fen {
				relOffs = append(relOffs, rOff)
			}
		}
		sort.Slice(relOffs, func(i, j int) bool { return relOffs[i] < relOffs[j] })

		for _, rOff := range relOffs {
			r := rels[rOff]
			if r.Type != rAArch64AdrPrelPgHi21 || int(r.SymIdx) >= len(ef.Symbols) {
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
			key, ok := dtMap[sval]
			if !ok || found[key] != 0 {
				continue
			}

			if key == "mpp_disable" {
				csetReg := uint32(99)
				for d := uint64(4); d < 96 && rOff+d+4 <= fen; d += 4 {
					w := u32At(fb, rOff+d)
					if (w & 0xffffffe0) == 0x1a9f07e0 {
						csetReg = w & 31
					} else if (w & 0xffc00000) == 0x39000000 {
						rt, rn := w&31, (w>>5)&31
						imm := (w >> 10) & 0xfff
						if rn != 31 && (csetReg == 99 || rt == csetReg) && imm >= 0x20 && imm <= 0x600 {
							found[key] = imm
							break
						}
					}
				}
			} else {
				bestDist := uint64(999)
				bestImm := uint32(0)
				for d := int64(-16); d <= 24; d += 4 {
					pc := int64(rOff) + d
					if pc < int64(fst) || pc+4 > int64(fen) {
						continue
					}
					upc := uint64(pc)
					if _, isRel := rels[upc]; isRel {
						continue
					}
					w := u32At(fb, upc)
					if (w & 0xff800000) == 0x91000000 {
						rd, rn := w&31, (w>>5)&31
						sh := (w >> 22) & 1
						imm := ((w >> 10) & 0xfff) << (12 * sh)
						if rn != 31 && rd != 31 && imm >= 0x20 && imm <= 0x600 && (imm&3) == 0 {
							dist := uint64(d)
							if d < 0 {
								dist = uint64(-d)
							}
							if dist < bestDist {
								bestDist = dist
								bestImm = imm
							}
						}
					}
				}
				if bestImm != 0 {
					found[key] = bestImm
				}
			}
		}
	}

	md := found["mpp_disable"]
	if md == 0 {
		return nil, errors.New("battery,mpp_disable offset not found")
	}

	// Verify pdata offset in drvdata by voting across all ldrb [rn, #md] sites
	pdataVotes := make(map[uint32]int)
	for _, f := range funcs {
		fb := ef.Sections[f.Shndx].Data
		fst, fen := f.Val, f.Val+f.Size
		for pc := fst; pc+4 <= fen; pc += 4 {
			w := u32At(fb, pc)
			if (w&0xffc00000) == 0x39400000 && ((w>>10)&0xfff) == md {
				rn := (w >> 5) & 31
				if rn == 31 {
					continue
				}
				for back := uint64(4); back < 32 && pc >= fst+back; back += 4 {
					pw := u32At(fb, pc-back)
					if isBranchOrCall(pw) {
						break
					}
					if (pw&0xffc00000) == 0xf9400000 && (pw&31) == rn {
						if ((pw >> 5) & 31) != 31 {
							pOff := ((pw >> 10) & 0xfff) << 3
							if pOff <= 0x80 {
								pdataVotes[pOff]++
							}
						}
						break
					}
				}
			}
		}
	}
	if len(pdataVotes) == 0 {
		return nil, fmt.Errorf("failed to verify pdata offset for mpp_disable=0x%x", md)
	}
	var pdataOff uint32
	bestVotes := -1
	for off, count := range pdataVotes {
		if count > bestVotes ||
			(count == bestVotes && ((off > 0 && pdataOff == 0) || (off > 0 && pdataOff > 0 && off < pdataOff))) {
			bestVotes = count
			pdataOff = off
		}
	}

	cfg := &Qi2Config{
		Magic:         0x464B5132,
		OffPdata:      pdataOff,
		OffMppDisable: md,
	}

	mc := found["max_cnt"]
	ei := found["epp_init"]
	em1 := found["epp_mid1"]
	em2 := found["epp_mid2"]
	efin := found["epp_final"]
	if mc != 0 && ei != 0 && em1 != 0 && em2 != 0 && efin != 0 &&
		ei < em1 && em1 < em2 && em2 < efin {
		cfg.OffMaxCnt = mc
		cfg.OffEppInit = ei
		cfg.OffEppMid1 = em1
		cfg.OffEppMid2 = em2
		cfg.OffEppFinal = efin
	}

	return cfg, nil
}
