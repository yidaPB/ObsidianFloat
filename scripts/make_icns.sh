#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <path-to-square-png-or-jpg>" >&2
  exit 1
fi

SRC_IMG="$1"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT_ICNS="$ROOT_DIR/Resources/AppIcon.icns"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

for SIZE in 16 32 64 128 256 512 1024; do
  sips -z "$SIZE" "$SIZE" -s format png "$SRC_IMG" --out "$TMP_DIR/${SIZE}.png" >/dev/null
done

/usr/bin/python3 - "$TMP_DIR" "$OUT_ICNS" << 'PY'
import pathlib, struct, sys

tmp_dir = pathlib.Path(sys.argv[1])
out_path = pathlib.Path(sys.argv[2])

entries = [
    (b"icp4", 16),
    (b"icp5", 32),
    (b"ic11", 32),
    (b"icp6", 64),
    (b"ic12", 64),
    (b"ic07", 128),
    (b"ic13", 256),
    (b"ic08", 256),
    (b"ic14", 512),
    (b"ic09", 512),
    (b"ic10", 1024),
]

chunks = bytearray()
for ostype, size in entries:
    data = (tmp_dir / f"{size}.png").read_bytes()
    chunks += ostype + struct.pack(">I", len(data) + 8) + data

header = b"icns" + struct.pack(">I", len(chunks) + 8)
out_path.write_bytes(header + chunks)
print(f"Generated {out_path} ({out_path.stat().st_size} bytes)")
PY
