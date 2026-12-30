package main

import (
	"bytes"
	"encoding/binary"
	"errors"
	"fmt"
	"sort"
	"strings"
)

const (
	emAArch64 = 183
	etRel     = 1

	shtNull     = 0
	shtProgbits = 1
	shtSymtab   = 2
	shtStrtab   = 3
	shtRela     = 4
	shtNobits   = 8

	shnLoReserve = 0xff00

	rAArch64AdrPrelPgHi21 = 275
	rAArch64AddAbsLo12Nc  = 277
)

type Section struct {
	Idx       int
	Name      string
	NameOff   uint32
	Type      uint32
	Flags     uint64
	Addr      uint64
	Offset    uint64
	Size      uint64
	Link      uint32
	Info      uint32
	Align     uint64
	EntSize   uint64
	Data      []byte
}

type Symbol struct {
	Idx   int
	Name  string
	Info  uint8
	Other uint8
	Shndx uint16
	Val   uint64
	Size  uint64
}

type Rela struct {
	Offset uint64
	SymIdx uint32
	Type   uint32
	Addend int64
}

type ELFFile struct {
	Header   [64]byte
	Sections []*Section
	ByName   map[string]*Section
	Symbols  []Symbol
	SymByName map[string]Symbol
	RelasByTarget map[int]map[uint64]Rela
}

type KernelMeta struct {
	Vermagic     string
	TMSize       uint64
	InitOff      uint64
	ExitOff      uint64
	Is515CFI     bool
	InitKCFI      uint32
	ExitKCFI      uint32
	HasKCFI       bool
	HasModvers    bool
	HasVersions   bool
	HasExtModvers bool
	CRCs          map[string]uint64
	NoteProperty  []byte
	NoteLinux     []byte
}

func validDataSection(ef *ELFFile, shndx uint16) (*Section, bool) {
	if shndx == 0 || shndx >= shnLoReserve || int(shndx) >= len(ef.Sections) {
		return nil, false
	}
	sec := ef.Sections[shndx]
	if sec == nil || sec.Type == shtNobits {
		return nil, false
	}
	return sec, true
}

func validFuncSym(ef *ELFFile, s Symbol) bool {
	if (s.Info&0xf) != 2 || s.Size == 0 {
		return false
	}
	sec, ok := validDataSection(ef, s.Shndx)
	if !ok {
		return false
	}
	secLen := uint64(len(sec.Data))
	return s.Val <= secLen && s.Size <= secLen-s.Val
}

var neededSyms = []string{
	"module_layout",
	"_printk",
	"power_supply_get_by_name",
	"power_supply_get_drvdata",
	"power_supply_put",
}

