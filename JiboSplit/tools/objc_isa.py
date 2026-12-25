#!/usr/bin/env python3
import struct, sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from fixups import Fixups, CONSTANT_ISA_SYMBOLS, CONSTANT_ISA_SECTIONS

ISA_DIVERSITY = 0x6AE1
SUPER_DIVERSITY = 0xB5AB

def slices(data):
    if data[:4] == b'\xca\xfe\xba\xbe':
        n = struct.unpack('>I', data[4:8])[0]
        for i in range(n):
            ct, cs, off, sz, al = struct.unpack('>IIIII', data[8+i*20:28+i*20])
            yield ('arm64e' if cs & 0x80000002 else 'arm64'), off, sz
    else:
        yield 'thin', 0, len(data)

def sections_and_segments(data, base):
    ncmds = struct.unpack_from('<I', data, base+16)[0]
    p = base + 32
    secs, segs = {}, []
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from('<II', data, p)
        if cmd == 0x19:
            vmaddr, vmsize, fileoff, filesize = struct.unpack_from('<QQQQ', data, p+24)
            nsects = struct.unpack_from('<I', data, p+64)[0]
            segs.append((vmaddr, vmsize, fileoff, filesize))
            sp = p + 72
            for _ in range(nsects):
                sect = data[sp:sp+16].split(b'\0')[0].decode()
                seg = data[sp+16:sp+32].split(b'\0')[0].decode()
                addr, size, offset = struct.unpack_from('<QQI', data, sp+32)
                secs[f'{seg}.{sect}'] = (addr, size, offset)
                sp += 80
        p += cmdsize
    return secs, segs

def va2off(segs, base, va):
    va &= 0x0000ffffffffffff
    for vmaddr, vmsize, fileoff, filesize in segs:
        if vmaddr <= va < vmaddr + max(vmsize, filesize):
            return base + fileoff + (va - vmaddr)
    return None

def auth_form(raw, diversity):
    if raw >> 63:
        return raw, False
    bind = (raw >> 62) & 1
    if bind:
        addend = (raw >> 32) & 0x7ffff
        assert addend == 0, f'plain bind with addend {addend:#x} cannot be AUTH-rewritten inline'
    else:
        assert raw & ((1 << 43) - 1) < (1 << 32) and (raw >> 43) & 0xff == 0, \
            'plain rebase target does not fit AUTH rebase form'
    return raw | (1 << 63) | (diversity << 32) | (1 << 48) | (2 << 49), True

def fix(path):
    data = bytearray(Path(path).read_bytes())
    changed = 0
    for arch, base, sz in slices(data):
        if arch != 'arm64e':
            continue
        secs, segs = sections_and_segments(data, base)
        cl = secs.get('__DATA_CONST.__objc_classlist')
        if not cl:
            continue
        addr, size, offset = cl
        class_vas = []
        for i in range(size // 8):
            raw = struct.unpack_from('<Q', data, base+offset+i*8)[0]
            class_vas.append(raw & 0xffffffff)
        targets = list(class_vas)
        for va in class_vas:
            o = va2off(segs, base, va)
            if o is not None:
                isa = struct.unpack_from('<Q', data, o)[0]
                targets.append(isa & 0xffffffff)
        for va in targets:
            o = va2off(segs, base, va)
            if o is None:
                continue
            for slot, diversity in ((0, ISA_DIVERSITY), (8, SUPER_DIVERSITY)):
                raw = struct.unpack_from('<Q', data, o+slot)[0]
                new, did = auth_form(raw, diversity)
                if did:
                    struct.pack_into('<Q', data, o+slot, new)
                    changed += 1
    fixups = Fixups(path, 'arm64e')
    const_changed = 0
    for slot in fixups.slots:
        if slot['category'] not in ('cfstring.isa', 'constant_object.isa'):
            continue
        if slot['auth']:
            assert slot['diversity'] == ISA_DIVERSITY and slot['key'] == 2 \
                and slot['addrDiv'] == 1, f"unexpected isa signing schema at {slot['addr']:#x}: {slot}"
            continue
        for arch, base, sz in slices(data):
            if arch != 'arm64e':
                continue
            secs, segs = sections_and_segments(data, base)
            o = va2off(segs, base, slot['addr'])
            assert o is not None, f"cannot locate slot {slot['addr']:#x}"
            raw = struct.unpack_from('<Q', data, o)[0]
            assert raw == slot['raw'], 'slot changed'
            new, did = auth_form(raw, ISA_DIVERSITY)
            if did:
                struct.pack_into('<Q', data, o, new)
                const_changed += 1
            break
    changed += const_changed
    if changed:
        Path(path).write_bytes(data)
    after = Fixups(path, 'arm64e')
    bad = [s for s in after.slots
           if s['category'] in ('cfstring.isa', 'constant_object.isa',
                                'class.isa', 'metaclass.isa',
                                'class.superclass', 'metaclass.superclass')
           and not s['auth']]
    assert not bad, f'plain isa/superclass slots remain: {bad}'
    print(f'{path}: rewrote {changed} isa/superclass/constant-object-isa slots to AUTH form '
          f'({const_changed} constant-object isa)')
    return changed

if __name__ == '__main__':
    for p in sys.argv[1:]:
        fix(p)
