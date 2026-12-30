package main

import (
	"bytes"
	"encoding/binary"
	"math"
	"os"
	"path/filepath"
	"reflect"
	"testing"
)

// AArch64 instruction encoders for synthetic unit tests.

func encNOP() uint32 { return 0xd503201f }

func encBL(imm26 int32) uint32 {
	return 0x94000000 | (uint32(imm26) & 0x03ffffff)
}

func encB(imm26 int32) uint32 {
	return 0x14000000 | (uint32(imm26) & 0x03ffffff)
}

func encCBZ(rt uint32, imm19 int32) uint32 {
	return 0xb4000000 | ((uint32(imm19) & 0x7ffff) << 5) | (rt & 31)
}

func encLDR64(rt, rn, byteOff uint32) uint32 {
	return 0xf9400000 | (((byteOff >> 3) & 0xfff) << 10) | ((rn & 31) << 5) | (rt & 31)
}

func encSTR64(rt, rn, byteOff uint32) uint32 {
	return 0xf9000000 | (((byteOff >> 3) & 0xfff) << 10) | ((rn & 31) << 5) | (rt & 31)
}

func encLDR32(rt, rn, byteOff uint32) uint32 {
	return 0xb9400000 | (((byteOff >> 2) & 0xfff) << 10) | ((rn & 31) << 5) | (rt & 31)
}

func encLDRSW(rt, rn, byteOff uint32) uint32 {
	return 0xb9800000 | (((byteOff >> 2) & 0xfff) << 10) | ((rn & 31) << 5) | (rt & 31)
}

func encSTR32(rt, rn, byteOff uint32) uint32 {
	return 0xb9000000 | (((byteOff >> 2) & 0xfff) << 10) | ((rn & 31) << 5) | (rt & 31)
}

func encLDRB(rt, rn, byteOff uint32) uint32 {
	return 0x39400000 | ((byteOff & 0xfff) << 10) | ((rn & 31) << 5) | (rt & 31)
}

func encSTRB(rt, rn, byteOff uint32) uint32 {
	return 0x39000000 | ((byteOff & 0xfff) << 10) | ((rn & 31) << 5) | (rt & 31)
}

func encMOVN32(rd, imm16 uint32) uint32 {
	return 0x12800000 | ((imm16 & 0xffff) << 5) | (rd & 31)
}

func encMOVZ32(rd, imm16 uint32) uint32 {
	return 0x52800000 | ((imm16 & 0xffff) << 5) | (rd & 31)
}

func encADD64Imm(rd, rn, imm uint32) uint32 {
	sh := uint32(0)
	imm12 := imm
	if imm > 0xfff && (imm&0xfff) == 0 {
		sh = 1
		imm12 = imm >> 12
	}
	return 0x91000000 | (sh << 22) | ((imm12 & 0xfff) << 10) | ((rn & 31) << 5) | (rd & 31)
}

func encCMP32Imm(rn, imm12, shift12 uint32) uint32 {
	return 0x7100001f | ((shift12 & 1) << 22) | ((imm12 & 0xfff) << 10) | ((rn & 31) << 5)
}

func encCSET(rd uint32) uint32 {
	return 0x1a9f07e0 | (rd & 31)
}

func insnsBytes(insns ...uint32) []byte {
	b := make([]byte, len(insns)*4)
	for i, w := range insns {
		binary.LittleEndian.PutUint32(b[i*4:(i+1)*4], w)
	}
	return b
}

// --- 1. Qi2 pdataOff: SP exclusion, branch boundary, and voting ---