func ParseELF(raw []byte) (*ELFFile, error) {
	if len(raw) < 64 || !bytes.Equal(raw[:4], []byte{0x7f, 'E', 'L', 'F'}) {
		return nil, errors.New("not an ELF file")
	}
	if raw[4] != 2 || raw[5] != 1 { // ELFCLASS64, ELFDATA2LSB
		return nil, errors.New("not ELF64 little-endian")
	}
	eType := binary.LittleEndian.Uint16(raw[16:18])
	eMachine := binary.LittleEndian.Uint16(raw[18:20])
	if eType != etRel || eMachine != emAArch64 {
		return nil, fmt.Errorf("unexpected ELF type=%d machine=%d", eType, eMachine)
	}
	eShoff := binary.LittleEndian.Uint64(raw[40:48])
	eShentsize := binary.LittleEndian.Uint16(raw[58:60])
	eShnum := binary.LittleEndian.Uint16(raw[60:62])
	eShstrndx := binary.LittleEndian.Uint16(raw[62:64])
	if eShentsize < 64 || eShnum == 0 || int(eShstrndx) >= int(eShnum) {
		return nil, errors.New("invalid section header table")
	}
	shSize := uint64(eShnum) * uint64(eShentsize)
	if eShoff > uint64(len(raw)) || shSize > uint64(len(raw))-eShoff {
		return nil, errors.New("truncated section headers")
	}

	ef := &ELFFile{
		ByName:        make(map[string]*Section),
		SymByName:     make(map[string]Symbol),
		RelasByTarget: make(map[int]map[uint64]Rela),
	}
	copy(ef.Header[:], raw[:64])

	for i := 0; i < int(eShnum); i++ {
		off := int(eShoff) + i*int(eShentsize)
		sec := &Section{
			Idx:     i,
			NameOff: binary.LittleEndian.Uint32(raw[off : off+4]),
			Type:    binary.LittleEndian.Uint32(raw[off+4 : off+8]),
			Flags:   binary.LittleEndian.Uint64(raw[off+8 : off+16]),
			Addr:    binary.LittleEndian.Uint64(raw[off+16 : off+24]),
			Offset:  binary.LittleEndian.Uint64(raw[off+24 : off+32]),
			Size:    binary.LittleEndian.Uint64(raw[off+32 : off+40]),
			Link:    binary.LittleEndian.Uint32(raw[off+40 : off+44]),
			Info:    binary.LittleEndian.Uint32(raw[off+44 : off+48]),
			Align:   binary.LittleEndian.Uint64(raw[off+48 : off+56]),
			EntSize: binary.LittleEndian.Uint64(raw[off+56 : off+64]),
		}
		if sec.Type != shtNobits && sec.Size > 0 {
			if sec.Offset > uint64(len(raw)) || sec.Size > uint64(len(raw))-sec.Offset {
				return nil, fmt.Errorf("section %d truncated", i)
			}
			sec.Data = append([]byte(nil), raw[sec.Offset:sec.Offset+sec.Size]...)
		}
		ef.Sections = append(ef.Sections, sec)
	}

	shstr := ef.Sections[eShstrndx].Data
	for _, s := range ef.Sections {
		s.Name = readCStr(shstr, int(s.NameOff))
		if _, exists := ef.ByName[s.Name]; !exists {
			ef.ByName[s.Name] = s
		}
	}

	var symtab *Section
	for _, s := range ef.Sections {
		if s.Type == shtSymtab {
			symtab = s
			break
		}
	}
	if symtab == nil || int(symtab.Link) >= len(ef.Sections) {
		return nil, errors.New("missing symtab")
	}
	strdata := ef.Sections[symtab.Link].Data
	numSyms := len(symtab.Data) / 24
	ef.Symbols = make([]Symbol, numSyms)
	for i := 0; i < numSyms; i++ {
		b := symtab.Data[i*24 : (i+1)*24]
		sym := Symbol{
			Idx:   i,
			Name:  readCStr(strdata, int(binary.LittleEndian.Uint32(b[0:4]))),
			Info:  b[4],
			Other: b[5],
			Shndx: binary.LittleEndian.Uint16(b[6:8]),
			Val:   binary.LittleEndian.Uint64(b[8:16]),
			Size:  binary.LittleEndian.Uint64(b[16:24]),
		}
		ef.Symbols[i] = sym
		if sym.Name != "" {
			if _, ok := ef.SymByName[sym.Name]; !ok {
				ef.SymByName[sym.Name] = sym
			}
		}
	}

	for _, s := range ef.Sections {
		if s.Type == shtRela {
			target := int(s.Info)
			m := ef.RelasByTarget[target]
			if m == nil {
				m = make(map[uint64]Rela)
				ef.RelasByTarget[target] = m
			}
			for off := 0; off+24 <= len(s.Data); off += 24 {
				rOff := binary.LittleEndian.Uint64(s.Data[off : off+8])
				rInfo := binary.LittleEndian.Uint64(s.Data[off+8 : off+16])
				rAdd := int64(binary.LittleEndian.Uint64(s.Data[off+16 : off+24]))
				m[rOff] = Rela{
					Offset: rOff,
					SymIdx: uint32(rInfo >> 32),
					Type:   uint32(rInfo & 0xffffffff),
					Addend: rAdd,
				}
			}
		}
	}
	return ef, nil
}

func readCStr(b []byte, off int) string {
	if off < 0 || off >= len(b) {
		return ""
	}
	end := bytes.IndexByte(b[off:], 0)
	if end < 0 {
		return string(b[off:])
	}
	return string(b[off : off+end])
}

