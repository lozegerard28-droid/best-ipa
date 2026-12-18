#!/usr/bin/env python3
"""Test-only: rewrites LC_VERSION_MIN_IPHONEOS into LC_BUILD_VERSION in every Mach-O of an IPA,
so simulators that require LC_BUILD_VERSION (agent-sim / x86Sim) accept old frameworks such as CydiaSubstrate."""
import struct, sys, zipfile, shutil, os

LC_VERSION_MIN_IPHONEOS = 0x25
LC_BUILD_VERSION = 0x32
LC_SEGMENT_64 = 0x19

def patch_slice(buf, off):
    magic = struct.unpack_from('<I', buf, off)[0]
    if magic != 0xfeedfacf:
        return False
    ncmds, sizeofcmds = struct.unpack_from('<II', buf, off + 16)
    p = off + 32
    vm_idx = None; has_build = False; first_sect = None
    for _ in range(ncmds):
        cmd, size = struct.unpack_from('<II', buf, p)
        if cmd == LC_VERSION_MIN_IPHONEOS: vm_idx = p
        if cmd == LC_BUILD_VERSION: has_build = True
        if cmd == LC_SEGMENT_64:
            nsects = struct.unpack_from('<I', buf, p + 64)[0]
            for s in range(nsects):
                so = p + 72 + s * 80
                sect_off = struct.unpack_from('<I', buf, so + 48)[0]
                if sect_off and (first_sect is None or sect_off < first_sect): first_sect = sect_off
        p += size
    if has_build or vm_idx is None:
        return False
    end = off + 32 + sizeofcmds
    room = (off + first_sect) - end if first_sect else 0
    if room < 8:
        print('  no room for LC_BUILD_VERSION'); return False
    version, sdk = struct.unpack_from('<II', buf, vm_idx + 8)
    tail = bytes(buf[vm_idx + 16:end])
    new = struct.pack('<IIIIII', LC_BUILD_VERSION, 24, 2, version, sdk, 0)
    buf[vm_idx:vm_idx + 24 + len(tail)] = new + tail
    struct.pack_into('<I', buf, off + 20, sizeofcmds + 8)
    return True

def patch_file(path):
    buf = bytearray(open(path, 'rb').read())
    if len(buf) < 32: return False
    magic = struct.unpack_from('>I', buf, 0)[0]
    changed = False
    if magic in (0xcafebabe,):
        n = struct.unpack_from('>I', buf, 4)[0]
        for i in range(n):
            offset = struct.unpack_from('>I', buf, 8 + i * 20 + 8)[0]
            changed |= patch_slice(buf, offset)
    else:
        changed = patch_slice(buf, 0)
    if changed:
        open(path, 'wb').write(buf)
    return changed

src, dst = sys.argv[1], sys.argv[2]
tmp = dst + '.d'
shutil.rmtree(tmp, ignore_errors=True)
zipfile.ZipFile(src).extractall(tmp)
for root, _, files in os.walk(tmp):
    for f in files:
        fp = os.path.join(root, f)
        try:
            if patch_file(fp): print('patched', os.path.relpath(fp, tmp))
        except Exception as e:
            print('skip', fp, e)
with zipfile.ZipFile(dst, 'w', zipfile.ZIP_DEFLATED) as z:
    for root, _, files in os.walk(tmp):
        for f in files:
            fp = os.path.join(root, f)
            z.write(fp, os.path.relpath(fp, tmp))
shutil.rmtree(tmp)