func makeQi2TestELF(extraFuncs [][]uint32, mppOff uint32) *ELFFile {
	rodata := []byte("battery,mpp_disable\x00")
	// Function 0: probe/dt parser that locates mpp_disable offset
	probeInsns := []uint32{
		encNOP(),                  // +0x00 (ADRP reloc site)
		encCSET(8),                // +0x04 cset w8, ne
		encSTRB(8, 19, mppOff),    // +0x08 strb w8, [x19, #mppOff]
		encNOP(),                  // +0x0c
	}

	var text []byte
	var syms []Symbol
	// Symbol 0: null, Symbol 1: rodata symbol
	syms = append(syms, Symbol{Idx: 0})
	syms = append(syms, Symbol{Idx: 1, Name: ".rodata.str", Info: 3, Shndx: 2, Val: 0})

	// Add probe function
	probeOff := uint64(len(text))
	probeBytes := insnsBytes(probeInsns...)
	text = append(text, probeBytes...)
	syms = append(syms, Symbol{
		Idx:   len(syms),
		Name:  "mfc_parse_dt",
		Info:  2, // STT_FUNC
		Shndx: 1,
		Val:   probeOff,
		Size:  uint64(len(probeBytes)),
	})

	for i, fnInsns := range extraFuncs {
		off := uint64(len(text))
		fb := insnsBytes(fnInsns...)
		text = append(text, fb...)
		syms = append(syms, Symbol{
			Idx:   len(syms),
			Name:  "fn_" + string(rune('a'+i)),
			Info:  2,
			Shndx: 1,
			Val:   off,
			Size:  uint64(len(fb)),
		})
	}

	secNull := &Section{Idx: 0, Type: shtNull}
	secText := &Section{Idx: 1, Name: ".text", Type: shtProgbits, Data: text, Size: uint64(len(text))}
	secRodata := &Section{Idx: 2, Name: ".rodata.str1.1", Type: shtProgbits, Data: rodata, Size: uint64(len(rodata))}
	ef := &ELFFile{
		Sections: []*Section{secNull, secText, secRodata},
		ByName: map[string]*Section{
			".text":          secText,
			".rodata.str1.1": secRodata,
		},
		Symbols:   syms,
		SymByName: make(map[string]Symbol),
		RelasByTarget: map[int]map[uint64]Rela{
			1: {
				probeOff: {Offset: probeOff, SymIdx: 1, Type: rAArch64AdrPrelPgHi21, Addend: 0},
			},
		},
	}
	return ef
}

func TestQi2PdataOffRejectsSPSpillAndVotes(t *testing.T) {
	const md = 0x120
	meta := &KernelMeta{Is515CFI: false}

	// Case 1: Only SP spill exists -> must fail (must NOT accept stack offset)
	efOnlySP := makeQi2TestELF([][]uint32{
		{
			encLDR64(8, 19, 0x40), // unrelated earlier load into x8
			encLDR64(8, 31, 0x20), // SP spill reload overwrites x8!
			encLDRB(9, 8, md),
		},
	}, md)
	if cfg, err := ExtractQi2Offsets(efOnlySP, meta); err == nil {
		t.Fatalf("expected error when only SP spill defines rn, got pdataOff=0x%x", cfg.OffPdata)
	}

	// Case 2: First function has SP spill; second has branch boundary; third & fourth vote 0x18; fifth votes 0x08
	// Must ignore SP spill, ignore load across BL/B/CBZ, and pick majority 0x18.
	efVote := makeQi2TestELF([][]uint32{
		{
			// SP spill in first function (old buggy code broke here and returned 0x20!)
			encLDR64(8, 31, 0x20),
			encLDRB(9, 8, md),
		},
		{
			// Separated by BL boundary -> must NOT vote for 0x30
			encLDR64(8, 19, 0x30),
			encBL(4),
			encLDRB(9, 8, md),
			// Separated by B boundary -> must NOT vote for 0x38
			encLDR64(10, 19, 0x38),
			encB(2),
			encLDRB(9, 10, md),
			// Separated by CBZ boundary -> must NOT vote for 0x40
			encLDR64(11, 19, 0x40),
			encCBZ(11, 2),
			encLDRB(9, 11, md),
		},
		{
			// Minority vote: 0x08 (1 vote)
			encLDR64(8, 20, 0x08),
			encLDRB(9, 8, md),
		},
		{
			// Majority vote: 0x18 (2 votes across two sites)
			encLDR64(8, 19, 0x18),
			encLDRB(9, 8, md),
			encNOP(),
			encLDR64(10, 21, 0x18),
			encLDRB(11, 10, md),
		},
	}, md)
	cfg, err := ExtractQi2Offsets(efVote, meta)
	if err != nil {
		t.Fatalf("ExtractQi2Offsets failed: %v", err)
	}
	if cfg.OffPdata != 0x18 {
		t.Fatalf("expected pdataOff=0x18 by majority vote, got 0x%x", cfg.OffPdata)
	}

	// Case 3: Tie between pOff=0x0 and pOff=0x10 -> prefer pOff > 0
	efTie := makeQi2TestELF([][]uint32{
		{
			encLDR64(8, 19, 0x00),
			encLDRB(9, 8, md),
			encNOP(),
			encLDR64(10, 19, 0x10),
			encLDRB(11, 10, md),
		},
	}, md)
	cfgTie, err := ExtractQi2Offsets(efTie, meta)
	if err != nil {
		t.Fatalf("ExtractQi2Offsets tie case failed: %v", err)
	}
	if cfgTie.OffPdata != 0x10 {
		t.Fatalf("expected pdataOff=0x10 (prefer > 0 on tie), got 0x%x", cfgTie.OffPdata)
	}
}

