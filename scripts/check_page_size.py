#!/usr/bin/env python3
"""Fail when a native library in an APK or AAB cannot load on devices with 16 KB memory pages.

Google Play rejects such builds. Usage: check_page_size.py <file.apk> [...]
"""
import struct
import sys
import zipfile

PAGE = 16384
PT_LOAD = 1


def load_alignments(data: bytes) -> list[int]:
    """Alignment of each loadable segment in a little-endian 64-bit ELF file."""
    table = struct.unpack_from("<Q", data, 32)[0]
    size, count = struct.unpack_from("<HH", data, 54)
    return [
        struct.unpack_from("<Q", data, table + i * size + 48)[0]
        for i in range(count)
        if struct.unpack_from("<I", data, table + i * size)[0] == PT_LOAD
    ]


def main(paths: list[str]) -> int:
    checked = 0
    bad = []
    for path in paths:
        with zipfile.ZipFile(path) as archive:
            for name in archive.namelist():
                if not name.endswith(".so"):
                    continue
                data = archive.read(name)
                # 16 KB pages exist only on 64-bit devices, so 32-bit libraries are exempt.
                if data[:4] != b"\x7fELF" or data[4] != 2:
                    continue
                checked += 1
                smallest = min(load_alignments(data))
                if smallest < PAGE:
                    bad.append(f"{path}: {name} is aligned to {smallest} bytes")
    if not checked:
        print("No 64-bit native libraries found; nothing was checked.")
        return 1
    if bad:
        print("\n".join(bad))
        print(f"FAIL: {len(bad)} of {checked} libraries do not support 16 KB pages.")
        return 1
    print(f"PASS: {checked} native libraries support 16 KB pages.")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
