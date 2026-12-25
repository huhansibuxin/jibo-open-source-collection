#!/usr/bin/env python3
"""macho_sig.py — 直接解析 Mach-O 的代码签名结构（不依赖 codesign 文本输出）

为什么不用 codesign -dvvv 的文本：
  不同 Xcode 版本的措辞会变（"Executable Segment" 行有时没有），用正则容易漏检。
  这里直接读 LC_CODE_SIGNATURE → SuperBlob → CodeDirectory 的二进制字段。

arm64 与 arm64e 的 cputype 都是 0x0100000c，区别在 cpusubtype：
  arm64  = 0x00000000
  arm64e = 0x80000002   （低 8 位 = 2 是 ABI；bit31 是 capability 标志）
  坑：必须按无符号读 cpusubtype。若按有符号读会得到 -2147483646，
  再做 ~CPU_SUBTYPE_CAPABILITY_MASK 之类的按位运算就全错，
  会把真正的 arm64e 判成 arm64。这里统一用无符号 + 低 8 位比较。

segment_command_64 布局：
  cmd(4) cmdsize(4) segname(16) vmaddr(8) vmsize(8) fileoff(8)
  filesize(8) maxprot(4) initprot(4) nsects(4) flags(4)

CodeDirectory（大端）关键偏移：
  0 magic  4 length  8 version  12 flags
  16 hashOffset 20 identOffset 24 nSpecialSlots 28 nCodeSlots 32 codeLimit
  36 hashSize 37 hashType 38 platform 39 pageSize(log2)
  44 scatterOffset(v>=0x20100) 48 teamOffset(v>=0x20200)
  56 codeLimit64(v>=0x20300) 64 execSegBase(u64) 72 execSegLimit(u64) 80 execSegFlags(u64)
"""
import struct

LC_SEGMENT_64 = 0x19
LC_CODE_SIGNATURE = 0x1d
CSMAGIC_CODEDIRECTORY = 0xfade0c02
CSMAGIC_EMBEDDED_SIGNATURE = 0xfade0cc0

CPU_TYPE_ARM64 = 0x0100000c
CPU_SUBTYPE_ARM64E = 2


def slices(data):
    """把 fat 或 thin Mach-O 拆成 [(cpu, subtype, offset, size)]（全部无符号）"""
    magic = struct.unpack_from('>I', data, 0)[0]
    if magic in (0xcafebabe, 0xcafebabf):
        n = struct.unpack_from('>I', data, 4)[0]
        out = []
        for i in range(n):
            if magic == 0xcafebabe:
                cpu, sub, off, size, _al = struct.unpack_from('>IIIII', data, 8 + i * 20)
            else:
                cpu, sub, off, size, _al = struct.unpack_from('>IIQQI', data, 8 + i * 32)
            out.append((cpu, sub, off, size))
        return out
    if magic not in (0xcffaedfe, 0xfeedfacf):
        return []
    cpu, sub = struct.unpack_from('<II', data, 4)
    return [(cpu, sub, 0, len(data))]


def arch_name(cpu, sub):
    if cpu != CPU_TYPE_ARM64:
        return hex(cpu & 0xffffffff)
    # 只比较低 8 位：bit31（0x80000000）是 capability 位，不是 ABI 标识
    if (sub & 0xff) == CPU_SUBTYPE_ARM64E:
        return 'arm64e'
    return 'arm64'


def _parse_one(body):
    ncmds = struct.unpack_from('<I', body, 16)[0]
    p = 32
    sig = None
    prot_all = {}
    for _ in range(ncmds):
        if p + 8 > len(body):
            break
        cmd, cmdsize = struct.unpack_from('<II', body, p)
        if cmdsize < 8:
            break
        if cmd == LC_CODE_SIGNATURE:
            d_off, d_size = struct.unpack_from('<II', body, p + 8)
            sig = (d_off, d_size)
        elif cmd == LC_SEGMENT_64:
            segname = body[p + 8:p + 24].split(b'\0')[0].decode('ascii', 'replace')
            initprot = struct.unpack_from('<i', body, p + 8 + 16 + 8 + 8 + 8 + 8 + 4)[0]
            prot_all[segname] = initprot
        p += cmdsize

    info = {'text_initprot': prot_all.get('__TEXT'), 'prot_all': prot_all}
    cd = None
    if sig:
        sb_off, sb_size = sig
        blob = body[sb_off:sb_off + sb_size]
        if len(blob) >= 12:
            m, _ln, count = struct.unpack_from('>III', blob, 0)
            if m == CSMAGIC_EMBEDDED_SIGNATURE:
                q = 12
                for _ in range(count):
                    if q + 8 > len(blob):
                        break
                    btype, boff = struct.unpack_from('>II', blob, q)
                    q += 8
                    if boff + 8 <= len(blob):
                        bm, blen = struct.unpack_from('>II', blob, boff)
                        if bm == CSMAGIC_CODEDIRECTORY:
                            cd = (blob[boff:boff + blen], btype)
                            break
            elif m == CSMAGIC_CODEDIRECTORY:
                cd = (blob, 0)

    if cd:
        cdb, slot = cd
        ver = struct.unpack_from('>I', cdb, 8)[0]
        d = {
            'slot': slot,
            'magic': hex(struct.unpack_from('>I', cdb, 0)[0]),
            'length': struct.unpack_from('>I', cdb, 4)[0],
            'version': hex(ver),
            'flags': struct.unpack_from('>I', cdb, 12)[0],
            'n_special': struct.unpack_from('>I', cdb, 24)[0],
            'n_code': struct.unpack_from('>I', cdb, 28)[0],
            'code_limit': struct.unpack_from('>I', cdb, 32)[0],
            'hash_size': cdb[36],
            'hash_type': cdb[37],
            'page_log2': cdb[39],
        }
        if ver >= 0x20300 and len(cdb) >= 88:
            d['code_limit64'] = struct.unpack_from('>Q', cdb, 56)[0]
            d['exec_seg_base'] = struct.unpack_from('>Q', cdb, 64)[0]
            d['exec_seg_limit'] = struct.unpack_from('>Q', cdb, 72)[0]
            d['exec_seg_flags'] = struct.unpack_from('>Q', cdb, 80)[0]
        info['cd'] = d
    return info


def parse(path):
    """返回 {arch: {text_initprot, prot_all, cd}}"""
    with open(path, 'rb') as f:
        data = f.read()
    result = {}
    for cpu, sub, off, size in slices(data):
        body = data[off:off + size]
        if len(body) < 32:
            continue
        if struct.unpack_from('<I', body, 0)[0] != 0xfeedfacf:
            continue
        result[arch_name(cpu, sub)] = _parse_one(body)
    return result


if __name__ == '__main__':
    import json
    import sys
    for p in sys.argv[1:]:
        print(p)
        print(json.dumps(parse(p), indent=1, ensure_ascii=False))