// --- 2 & 7. DC OffDCStepChg (BL boundaries, SP exclusion, closeness) & CMP LSL #12 mask ---

func makeBaseDCTestELF(dtInsns []uint32, siteInsnIdx int, checkDCPrologue []uint32) *ELFFile {
	rodata := []byte("battery,dc_step_chg_step\x00")

	// sec_bat_reset_step_charging: sets OffStepChgStep=0x900, OffDCVfloatChg=0x920
	resetInsns := []uint32{
		encMOVN32(8, 0),         // mov w8, #-1
		encSTR32(8, 19, 0x900),  // str w8, [x19, #0x900] -> OffStepChgStep
		encSTRB(31, 19, 0x920),  // strb wzr, [x19, #0x920] -> OffDCVfloatChg
	}
	if checkDCPrologue == nil {
		// Default sec_bat_check_dc_step_charging: AgeDataLen=0x600-4, CableType=0x440, dcLdr64={0x200}
		checkDCPrologue = []uint32{
			encLDRSW(8, 19, 0x600),   // OffAgeDataLen = 0x5fc
			encLDR32(9, 19, 0x440),   // cable_type load
			encCMP32Imm(9, 0x29, 0),  // cmp w9, #0x29 (sh=0)
			encLDR64(10, 19, 0x200),  // dcLdr64[0x200] = true
		}
	}
	// parse_iout_condition: bl + str x0, [x19, #0x200] -> OffDCIout=0x200
	parseIoutInsns := []uint32{
		encBL(4),
		encSTR64(0, 19, 0x200),
	}

	var text []byte
	var syms []Symbol
	syms = append(syms, Symbol{Idx: 0})
	syms = append(syms, Symbol{Idx: 1, Name: ".rodata.str", Info: 3, Shndx: 2, Val: 0})

	addFn := func(name string, insns []uint32) uint64 {
		off := uint64(len(text))
		b := insnsBytes(insns...)
		text = append(text, b...)
		syms = append(syms, Symbol{
			Idx:   len(syms),
			Name:  name,
			Info:  2,
			Shndx: 1,
			Val:   off,
			Size:  uint64(len(b)),
		})
		return off
	}

	addFn("sec_bat_reset_step_charging", resetInsns)
	addFn("sec_bat_check_dc_step_charging", checkDCPrologue)
	addFn("parse_iout_condition", parseIoutInsns)
	dtOff := addFn("sec_dc_step_charging_dt", dtInsns)

	secNull := &Section{Idx: 0, Type: shtNull}
	secText := &Section{Idx: 1, Name: ".text", Type: shtProgbits, Data: text, Size: uint64(len(text))}
	secRodata := &Section{Idx: 2, Name: ".rodata.str1.1", Type: shtProgbits, Data: rodata, Size: uint64(len(rodata))}

	siteOff := dtOff + uint64(siteInsnIdx*4)
	return &ELFFile{
		Sections: []*Section{secNull, secText, secRodata},
		ByName: map[string]*Section{
			".text":          secText,
			".rodata.str1.1": secRodata,
		},
		Symbols:   syms,
		SymByName: make(map[string]Symbol),
		RelasByTarget: map[int]map[uint64]Rela{
			1: {
				siteOff:     {Offset: siteOff, SymIdx: 1, Type: rAArch64AdrPrelPgHi21, Addend: 0},
				siteOff + 4: {Offset: siteOff + 4, SymIdx: 1, Type: rAArch64AddAbsLo12Nc, Addend: 0},
			},
		},
	}
}

