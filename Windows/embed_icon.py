"""Embed icon.rc's single-icon payload into a linked PE without rc.exe.

Usage: python embed_icon.py Zaryad.exe battery.ico
Zig 0.13.0 can link Zaryad on Windows, but its bundled rc.exe is not usable in
some restricted environments. The application loads icon resource ID 1.
"""
import ctypes
import os
import struct
import sys


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    exe, ico = map(os.path.abspath, sys.argv[1:])
    raw = open(ico, "rb").read()
    reserved, kind, count = struct.unpack_from("<HHH", raw)
    if reserved or kind != 1 or not 1 <= count <= 32:
        raise SystemExit("expected a Windows .ico file")

    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.BeginUpdateResourceW.argtypes = [ctypes.c_wchar_p, ctypes.c_int]
    kernel.BeginUpdateResourceW.restype = ctypes.c_void_p
    kernel.UpdateResourceW.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p,
                                       ctypes.c_ushort, ctypes.c_void_p, ctypes.c_uint]
    kernel.UpdateResourceW.restype = ctypes.c_int
    kernel.EndUpdateResourceW.argtypes = [ctypes.c_void_p, ctypes.c_int]
    kernel.EndUpdateResourceW.restype = ctypes.c_int

    update = kernel.BeginUpdateResourceW(exe, 0)
    if not update:
        raise ctypes.WinError(ctypes.get_last_error())
    ok = False
    try:
        group = struct.pack("<HHH", 0, 1, count)
        for i in range(count):
            width, height, colors, _, planes, bits, size, offset = struct.unpack_from("<BBBBHHII", raw, 6 + 16 * i)
            if offset + size > len(raw):
                raise SystemExit("truncated icon payload")
            ident = i + 1
            data = ctypes.create_string_buffer(raw[offset:offset + size], size)
            if not kernel.UpdateResourceW(update, ctypes.c_void_p(3), ctypes.c_void_p(ident), 0x0409, data, size):
                raise ctypes.WinError(ctypes.get_last_error())
            group += struct.pack("<BBBBHHIH", width, height, colors, 0, planes, bits, size, ident)
        blob = ctypes.create_string_buffer(group, len(group))
        if not kernel.UpdateResourceW(update, ctypes.c_void_p(14), ctypes.c_void_p(1), 0x0409, blob, len(group)):
            raise ctypes.WinError(ctypes.get_last_error())
        ok = True
    finally:
        if not kernel.EndUpdateResourceW(update, 0 if ok else 1):
            raise ctypes.WinError(ctypes.get_last_error())
    print(f"embedded {count} icon resource(s) into {exe}")


if __name__ == "__main__":
    main()
