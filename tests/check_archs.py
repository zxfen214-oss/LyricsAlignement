"""Check the real Mach-O headers of both slices in the packaged rootless dylib."""
from pathlib import Path
import struct
import sys

data = Path(sys.argv[1]).read_bytes()
magic, count = struct.unpack_from(">II", data)
if magic != 0xCAFEBABE or count != 2:
    raise SystemExit("Expected a universal binary with two architectures")

subtypes = set()
for i in range(count):
    cpu, subtype, offset, size, _ = struct.unpack_from(">5I", data, 8 + i * 20)
    if size < 32 or offset + size > len(data):
        raise SystemExit("Truncated slice")
    magic, arch, kind, filetype = struct.unpack_from("<4I", data, offset)
    if (magic, arch, filetype) != (0xFEEDFACF, 0x0100000C, 6):
        raise SystemExit("Expected an ARM64 dynamic library")
    if cpu != arch or (subtype & 0xFFFFFF) != (kind & 0xFFFFFF):
        raise SystemExit("Architecture table does not match Mach-O header")
    print(f"Mach-O CPU subtype: {kind:#010x}", flush=True)
    subtypes.add(kind)

# arm64e subtype 2 must carry the versioned user-space ABI (otool: E USR00).
if subtypes != {0, 0x80000002}:
    raise SystemExit("Missing arm64 or arm64e USR00. Refusing to distribute this build.")
print("Verified arm64 and arm64e USR00")