func TestDCStepChgRespectsBLBoundariesAndExcludesSP(t *testing.T) {
	// Case 1: Previous call has ADD #0x900 before BL; SP ADD #0x950 right after site;
	// real ADD #0xa40 before next BL; next call has ADD #0xb00 after BL.
	dtInsns := []uint32{
		encADD64Imm(2, 19, 0x900), // 0: previous call's offset (before BL!)
		encBL(10),                 // 1: BL boundary
		encMOVZ32(8, 0x980),       // 2: backward candidate after BL (dist 4)
		encNOP(),                  // 3: site.off (ADRP reloc)
		encNOP(),                  // 4: site.off+4 (ADD :lo12: reloc, skipped)
		encADD64Imm(2, 31, 0x950), // 5: SP base (rn=31) -> MUST be excluded!
		encADD64Imm(31, 19, 0x960), // 6: SP dest (rd=31) -> MUST be excluded!
		encADD64Imm(2, 19, 0xa40), // 7: genuine candidate between site.off and next BL
		encBL(10),                 // 8: next BL boundary
		encADD64Imm(2, 19, 0xb00), // 9: next call's offset (after BL!)
	}
	ef := makeBaseDCTestELF(dtInsns, 3, nil)
	cfg, err := ExtractDCOffsets(ef)
	if err != nil {
		t.Fatalf("ExtractDCOffsets failed: %v", err)
	}
	if cfg.OffDCStepChg != 0xa40 {
		t.Fatalf("expected OffDCStepChg=0xa40, got 0x%x", cfg.OffDCStepChg)
	}

	// Case 2: No valid forward candidate before BL, only backward candidate after prev BL
	dtInsnsBack := []uint32{
		encADD64Imm(2, 19, 0x880), // 0: before prev BL -> must be blocked by BL
		encBL(10),                 // 1: prev BL boundary
		encADD64Imm(2, 19, 0x9c0), // 2: dist 8 backward
		encADD64Imm(2, 19, 0xa20), // 3: dist 4 backward (closest!)
		encNOP(),                  // 4: site.off (ADRP reloc)
		encNOP(),                  // 5: site.off+4 (:lo12: reloc)
		encADD64Imm(2, 31, 0x990), // 6: SP base -> excluded
		encBL(10),                 // 7: next BL boundary
		encADD64Imm(2, 19, 0xb40), // 8: after next BL -> must be blocked by BL
	}
	efBack := makeBaseDCTestELF(dtInsnsBack, 4, nil)
	cfgBack, err := ExtractDCOffsets(efBack)
	if err != nil {
		t.Fatalf("ExtractDCOffsets backward case failed: %v", err)
	}
	if cfgBack.OffDCStepChg != 0xa20 {
		t.Fatalf("expected closest backward OffDCStepChg=0xa20, got 0x%x", cfgBack.OffDCStepChg)
	}

	// Case 3: Previous call's offset before BL and next call's offset after BL, nothing inside -> must fail!
	dtInsnsBlocked := []uint32{
		encADD64Imm(2, 19, 0x900), // 0: before prev BL
		encBL(10),                 // 1: prev BL
		encNOP(),                  // 2: site.off
		encNOP(),                  // 3: site.off+4
		encBL(10),                 // 4: next BL
		encADD64Imm(2, 19, 0xb00), // 5: after next BL
	}
	efBlocked := makeBaseDCTestELF(dtInsnsBlocked, 2, nil)
	if cfgBlocked, err := ExtractDCOffsets(efBlocked); err == nil {
		t.Fatalf("expected missing OffDCStepChg when only candidates are across BL, got 0x%x", cfgBlocked.OffDCStepChg)
	}
}

func TestDCCMPMaskRejectsLSL12(t *testing.T) {
	dtInsns := []uint32{
		encNOP(),
		encNOP(),
		encADD64Imm(2, 19, 0xa00),
		encBL(10),
	}

	// Prologue has a bogus CMP W8, #0x29, LSL #12 (sh=1) first, then the genuine CMP W9, #0x29 (sh=0).
	prologue := []uint32{
		encLDRSW(8, 19, 0x600),
		encLDR32(8, 19, 0x410),   // bogus load before LSL #12 CMP
		encCMP32Imm(8, 0x29, 1),  // CMP W8, #0x29, LSL #12 -> MUST NOT MATCH!
		encLDR32(9, 19, 0x480),   // genuine cable_type load
		encCMP32Imm(9, 0x29, 0),  // CMP W9, #0x29 (sh=0) -> MUST MATCH!
		encLDR64(10, 19, 0x200),
	}
	ef := makeBaseDCTestELF(dtInsns, 0, prologue)
	cfg, err := ExtractDCOffsets(ef)
	if err != nil {
		t.Fatalf("ExtractDCOffsets failed: %v", err)
	}
	if cfg.OffCableType != 0x480 {
		t.Fatalf("expected OffCableType=0x480 (skipping LSL #12 CMP at 0x410), got 0x%x", cfg.OffCableType)
	}
}

