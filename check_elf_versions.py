#!/usr/bin/env python3
"""列出 ELF 中所有引用了高于指定 glibc 版本的符号，用于构建后的合规校验。

用法: check_elf_versions.py <file> [max_minor]   例: ... app 28
"""
import struct
import sys


def parse(path):
    d = open(path, "rb").read()
    assert d[:4] == b"\x7fELF" and d[4] == 2, "仅支持 ELF64"
    e_shoff, = struct.unpack_from("<Q", d, 0x28)
    e_shentsize, e_shnum, e_shstrndx = struct.unpack_from("<HHH", d, 0x3A)
    secs = []
    for i in range(e_shnum):
        o = e_shoff + i * e_shentsize
        (name, typ, flags, addr, off, size, link, info, align,
         entsize) = struct.unpack_from("<IIQQQQIIQQ", d, o)
        secs.append(dict(name_off=name, type=typ, off=off, size=size,
                         link=link, entsize=entsize))
    shstr = secs[e_shstrndx]
    tab = d[shstr["off"]:shstr["off"] + shstr["size"]]
    for s in secs:
        end = tab.find(b"\x00", s["name_off"])
        s["name"] = tab[s["name_off"]:end].decode()
    return d, {s["name"]: s for s in secs}


def str_at(d, base, off):
    end = d.find(b"\x00", base + off)
    return d[base + off:end].decode()


def version_map(d, secs):
    """返回 versym 索引 -> 版本名"""
    vn = secs.get(".gnu.version_r")
    ds = secs[".dynstr"]
    base = ds["off"]
    result = {}
    if not vn:
        return result
    off = vn["off"]
    while off < vn["off"] + vn["size"]:
        _ver, cnt, _file, aux, nxt = struct.unpack_from("<HHIII", d, off)
        a = off + aux
        for _ in range(cnt):
            _h, _flags, other, name_off, anext = struct.unpack_from("<IHHII", d, a)
            result[other & 0x7fff] = str_at(d, base, name_off)
            if anext == 0:
                break
            a += anext
        if nxt == 0:
            break
        off += nxt
    return result


def symbols(d, secs):
    ds = secs[".dynsym"]
    vs = secs.get(".gnu.version")
    strs = secs[secs[".dynstr"]["name"]]["off"]
    base = ds["off"]
    n = ds["size"] // ds["entsize"]
    out = []
    for i in range(n):
        o = base + i * ds["entsize"]
        name_off, info, other, shndx, value, size = struct.unpack_from("<IBBHQQ", d, o)
        name = str_at(d, strs, name_off)
        idx = struct.unpack_from("<H", d, vs["off"] + i * 2)[0] if vs else 0
        out.append((name, idx & 0x7fff, shndx))
    return out


def main():
    path = sys.argv[1]
    limit = int(sys.argv[2]) if len(sys.argv) > 2 else 28
    d, secs = parse(path)
    vmap = version_map(d, secs)
    bad = []
    for name, idx, shndx in symbols(d, secs):
        v = vmap.get(idx, "")
        if not v.startswith("GLIBC_"):
            continue
        minor = int(v.split(".")[1]) if "." in v else 0
        if minor > limit and shndx == 0:
            bad.append((name, v))
    print(f"{path}: 版本记录 {sorted(set(vmap.values()))}")
    if bad:
        print(f"  超过 GLIBC_2.{limit} 的未定义符号 ({len(bad)}):")
        for n, v in bad:
            print(f"    {n}@{v}")
    else:
        print(f"  无超过 GLIBC_2.{limit} 的符号")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
