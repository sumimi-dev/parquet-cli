#!/usr/bin/env python3
"""一个 parquet 文件的钱花在哪：数据页 / 字典页 / 页索引 / 页脚。"""
import sys
import pyarrow.parquet as pq


def account(path):
    f = pq.ParquetFile(path)
    md = f.metadata
    file_size = __import__("os").path.getsize(path)

    chunks = []
    total_chunk = 0
    total_dict = 0
    total_data = 0
    for i in range(md.num_row_groups):
        rg = md.row_group(i)
        for j in range(rg.num_columns):
            c = rg.column(j)
            comp = c.total_compressed_size
            dpo = c.dictionary_page_offset
            data_off = c.data_page_offset
            dict_bytes = 0
            if dpo is not None and data_off is not None and dpo < data_off:
                dict_bytes = data_off - dpo
            oi = None
            ci = None
            try:
                oi = c.offset_index()
            except Exception:
                pass
            try:
                ci = c.column_index()
            except Exception:
                pass
            pages = 0
            page_bytes = 0
            if oi is not None:
                locs = oi.page_locations()
                pages = len(locs)
                page_bytes = sum(l.compressed_page_size for l in locs)
            chunks.append({
                "rg": i, "name": c.path_in_schema, "comp": comp,
                "dict": dict_bytes, "data": comp - dict_bytes,
                "pages": pages, "page_bytes": page_bytes,
                "enc": ",".join(c.encodings), "codec": c.compression,
                "has_ci": ci is not None,
                "ci_nulls": (len(ci.null_pages) if ci is not None else 0),
                "stats": (c.statistics is not None),
            })
            total_chunk += comp
            total_dict += dict_bytes
            total_data += comp - dict_bytes

    footer = md.serialized_size
    tail = 8  # 4 bytes length + PAR1
    index_bytes = file_size - footer - tail - total_chunk

    print(f"file            {path}")
    print(f"  size          {file_size}")
    print(f"  footer        {footer}   ({footer*100/file_size:.1f}%)")
    print(f"  index region  {index_bytes}   ({index_bytes*100/file_size:.1f}%)")
    print(f"  chunks        {total_chunk}   ({total_chunk*100/file_size:.1f}%)")
    print(f"    dictionary  {total_dict}")
    print(f"    data pages  {total_data}")
    print(f"  row groups    {md.num_row_groups}   rows {md.num_rows}")
    print(f"  created_by    {md.created_by}")
    print()
    print(f"  {'column':<12}{'codec':<8}{'chunk':>8}{'dict':>8}{'data':>8}{'pages':>7}  encodings")
    for c in chunks:
        print(f"  {c['name']:<12}{c['codec']:<8}{c['comp']:>8}{c['dict']:>8}{c['data']:>8}{c['pages']:>7}  {c['enc']}")
    return {
        "file": path, "size": file_size, "footer": footer, "index": index_bytes,
        "chunks": total_chunk, "dict": total_dict, "data": total_data,
    }


if __name__ == "__main__":
    for p in sys.argv[1:]:
        account(p)
        print("-" * 70)