// --- 3. findDTMppPrefix & findModuleFiles ---

func TestExtractDTNodePrefixAndFindDTMppPrefix(t *testing.T) {
	cases := []struct {
		node string
		want string
	}{
		{"s2miw04_charger@3b", "s2miw04"},
		{"s2miw04-charger@3b", "s2miw04"},
		{"mfc@3b", "mfc"},
		{"p9320_wlc-chg@61", "p9320"},
		{"p9320-wlc_chg@61", "p9320"},
		{"MFC_Charger", "mfc"},
		{"plainnode", "plainnode"},
	}
	for _, tc := range cases {
		if got := extractDTNodePrefix(tc.node); got != tc.want {
			t.Errorf("extractDTNodePrefix(%q) = %q, want %q", tc.node, got, tc.want)
		}
	}

	tmp := t.TempDir()
	nodeDir := filepath.Join(tmp, "i2c@1000", "s2miw04_charger@3b")
	if err := os.MkdirAll(nodeDir, 0755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(nodeDir, "battery,mpp_disable"), []byte{}, 0644); err != nil {
		t.Fatal(err)
	}
	if got := findDTMppPrefixIn(tmp); got != "s2miw04" {
		t.Fatalf("findDTMppPrefixIn() = %q, want %q", got, "s2miw04")
	}
}

func TestFindModuleFilesReturnsAllSortedCandidates(t *testing.T) {
	root1 := filepath.Join(t.TempDir(), "vendor_dlkm")
	root2 := filepath.Join(t.TempDir(), "vendor")
	for _, p := range []string{
		filepath.Join(root1, "s2miw04_z.ko"),
		filepath.Join(root1, "s2miw04_a.ko"),
		filepath.Join(root1, "other.ko"),
		filepath.Join(root1, "s2miw04_not_ko.txt"),
		filepath.Join(root2, "s2miw04_b.ko"),
	} {
		if err := os.MkdirAll(filepath.Dir(p), 0755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte("x"), 0644); err != nil {
			t.Fatal(err)
		}
	}

	got := findModuleFilesIn([]string{root1, root2}, []string{"s2miw04"})
	want := []string{
		filepath.Join(root1, "s2miw04_a.ko"),
		filepath.Join(root1, "s2miw04_z.ko"),
		filepath.Join(root2, "s2miw04_b.ko"),
	}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("findModuleFilesIn() = %v, want %v", got, want)
	}
}

// --- 4. Bounds-safe symbol filtering ---

