package main

import (
	"bytes"
	"encoding/binary"
	"errors"
	"fmt"
	"strings"
)

func buildVersions(crcs map[string]uint64) []byte {
	buf := make([]byte, len(neededSyms)*64)
	for i, name := range neededSyms {
		off := i * 64
		binary.LittleEndian.PutUint64(buf[off:off+8], crcs[name])
		copy(buf[off+8:off+64], name)
	}
	return buf
}

func buildExtVersions(crcs map[string]uint64) ([]byte, []byte) {
	crcBuf := make([]byte, len(neededSyms)*4)
	var nameBuf bytes.Buffer
	for i, name := range neededSyms {
		binary.LittleEndian.PutUint32(crcBuf[i*4:(i+1)*4], uint32(crcs[name]))
		nameBuf.WriteString(name)
		nameBuf.WriteByte(0)
	}
	return crcBuf, nameBuf.Bytes()
}

func appendSection(ef *ELFFile, name string, shType uint32, flags, align uint64, data []byte) (*Section, error) {
	eShstrndx := int(binary.LittleEndian.Uint16(ef.Header[62:64]))
	if eShstrndx <= 0 || eShstrndx >= len(ef.Sections) {
		return nil, errors.New("invalid shstrtab index")
	}
	shstr := ef.Sections[eShstrndx]
	if len(shstr.Data) == 0 || shstr.Data[len(shstr.Data)-1] != 0 {
		shstr.Data = append(shstr.Data, 0)
	}
	nameOff := uint32(len(shstr.Data))
	shstr.Data = append(shstr.Data, []byte(name)...)
	shstr.Data = append(shstr.Data, 0)
	shstr.Size = uint64(len(shstr.Data))

	sec := &Section{
		Idx:     len(ef.Sections),
		Name:    name,
		NameOff: nameOff,
		Type:    shType,
		Flags:   flags,
		Align:   align,
		Data:    data,
		Size:    uint64(len(data)),
	}
	ef.Sections = append(ef.Sections, sec)
	ef.ByName[name] = sec
	return sec, nil
}

func buildModinfo(name, desc, vermagic string) []byte {
	var b bytes.Buffer
	entries := []string{
		"license=GPL",
		"author=@爱丽数码",
		"description=" + desc,
		"name=" + name,
		"vermagic=" + vermagic,
		"intree=Y",
		"depends=",
	}
	for _, e := range entries {
		b.WriteString(e)
		b.WriteByte(0)
	}
	return b.Bytes()
}

func alignUp(v, align uint64) uint64 {
	if align <= 1 {
		return v
	}
	return (v + align - 1) &^ (align - 1)
}

