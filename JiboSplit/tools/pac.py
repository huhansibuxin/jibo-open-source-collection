#!/usr/bin/env python3
import struct
import sys

from fixups import Fixups, Slice, slices

ISA_SYMBOLS = ('__NSConcreteStackBlock', '__NSConcreteGlobalBlock')
GOT_SECTIONS = ('__DATA_CONST.__got', '__DATA_CONST.__auth_got',
                '__DATA.__got', '__DATA.__auth_got')


def is_pacda(w):
    return (w & 0xFFFFFC00) == 0xDAC10800


def is_pacia(w):
    return (w & 0xFFFFFC00) == 0xDAC10000


def is_movk_isa_discriminator(w, reg):
    return ((w & 0xFF800000) == 0xF2800000 and ((w >> 21) & 3) == 3
            and ((w >> 5) & 0xFFFF) == 0x6AE1 and (w & 0x1F) == reg)


def sign_extend(value, bits):
    return value - (1 << bits) if value & (1 << (bits - 1)) else value


def isa_load_sites(words, text_addr, got_slots):
    sites = []
    for i, w in enumerate(words):
        addr = text_addr + 4 * i
        target = None
        reg = w & 0x1F
        if (w & 0xFF000000) == 0x58000000:
            target = addr + sign_extend((w >> 5) & 0x7FFFF, 19) * 4
        elif (w & 0x9F000000) == 0x90000000 and i + 1 < len(words):
            page = (addr & ~0xFFF) + sign_extend(
                (((w >> 5) & 0x7FFFF) << 2) | ((w >> 29) & 3), 21) * 0x1000
            w2 = words[i + 1]
            if ((w2 & 0xFFC00000) == 0xF9400000
                    and ((w2 >> 5) & 0x1F) == reg):
                target = page + ((w2 >> 10) & 0xFFF) * 8
                reg = w2 & 0x1F
                addr += 4
        if target in got_slots:
            sites.append((addr, reg, got_slots[target]))
    return sites


def check(path):
    data = open(path, 'rb').read()
    failures = []
    for arch, off, _sz, _cs in slices(data):
        if arch != 'arm64e':
            continue
        sl = Slice(data, off, arch)
        text = sl.sections['__TEXT.__text']
        words = struct.unpack_from('<%dI' % (text['size'] // 4),
                                   data, off + text['offset'])
        fixups = Fixups(path, arch)
        got_slots = {s['addr']: s['symbol'] for s in fixups.slots
                     if s.get('symbol') in ISA_SYMBOLS
                     and s.get('section') in GOT_SECTIONS}
        pacda = sum(1 for w in words if is_pacda(w))
        pacia = sum(1 for w in words if is_pacia(w))
        sites = isa_load_sites(words, text['addr'], got_slots)
        unsigned = []
        for addr, reg, symbol in sites:
            idx = (addr - text['addr']) // 4
            signed = False
            isa_regs = {reg}
            for j in range(idx + 1, min(idx + 25, len(words))):
                w = words[j]
                if (w & 0xFFE0FC00) == 0xAA0003E0:
                    if ((w >> 16) & 0x1F) in isa_regs:
                        isa_regs.add(w & 0x1F)
                if is_pacda(w) and (w & 0x1F) in isa_regs:
                    disc = (w >> 5) & 0x1F
                    signed = any(is_movk_isa_discriminator(words[k], disc)
                                 for k in range(max(idx, j - 4), j))
                    break
            if not signed:
                unsigned.append((addr, symbol))
        bad_schema = []
        for i, w in enumerate(words):
            if is_pacda(w):
                disc = (w >> 5) & 0x1F
                if not any(is_movk_isa_discriminator(words[k], disc)
                           for k in range(max(0, i - 4), i)):
                    bad_schema.append(text['addr'] + 4 * i)
        print(f'{path} [{arch}]: block-isa loads={len(sites)} '
              f'pacda={pacda} pacia={pacia} '
              f'loads-without-nearby-pacda={len(unsigned)} '
              f'bad-schema={len(bad_schema)}')
        for addr, symbol in unsigned:
            print(f'  note: block isa load at {addr:#x} ({symbol}) has '
                  'no pacda within 24 instructions (hoisted load?)')
        for addr in bad_schema:
            print(f'  FAIL: pacda at {addr:#x} without 0x6ae1 '
                  'discriminator')
            failures.append((path, addr))
        if pacda < len(sites):
            print(f'  FAIL: pacda ({pacda}) < block-isa loads '
                  f'({len(sites)}): runtime block isa signing is missing')
            failures.append((path, None))
    return failures


def main(argv):
    failures = []
    for path in argv[1:]:
        failures.extend(check(path))
    if failures:
        print('pac: FAIL')
        return 1
    print('pac: PASS')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