func TestBoundsSafeSymbolFilteringDoesNotPanic(t *testing.T) {
	secNull := &Section{Idx: 0, Type: shtNull}
	secText := &Section{Idx: 1, Name: ".text", Type: shtProgbits, Data: make([]byte, 6), Size: 6} // non-multiple of 4
	secBss := &Section{Idx: 2, Name: ".bss", Type: shtNobits, Data: nil, Size: 0x100}

	ef := &ELFFile{
		Sections: []*Section{secNull, secText, secBss},
		ByName: map[string]*Section{
			".text": secText,
			".bss":  secBss,
		},
		Symbols: []Symbol{
			{Idx: 0},
			{Idx: 1, Name: "undef_fn", Info: 2, Shndx: 0, Val: 0, Size: 16},
			{Idx: 2, Name: "abs_fn", Info: 2, Shndx: 0xfff1, Val: 0, Size: 16},
			{Idx: 3, Name: "oob_shndx", Info: 2, Shndx: 99, Val: 0, Size: 16},
			{Idx: 4, Name: "bss_fn", Info: 2, Shndx: 2, Val: 0, Size: 16},
			{Idx: 5, Name: "oob_val", Info: 2, Shndx: 1, Val: 100, Size: 8},
			{Idx: 6, Name: "oob_size", Info: 2, Shndx: 1, Val: 4, Size: 8},
			{Idx: 7, Name: "overflow_fn", Info: 2, Shndx: 1, Val: math.MaxUint64 - 4, Size: 16},
			{Idx: 8, Name: "sec_bat_reset_step_charging", Info: 2, Shndx: 1, Val: 0, Size: 6},
			{Idx: 9, Name: "sec_bat_check_dc_step_charging", Info: 2, Shndx: 1, Val: 0, Size: 6},
		},
		SymByName:     make(map[string]Symbol),
		RelasByTarget: make(map[int]map[uint64]Rela),
	}

	for _, s := range ef.Symbols[1:8] {
		if validFuncSym(ef, s) {
			t.Fatalf("expected invalid func sym %+v to be rejected", s)
		}
	}
	if !validFuncSym(ef, ef.Symbols[8]) {
		t.Fatalf("expected valid 6-byte func sym to pass validFuncSym")
	}

	// Must not panic even with malformed symbols and 6-byte trailing non-word-aligned text!
	if _, err := ExtractDCOffsets(ef); err == nil {
		t.Fatalf("expected error from minimal synthetic DC ELF, got nil")
	}
	if _, err := ExtractQi2Offsets(ef, &KernelMeta{}); err == nil {
		t.Fatalf("expected error from minimal synthetic Qi2 ELF, got nil")
	}
}

// --- 5 & 6. Modversions (dual & ext-only), cleanup_module fallback, & embedded template ---

func TestExtractKernelMetaCleanupFallbackAndDualModversions(t *testing.T) {
	// Split neededSyms across __versions (first 2) and __version_ext_crcs/__version_ext_names (last 3)
	crcVals := map[string]uint64{
		"module_layout":            0x11111111,
		"_printk":                  0x22222222,
		"power_supply_get_by_name": 0x33333333,
		"power_supply_get_drvdata": 0x44444444,
		"power_supply_put":         0x55555555,
	}

	var verBuf bytes.Buffer
	for _, name := range neededSyms[:2] {
		entry := make([]byte, 64)
		binary.LittleEndian.PutUint64(entry[0:8], crcVals[name])
		copy(entry[8:64], name)
		verBuf.Write(entry)
	}

	var extCrcBuf bytes.Buffer
	var extNameBuf bytes.Buffer
	for _, name := range neededSyms[2:] {
		var c [4]byte
		binary.LittleEndian.PutUint32(c[:], uint32(crcVals[name]))
		extCrcBuf.Write(c[:])
		extNameBuf.WriteString(name)
		extNameBuf.WriteByte(0)
	}

	// Put both init_module and cleanup_module in .text (NOT .init.text / .exit.text) to exercise fallback matching!
	textData := make([]byte, 32)
	binary.LittleEndian.PutUint32(textData[0:4], 0xaabbccdd)   // InitKCFI at val=4
	binary.LittleEndian.PutUint32(textData[12:16], 0x11223344) // ExitKCFI at val=16

	modinfo := []byte("vermagic=6.12.10 SMP preempt mod_unload modversions aarch64\x00")
	tmData := make([]byte, 0x600)

	secs := []*Section{
		{Idx: 0, Type: shtNull},
		{Idx: 1, Name: ".text", Type: shtProgbits, Data: textData, Size: uint64(len(textData))},
		{Idx: 2, Name: ".modinfo", Type: shtProgbits, Data: modinfo, Size: uint64(len(modinfo))},
		{Idx: 3, Name: ".gnu.linkonce.this_module", Type: shtProgbits, Data: tmData, Size: uint64(len(tmData))},
		{Idx: 4, Name: "__versions", Type: shtProgbits, Data: verBuf.Bytes(), Size: uint64(verBuf.Len())},
		{Idx: 5, Name: "__version_ext_crcs", Type: shtProgbits, Data: extCrcBuf.Bytes(), Size: uint64(extCrcBuf.Len())},
		{Idx: 6, Name: "__version_ext_names", Type: shtProgbits, Data: extNameBuf.Bytes(), Size: uint64(extNameBuf.Len())},
	}
	byName := make(map[string]*Section)
	for _, s := range secs {
		if s.Name != "" {
			byName[s.Name] = s
		}
	}

	ef := &ELFFile{
		Sections: secs,
		ByName:   byName,
		Symbols: []Symbol{
			{Idx: 0},
			{Idx: 1, Name: "init_module", Info: 2, Shndx: 1, Val: 4, Size: 8},
			{Idx: 2, Name: "cleanup_module", Info: 2, Shndx: 1, Val: 16, Size: 8},
		},
		SymByName: make(map[string]Symbol),
		RelasByTarget: map[int]map[uint64]Rela{
			3: {
				0x188: {Offset: 0x188, SymIdx: 1, Type: 257, Addend: 0},
				0x5b8: {Offset: 0x5b8, SymIdx: 2, Type: 257, Addend: 0},
			},
		},
	}

	meta, err := ExtractKernelMeta(ef)
	if err != nil {
		t.Fatalf("ExtractKernelMeta failed: %v", err)
	}
	if meta.InitOff != 0x188 || meta.ExitOff != 0x5b8 {
		t.Fatalf("unexpected init/exit offsets: init=0x%x exit=0x%x", meta.InitOff, meta.ExitOff)
	}
	if !meta.HasKCFI || meta.InitKCFI != 0xaabbccdd || meta.ExitKCFI != 0x11223344 {
		t.Fatalf("unexpected KCFI: has=%v init=0x%x exit=0x%x", meta.HasKCFI, meta.InitKCFI, meta.ExitKCFI)
	}
	if !meta.HasVersions || !meta.HasExtModvers {
		t.Fatalf("expected HasVersions=true and HasExtModvers=true, got %v/%v", meta.HasVersions, meta.HasExtModvers)
	}
	for name, want := range crcVals {
		if got := meta.CRCs[name]; got != want {
			t.Fatalf("CRC[%s] = 0x%x, want 0x%x", name, got, want)
		}
	}
}

