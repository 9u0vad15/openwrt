"""Extract device trees (FDT) from mtd dumps and convert them to text.
Usage: pip install fdt  ->  python find-dtb.py mtd0.bin [mtd1.bin ...]
Writes <file>_<offset>.dtb and .dts next to each input."""
import re
import struct
import sys

try:
    import fdt
except ImportError:
    fdt = None
    print("fdt module missing: only .dtb files will be written (pip install fdt)")

for path in sys.argv[1:]:
    data = open(path, "rb").read()
    for m in re.finditer(rb"\xd0\x0d\xfe\xed", data):
        off = m.start()
        size = struct.unpack(">I", data[off + 4:off + 8])[0]
        if not 0x100 < size < 0x40000 or off + size > len(data):
            continue
        blob = data[off:off + size]
        base = f"{path}_{off:x}"
        open(base + ".dtb", "wb").write(blob)
        print(f"{path}: FDT @0x{off:x} ({size} bytes) -> {base}.dtb")
        if fdt:
            try:
                open(base + ".dts", "w").write(fdt.parse_dtb(blob).to_dts())
                print(f"  -> {base}.dts")
            except Exception as e:
                print(f"  dts conversion failed: {e}")