func ExtractKernelMeta(ef *ELFFile) (*KernelMeta, error) {
	meta := &KernelMeta{
		CRCs: make(map[string]uint64),
	}

	modinfo, ok := ef.ByName[".modinfo"]
	if !ok {
		return nil, errors.New("missing .modinfo")
	}
	for _, item := range bytes.Split(modinfo.Data, []byte{0}) {
		if bytes.HasPrefix(item, []byte("vermagic=")) {
			meta.Vermagic = string(item[9:])
			break
		}
	}
	if meta.Vermagic == "" || !strings.Contains(meta.Vermagic, "aarch64") {
		return nil, fmt.Errorf("invalid vermagic: %q", meta.Vermagic)
	}
	meta.HasModvers = strings.Contains(meta.Vermagic, "modversions")

	tm, ok := ef.ByName[".gnu.linkonce.this_module"]
	if !ok || tm.Size < 0x200 || tm.Size > 0x1000 {
		return nil, errors.New("invalid .gnu.linkonce.this_module")
	}
	meta.TMSize = tm.Size

	tmRelas := ef.RelasByTarget[tm.Idx]
	tmOffs := make([]uint64, 0, len(tmRelas))
	for rOff := range tmRelas {
		tmOffs = append(tmOffs, rOff)
	}
	sort.Slice(tmOffs, func(i, j int) bool { return tmOffs[i] < tmOffs[j] })

	var initSym, exitSym *Symbol
	var initAdd, exitAdd int64
	var hasInitOff, hasExitOff bool
	var initExact, exitExact bool
	for _, rOff := range tmOffs {
		r := tmRelas[rOff]
		if int(r.SymIdx) >= len(ef.Symbols) {
			continue
		}
		sym := ef.Symbols[r.SymIdx]
		secName := ""
		if sym.Shndx > 0 && sym.Shndx < shnLoReserve && int(sym.Shndx) < len(ef.Sections) {
			secName = ef.Sections[sym.Shndx].Name
		}
		if secName == ".init.text" || (!initExact && strings.Contains(sym.Name, "init")) {
			meta.InitOff = rOff
			hasInitOff = true
			initExact = (secName == ".init.text")
			s := sym
			initSym = &s
			initAdd = r.Addend
		} else if secName == ".exit.text" || (!exitExact && (strings.Contains(sym.Name, "exit") || strings.Contains(sym.Name, "cleanup"))) {
			meta.ExitOff = rOff
			hasExitOff = true
			exitExact = (secName == ".exit.text")
			s := sym
			exitSym = &s
			exitAdd = r.Addend
		}
	}
	if !hasInitOff || !hasExitOff {
		return nil, errors.New("failed to locate init/exit offsets in this_module")
	}

	if _, hasCfi := ef.SymByName["__cfi_check"]; hasCfi {
		meta.Is515CFI = true
	} else if initSym != nil && exitSym != nil {
		isec, okI := validDataSection(ef, initSym.Shndx)
		esec, okE := validDataSection(ef, exitSym.Shndx)
		if okI && okE {
			io := int64(initSym.Val) + initAdd
			eo := int64(exitSym.Val) + exitAdd
			if io >= 4 && io <= int64(len(isec.Data)) && eo >= 4 && eo <= int64(len(esec.Data)) {
				meta.InitKCFI = binary.LittleEndian.Uint32(isec.Data[io-4 : io])
				meta.ExitKCFI = binary.LittleEndian.Uint32(esec.Data[eo-4 : eo])
				meta.HasKCFI = true
			}
		}
	}

	// Parse both __versions and Linux 6.12+ __version_ext_crcs / __version_ext_names
	if vs, ok := ef.ByName["__versions"]; ok && len(vs.Data) > 0 {
		meta.HasVersions = true
		for i := 0; i+64 <= len(vs.Data); i += 64 {
			crc := binary.LittleEndian.Uint64(vs.Data[i : i+8])
			name := readCStr(vs.Data[i+8:i+64], 0)
			if name != "" {
				meta.CRCs[name] = crc
			}
		}
	}
	if cs, okC := ef.ByName["__version_ext_crcs"]; okC && len(cs.Data) > 0 {
		if ns, okN := ef.ByName["__version_ext_names"]; okN && len(ns.Data) > 0 {
			meta.HasExtModvers = true
			names := bytes.Split(ns.Data, []byte{0})
			idx := 0
			for i := 0; i+4 <= len(cs.Data) && idx < len(names); i += 4 {
				crc := uint64(binary.LittleEndian.Uint32(cs.Data[i : i+4]))
				name := string(names[idx])
				idx++
				if name != "" {
					if _, exists := meta.CRCs[name]; !exists {
						meta.CRCs[name] = crc
					}
				}
			}
		}
	}

	if meta.HasModvers {
		for _, req := range neededSyms {
			if _, ok := meta.CRCs[req]; !ok {
				return nil, fmt.Errorf("missing symbol CRC for %s", req)
			}
		}
	}

	if np, ok := ef.ByName[".note.gnu.property"]; ok {
		meta.NoteProperty = append([]byte(nil), np.Data...)
	}
	if nl, ok := ef.ByName[".note.Linux"]; ok {
		meta.NoteLinux = append([]byte(nil), nl.Data...)
	}

	return meta, nil
}