func TestPatchTemplateExtModversionsAndEmbeddedQi2Template(t *testing.T) {
	tplRaw, err := tplFS.ReadFile("templates/tpl_qi2_kcfi.ko")
	if err != nil {
		t.Fatalf("read embedded tpl_qi2_kcfi.ko: %v", err)
	}

	// Verify reassembled embedded template has saved_mpp_valid & orig_mpp_disable in .bss
	tplEF, err := ParseELF(tplRaw)
	if err != nil {
		t.Fatalf("ParseELF(tpl_qi2_kcfi.ko): %v", err)
	}
	for _, symName := range []string{"saved_mpp_valid", "orig_mpp_disable", "qi2_cfg", "init_module", "cleanup_module"} {
		if _, ok := tplEF.SymByName[symName]; !ok {
			t.Fatalf("embedded tpl_qi2_kcfi.ko missing expected symbol %q", symName)
		}
	}

	crcVals := map[string]uint64{
		"module_layout":            0x12345678,
		"_printk":                  0x23456789,
		"power_supply_get_by_name": 0x3456789a,
		"power_supply_get_drvdata": 0x456789ab,
		"power_supply_put":         0x56789abc,
	}
	cfg := Qi2Config{
		Magic:         0x464B5132,
		OffPdata:      0x18,
		OffMppDisable: 0x120,
	}

	// Subtest A: Extended-modversions-only target (Linux 6.12+)
	metaExt := &KernelMeta{
		Vermagic:      "6.12.10 SMP preempt mod_unload modversions aarch64",
		TMSize:        0x640,
		InitOff:       0x190,
		ExitOff:       0x5c0,
		HasKCFI:       true,
		InitKCFI:      0xdeadbeef,
		ExitKCFI:      0xcafebabe,
		HasModvers:    true,
		HasVersions:   false,
		HasExtModvers: true,
		CRCs:          crcVals,
	}
	patchedExt, err := PatchTemplate(tplRaw, "qi2_mpp_unlock", "desc", "qi2_cfg", cfg.Bytes(), metaExt)
	if err != nil {
		t.Fatalf("PatchTemplate(ext-only): %v", err)
	}
	efExt, err := ParseELF(patchedExt)
	if err != nil {
		t.Fatalf("ParseELF(patchedExt): %v", err)
	}
	if vs, ok := efExt.ByName["__versions"]; ok && vs.Size != 0 {
		t.Fatalf("expected empty __versions for ext-only target, got size=%d", vs.Size)
	}
	metaRT, err := ExtractKernelMeta(efExt)
	if err != nil {
		t.Fatalf("ExtractKernelMeta(patchedExt): %v", err)
	}
	if !metaRT.HasExtModvers || metaRT.HasVersions {
		t.Fatalf("round-trip flags mismatch: HasVersions=%v HasExtModvers=%v", metaRT.HasVersions, metaRT.HasExtModvers)
	}
	if metaRT.InitOff != 0x190 || metaRT.ExitOff != 0x5c0 {
		t.Fatalf("round-trip init/exit mismatch: init=0x%x exit=0x%x", metaRT.InitOff, metaRT.ExitOff)
	}
	for name, want := range crcVals {
		if got := metaRT.CRCs[name]; got != want {
			t.Fatalf("ext round-trip CRC[%s] = 0x%x, want 0x%x", name, got, want)
		}
	}

	// Subtest B: Dual modversions (both __versions and __version_ext_crcs/__version_ext_names)
	metaBoth := *metaExt
	metaBoth.HasVersions = true
	patchedBoth, err := PatchTemplate(tplRaw, "qi2_mpp_unlock", "desc", "qi2_cfg", cfg.Bytes(), &metaBoth)
	if err != nil {
		t.Fatalf("PatchTemplate(dual): %v", err)
	}
	efBoth, err := ParseELF(patchedBoth)
	if err != nil {
		t.Fatalf("ParseELF(patchedBoth): %v", err)
	}
	metaBothRT, err := ExtractKernelMeta(efBoth)
	if err != nil {
		t.Fatalf("ExtractKernelMeta(patchedBoth): %v", err)
	}
	if !metaBothRT.HasVersions || !metaBothRT.HasExtModvers {
		t.Fatalf("dual round-trip flags mismatch: HasVersions=%v HasExtModvers=%v", metaBothRT.HasVersions, metaBothRT.HasExtModvers)
	}

	// Subtest C: Re-patching a template that ALREADY contains __version_ext_crcs/__version_ext_names
	// updates them in place (no duplicate sections) and clears them when target is classic-only.
	metaClassic := *metaExt
	metaClassic.HasVersions = true
	metaClassic.HasExtModvers = false
	patchedClassicFromExt, err := PatchTemplate(patchedExt, "qi2_mpp_unlock", "desc", "qi2_cfg", cfg.Bytes(), &metaClassic)
	if err != nil {
		t.Fatalf("PatchTemplate(classic from ext): %v", err)
	}
	efClassic, err := ParseELF(patchedClassicFromExt)
	if err != nil {
		t.Fatalf("ParseELF(patchedClassicFromExt): %v", err)
	}
	if cs, ok := efClassic.ByName["__version_ext_crcs"]; !ok || cs.Size != 0 {
		t.Fatalf("expected cleared __version_ext_crcs on classic target, ok=%v size=%v", ok, cs)
	}
	metaClassicRT, err := ExtractKernelMeta(efClassic)
	if err != nil {
		t.Fatalf("ExtractKernelMeta(patchedClassicFromExt): %v", err)
	}
	if !metaClassicRT.HasVersions || metaClassicRT.HasExtModvers {
		t.Fatalf("classic round-trip flags mismatch: HasVersions=%v HasExtModvers=%v", metaClassicRT.HasVersions, metaClassicRT.HasExtModvers)
	}

	// Subtest D: Verify DC embedded templates (kcfi & 5.15) still parse and patch cleanly.
	dcCfg := DCConfig{Magic: 0x464B4443, OffCableType: 0x440, OffDCIout: 0x200}
	for _, tplName := range []string{"templates/tpl_dc_kcfi.ko", "templates/tpl_dc_515.ko"} {
		raw, err := tplFS.ReadFile(tplName)
		if err != nil {
			t.Fatalf("read %s: %v", tplName, err)
		}
		m := metaClassic
		m.Is515CFI = (tplName == "templates/tpl_dc_515.ko")
		out, err := PatchTemplate(raw, "dc_step_unlock", "desc", "dc_cfg", dcCfg.Bytes(), &m)
		if err != nil {
			t.Fatalf("PatchTemplate(%s): %v", tplName, err)
		}
		if _, err := ParseELF(out); err != nil {
			t.Fatalf("ParseELF(patched %s): %v", tplName, err)
		}
	}
}