func PatchTemplate(tplRaw []byte, modName, desc, cfgSym string, cfgBytes []byte, meta *KernelMeta) ([]byte, error) {
	ef, err := ParseELF(tplRaw)
	if err != nil {
		return nil, fmt.Errorf("parse template: %w", err)
	}

	// 1. Update .rodata config struct
	rodata, ok := ef.ByName[".rodata"]
	if !ok {
		return nil, errors.New("template missing .rodata")
	}
	symCfg, ok := ef.SymByName[cfgSym]
	if !ok || int(symCfg.Shndx) != rodata.Idx {
		return nil, fmt.Errorf("template missing %s in .rodata", cfgSym)
	}
	if int(symCfg.Val)+len(cfgBytes) > len(rodata.Data) {
		return nil, errors.New("cfg struct exceeds .rodata")
	}
	copy(rodata.Data[symCfg.Val:], cfgBytes)

	// 2. Update KCFI pre-words in .init.text and .exit.text
	if !meta.Is515CFI {
		initK := uint32(0xd503201f) // NOP if target kernel has no KCFI
		exitK := uint32(0xd503201f)
		if meta.HasKCFI {
			initK = meta.InitKCFI
			exitK = meta.ExitKCFI
		}
		if sec, ok := ef.ByName[".init.text"]; ok && len(sec.Data) >= 4 {
			binary.LittleEndian.PutUint32(sec.Data[:4], initK)
		}
		if sec, ok := ef.ByName[".exit.text"]; ok && len(sec.Data) >= 4 {
			binary.LittleEndian.PutUint32(sec.Data[:4], exitK)
		}
	}

	// 3. Update __versions and/or Linux 6.12+ __version_ext_crcs / __version_ext_names
	const shfAlloc = uint64(0x2)
	if vs, ok := ef.ByName["__versions"]; ok {
		if meta.HasModvers && (meta.HasVersions || !meta.HasExtModvers) {
			vs.Data = buildVersions(meta.CRCs)
			vs.Flags |= shfAlloc
		} else {
			vs.Data = nil
			vs.Flags &^= shfAlloc
		}
		vs.Size = uint64(len(vs.Data))
	}
	if meta.HasModvers && meta.HasExtModvers {
		extCrcs, extNames := buildExtVersions(meta.CRCs)
		if cs, ok := ef.ByName["__version_ext_crcs"]; ok {
			cs.Data = extCrcs
			cs.Size = uint64(len(extCrcs))
			cs.Flags |= shfAlloc
		} else if _, err := appendSection(ef, "__version_ext_crcs", shtProgbits, shfAlloc, 4, extCrcs); err != nil {
			return nil, err
		}
		if ns, ok := ef.ByName["__version_ext_names"]; ok {
			ns.Data = extNames
			ns.Size = uint64(len(extNames))
			ns.Flags |= shfAlloc
		} else if _, err := appendSection(ef, "__version_ext_names", shtProgbits, shfAlloc, 1, extNames); err != nil {
			return nil, err
		}
	} else {
		if cs, ok := ef.ByName["__version_ext_crcs"]; ok {
			cs.Data = nil
			cs.Size = 0
			cs.Flags &^= shfAlloc
		}
		if ns, ok := ef.ByName["__version_ext_names"]; ok {
			ns.Data = nil
			ns.Size = 0
			ns.Flags &^= shfAlloc
		}
	}

	// 4. Update .gnu.linkonce.this_module size + __this_module symbol st_size + reloc offsets
	tm, ok := ef.ByName[".gnu.linkonce.this_module"]
	if !ok {
		return nil, errors.New("template missing .gnu.linkonce.this_module")
	}
	tmBuf := make([]byte, meta.TMSize)
	if len(modName) >= 56 {
		return nil, errors.New("module name too long")
	}
	copy(tmBuf[0x18:], modName)
	tm.Data = tmBuf
	tm.Size = meta.TMSize

	var symtab *Section
	for _, s := range ef.Sections {
		if s.Type == shtSymtab {
			symtab = s
			break
		}
	}
	for _, sym := range ef.Symbols {
		if sym.Name == "__this_module" {
			off := sym.Idx * 24
			binary.LittleEndian.PutUint64(symtab.Data[off+16:off+24], meta.TMSize)
			break
		}
	}

	for _, s := range ef.Sections {
		if s.Type == shtRela && int(s.Info) == tm.Idx {
			for off := 0; off+24 <= len(s.Data); off += 24 {
				rInfo := binary.LittleEndian.Uint64(s.Data[off+8 : off+16])
				symIdx := int(rInfo >> 32)
				if symIdx >= len(ef.Symbols) {
					continue
				}
				sym := ef.Symbols[symIdx]
				secName := ""
				if sym.Shndx > 0 && sym.Shndx < shnLoReserve && int(sym.Shndx) < len(ef.Sections) {
					secName = ef.Sections[sym.Shndx].Name
				}
				if secName == ".init.text" || strings.Contains(sym.Name, "init") {
					binary.LittleEndian.PutUint64(s.Data[off:off+8], meta.InitOff)
				} else if secName == ".exit.text" || strings.Contains(sym.Name, "exit") || strings.Contains(sym.Name, "cleanup") {
					binary.LittleEndian.PutUint64(s.Data[off:off+8], meta.ExitOff)
				}
			}
		}
	}

	// 5. Update .modinfo
	if mi, ok := ef.ByName[".modinfo"]; ok {
		mi.Data = buildModinfo(modName, desc, meta.Vermagic)
		mi.Size = uint64(len(mi.Data))
	}

	// 6. Update .note.gnu.property & .note.Linux verbatim from target
	if np, ok := ef.ByName[".note.gnu.property"]; ok && len(meta.NoteProperty) > 0 {
		np.Data = append([]byte(nil), meta.NoteProperty...)
		np.Size = uint64(len(np.Data))
	}
	if nl, ok := ef.ByName[".note.Linux"]; ok && len(meta.NoteLinux) > 0 {
		nl.Data = append([]byte(nil), meta.NoteLinux...)
		nl.Size = uint64(len(nl.Data))
	}

	// 7. Re-layout sections & write ELF64 ET_REL
	var out bytes.Buffer
	out.Write(ef.Header[:])

	for i, s := range ef.Sections {
		if i == 0 || s.Type == shtNull {
			s.Offset = 0
			continue
		}
		if s.Type == shtNobits {
			s.Offset = uint64(out.Len())
			continue
		}
		cur := uint64(out.Len())
		aligned := alignUp(cur, s.Align)
		if aligned > cur {
			out.Write(make([]byte, aligned-cur))
		}
		s.Offset = aligned
		s.Size = uint64(len(s.Data))
		out.Write(s.Data)
	}

	shOff := alignUp(uint64(out.Len()), 8)
	if shOff > uint64(out.Len()) {
		out.Write(make([]byte, shOff-uint64(out.Len())))
	}
	for _, s := range ef.Sections {
		var sh [64]byte
		binary.LittleEndian.PutUint32(sh[0:4], s.NameOff)
		binary.LittleEndian.PutUint32(sh[4:8], s.Type)
		binary.LittleEndian.PutUint64(sh[8:16], s.Flags)
		binary.LittleEndian.PutUint64(sh[16:24], s.Addr)
		binary.LittleEndian.PutUint64(sh[24:32], s.Offset)
		binary.LittleEndian.PutUint64(sh[32:40], s.Size)
		binary.LittleEndian.PutUint32(sh[40:44], s.Link)
		binary.LittleEndian.PutUint32(sh[44:48], s.Info)
		binary.LittleEndian.PutUint64(sh[48:56], s.Align)
		binary.LittleEndian.PutUint64(sh[56:64], s.EntSize)
		out.Write(sh[:])
	}

	res := out.Bytes()
	binary.LittleEndian.PutUint64(res[40:48], shOff)
	binary.LittleEndian.PutUint16(res[60:62], uint16(len(ef.Sections)))
	return res, nil
}
