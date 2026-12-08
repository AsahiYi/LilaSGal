#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""[DSH-TOOL 20261209d] XP3 extractor following this fork's XP3Archive.cpp exactly.

Index payload = repeated chunks: tag(4) + size(u64 LE) + payload
  inside a 'File' chunk: 'info' sub-chunk then 'segm' sub-chunk
    info: flags(u32) orgSize(u64) arcSize(u64) nameLen(u16) name(UTF-16LE)
    segm: 28-byte records: flags(u32) start(u64) orgSize(u64) arcSize(u64)

Usage:
  xp3dump4.py <archive.xp3> --list [max]
  xp3dump4.py <archive.xp3> <outdir> [name-filter ...]
"""
import io, os, struct, sys, zlib

ENC_MASK = 0x07
ENC_ZLIB = 0x01

def u32(b, o): return struct.unpack_from("<I", b, o)[0]
def u64(b, o): return struct.unpack_from("<Q", b, o)[0]
def i16(b, o): return struct.unpack_from("<h", b, o)[0]

def read_index_payload(path):
    size = os.path.getsize(path)
    with open(path, "rb") as f:
        f.seek(0)
        if not f.read(11).startswith(b"XP3"):
            raise SystemExit("not an XP3 archive")
        idx = u64(f.read(8), 0) if False else struct.unpack("<Q", f.read(8))[0]
        if idx >= size:
            raise SystemExit("index offset %d out of range (size %d)" % (idx, size))
        f.seek(idx)
        flag = f.read(1)[0]
        if (flag & ENC_MASK) == ENC_ZLIB:
            comp, raw = struct.unpack("<QQ", f.read(16))
            return zlib.decompress(f.read(comp))
        raw = struct.unpack("<Q", f.read(8))[0]
        return f.read(raw)

def iter_chunks(data, start, size):
    pos = start
    end = start + size
    while pos + 12 <= end:
        tag = data[pos:pos + 4]
        ln = u64(data, pos + 4)
        body = pos + 12
        yield tag, body, ln
        pos = body + ln

def parse_entries(data):
    entries = []
    for tag, body, ln in iter_chunks(data, 0, len(data)):
        if tag != b"File":
            continue
        info_body = segm_body = None
        segm_len = 0
        for t2, b2, l2 in iter_chunks(data, body, ln):
            if t2 == b"info":
                info_body = b2
            elif t2 == b"segm":
                segm_body, segm_len = b2, l2
        if info_body is None or segm_body is None:
            continue
        flags = u32(data, info_body)
        org = u64(data, info_body + 4)
        arc = u64(data, info_body + 12)
        nlen = i16(data, info_body + 20)
        name = data[info_body + 22: info_body + 22 + nlen * 2].decode("utf-16-le", "replace")
        segs = []
        for i in range(segm_len // 28):
            base = segm_body + i * 28
            sflags = u32(data, base)
            sstart = u64(data, base + 4)
            sorg = u64(data, base + 12)
            sarc = u64(data, base + 20)
            segs.append((sflags, sstart, sorg, sarc))
        entries.append((name, org, segs))
    return entries

def main():
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    path, target = sys.argv[1], sys.argv[2]
    filters = sys.argv[3:]
    data = read_index_payload(path)
    entries = parse_entries(data)
    print("entries:", len(entries))
    if target == "--list":
        limit = int(filters[0]) if filters else 15
        for name, org, _ in entries[:limit]:
            print("%9d  %s" % (org, name))
        return
    os.makedirs(target, exist_ok=True)
    hit = 0
    with open(path, "rb") as f:
        for name, org, segs in entries:
            if filters and not any(x.lower() in name.lower() for x in filters):
                continue
            buf = bytearray()
            for sflags, sstart, sorg, sarc in segs:
                f.seek(sstart)
                raw = f.read(sarc)
                buf += zlib.decompress(raw) if (sflags & ENC_MASK) == ENC_ZLIB else raw
            p = os.path.join(target, name.replace("\\", "/"))
            d = os.path.dirname(p)
            if d:
                os.makedirs(d, exist_ok=True)
            io.open(p, "wb").write(bytes(buf))
            print("extracted:", name, len(buf))
            hit += 1
    print("extracted:", hit)

if __name__ == "__main__":
    main()
