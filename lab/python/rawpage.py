import struct
import subprocess
import sys

import pyarrow.parquet as pq

ZSTD_MAGIC = b"\x28\xb5\x2f\xfd"


def chunk_bytes(path, rg_index, column):
    f = pq.ParquetFile(path)
    c = f.metadata.row_group(rg_index).column(column)
    offset = c.data_page_offset
    length = c.total_compressed_size
    with open(path, "rb") as handle:
        handle.seek(offset)
        return handle.read(length)


def inflate(raw):
    start = raw.find(ZSTD_MAGIC)
    if start < 0:
        return None, raw
    payload = raw[start:]
    out = subprocess.run(["zstd", "-d", "-c"], input=payload, capture_output=True)
    return out.stdout, raw[:start]


if __name__ == "__main__":
    for path in sys.argv[1:]:
        c = pq.ParquetFile(path).metadata.row_group(0).column(4)
        raw = chunk_bytes(path, 0, 4)
        plain, header = inflate(raw)
        print(f"\n{path}")
        print(f"  chunk {len(raw)} bytes; page header {len(header)} bytes; inflated {len(plain)} bytes")
        if plain:
            print(f"  first 24 inflated bytes: {plain[:24].hex(' ')}")
            values = struct.unpack("<3d", plain[:24])
            print(f"  as doubles (LE): {values}")
            swapped = struct.unpack(">3d", plain[:24])
            print(f"  as doubles (BE): {swapped}")
