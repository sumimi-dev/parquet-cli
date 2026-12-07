import subprocess
import sys

import pyarrow.parquet as pq

ZSTD_MAGIC = b"\x28\xb5\x2f\xfd"


def chunk(path, rg, column):
    c = pq.ParquetFile(path).metadata.row_group(rg).column(column)
    with open(path, "rb") as h:
        h.seek(c.data_page_offset)
        return h.read(c.total_compressed_size)


def frames(raw):
    out = []
    rest = raw
    while True:
        start = rest.find(ZSTD_MAGIC)
        if start < 0:
            break
        payload = rest[start:]
        nxt = payload.find(ZSTD_MAGIC, 1)
        frame = payload if nxt < 0 else payload[:nxt]
        data = subprocess.run(["zstd", "-d", "-c"], input=frame, capture_output=True).stdout
        out.append((frame, data))
        if nxt <= 0:
            break
        rest = payload[nxt:]
    return out


def defs(payload):
    return payload[4:]


def zstd1(data):
    return len(subprocess.run(["zstd", "-1", "-c"], input=data, capture_output=True).stdout)


if __name__ == "__main__":
    ours_path, theirs_path = sys.argv[1], sys.argv[2]
    column = int(sys.argv[3])

    of = frames(chunk(ours_path, 0, column))
    tf = frames(chunk(theirs_path, 0, column))

    ours_bytes = b"".join(defs(d) for _, d in of)
    theirs_bytes = b"".join(defs(d) for _, d in tf)

    print(f"ours   frames {len(of)}  data bytes {len(ours_bytes)}")
    print(f"theirs frames {len(tf)}  data bytes {len(theirs_bytes)}")

    common = min(len(ours_bytes), len(theirs_bytes))
    same = ours_bytes[:common] == theirs_bytes[:common]
    print(f"first {common} bytes identical: {same}")
    if not same:
        for i in range(0, min(common, 400), 8):
            a = ours_bytes[i:i+8].hex()
            b = theirs_bytes[i:i+8].hex()
            if a != b:
                print(f"  first difference at byte {i}: ours {a} theirs {b}")
                break

    print(f"\nzstd -1 of ours' data   : {zstd1(ours_bytes)} bytes")
    print(f"stored in ours' file    : {sum(len(c) for c, _ in of)} bytes")
    print(f"zstd -1 of theirs' data : {zstd1(theirs_bytes)} bytes")
    print(f"stored in theirs' file  : {sum(len(c) for c, _ in tf)} bytes")
