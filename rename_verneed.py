#!/usr/bin/env python3
"""把某个 verneed 记录里的版本名改成目标版本名（要求目标名在 .dynstr 中已存在）。

用于：二进制里只有一个符号引用 GLIBC_2.34（如 __libc_start_main），而该函数
在 GLIBC_2.2.5 起 ABI 就未变。比起改符号的 versym 索引，直接改名版本记录
更干净——符号与版本链保持一致，也不留下空记录。
"""
import struct
import sys


def elf_hash(name):
    """SysV ELF hash，动态链接器用它比对版本名（vernaux.vna_hash）。"""
    h = 0
    for c in name.encode():
        h = (h << 4) + c
        g = h & 0xF0000000
        if g:
            h ^= g >> 24
        h &= ~g
    return h & 0xFFFFFFFF


def main():
    path, src, dst = sys.argv[1], sys.argv[2], sys.argv[3]
    data = bytearray(open(path, "rb").read())
    assert data[:4] == b"\x7fELF" and data[4] == 2, "仅支持 ELF64"

    e_shoff, = struct.unpack_from("<Q", data, 0x28)
    e_shentsize, e_shnum, e_shstrndx = struct.unpack_from("<HHH", data, 0x3A)
    secs = []
    for i in range(e_shnum):
        o = e_shoff + i * e_shentsize
        (name, typ, flags, addr, off, size, link, info, align,
         entsize) = struct.unpack_from("<IIQQQQIIQQ", data, o)
        secs.append(dict(name_off=name, type=typ, off=off, size=size,
                         link=link, entsize=entsize))
    shstr = secs[e_shstrndx]
    tab = bytes(data[shstr["off"]:shstr["off"] + shstr["size"]])
    for s in secs:
        end = tab.find(b"\x00", s["name_off"])
        s["name"] = tab[s["name_off"]:end].decode()
    byname = {s["name"]: s for s in secs}

    vn = byname[".gnu.version_r"]
    ds = byname[".dynstr"]
    dynstr = bytes(data[ds["off"]:ds["off"] + ds["size"]])

    def getstr(off):
        end = dynstr.find(b"\x00", off)
        return dynstr[off:end].decode(), end + 1 - off

    # 目标名必须已在 dynstr 中（与源名等长最佳，可原地覆盖）
    try:
        dst_off = dynstr.index(dst.encode() + b"\x00")
    except ValueError:
        print("目标版本名 %s 不在 .dynstr 中，无法原地替换" % dst)
        return 1

    hits = 0
    off = vn["off"]
    while off < vn["off"] + vn["size"]:
        vn_version, vn_cnt, vn_file, vn_aux, vn_next = \
            struct.unpack_from("<HHIII", data, off)
        aux = off + vn_aux
        for _ in range(vn_cnt):
            h, flags, other, nm, anext = struct.unpack_from("<IHHII", data, aux)
            cur, _len = getstr(nm)
            if cur == src:
                struct.pack_into("<I", data, aux, elf_hash(dst))
                struct.pack_into("<I", data, aux + 8, dst_off)
                print("版本记录 %s -> %s (vernaux @0x%x, hash=0x%x)"
                      % (src, dst, aux, elf_hash(dst)))
                hits += 1
            if anext == 0:
                break
            aux += anext
        if vn_next == 0:
            break
        off += vn_next

    if not hits:
        print("未找到版本记录 %s" % src)
        return 1
    open(path, "r+b").write(bytes(data))
    return 0


if __name__ == "__main__":
    sys.exit(main())
