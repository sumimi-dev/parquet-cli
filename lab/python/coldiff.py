#!/usr/bin/env python3
"""两个文件的逐列对照：谁的哪一列大多少。"""
import sys

import pyarrow.parquet as pq


def columns(path):
    md = pq.ParquetFile(path).metadata
    out = {}
    for i in range(md.num_row_groups):
        rg = md.row_group(i)
        for j in range(rg.num_columns):
            c = rg.column(j)
            name = c.path_in_schema
            entry = out.setdefault(name, {"comp": 0, "dict": 0, "uncomp": 0, "enc": set()})
            dpo, data_off = c.dictionary_page_offset, c.data_page_offset
            dict_bytes = 0
            if dpo is not None and data_off is not None and dpo < data_off:
                dict_bytes = data_off - dpo
            entry["comp"] += c.total_compressed_size
            entry["dict"] += dict_bytes
            entry["uncomp"] += c.total_uncompressed_size
            entry["enc"].add(",".join(c.encodings))
    return out, md


if __name__ == "__main__":
    a_path, b_path = sys.argv[1], sys.argv[2]
    a, ma = columns(a_path)
    b, mb = columns(b_path)
    print(f"A = {a_path}  {ma.num_row_groups} 行组  footer {ma.serialized_size}")
    print(f"B = {b_path}  {mb.num_row_groups} 行组  footer {mb.serialized_size}")
    print(f"\n{'column':<18}{'A bytes':>12}{'B bytes':>12}{'差':>12}{'差%':>8}  encodings")
    total_a = total_b = 0
    for name in a:
        ca, cb = a[name]["comp"], b.get(name, {}).get("comp", 0)
        total_a += ca
        total_b += cb
        diff = cb - ca
        pct = 100 * diff / ca if ca else 0
        flag = "  ← B 大" if diff > 0 else ("  ← B 小" if diff < 0 else "")
        enc = " | ".join(sorted(a[name]["enc"]))[:40]
        print(f"{name:<18}{ca:>12}{cb:>12}{diff:>12}{pct:>7.1f}%  {enc}{flag}")
    print(f"{'合计':<18}{total_a:>12}{total_b:>12}{total_b-total_a:>12}"
          f"{100*(total_b-total_a)/total_a:>7.1f}%")
