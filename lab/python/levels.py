#!/usr/bin/env python3
"""两边同一套数据，把压缩级别的曲线拉出来 —— 看谁在**同样的压缩强度**下更小。"""
import os
import subprocess

DIR = "/tmp/shapes"
DUCKDB = "/tmp/duckdb"
PQT = os.path.expanduser("~/.x-repo/github.com/sumimi-dev/parquet-cli/target/release/pqt")


def duckdb_size(csv, out, level, row_group=None):
    options = f"FORMAT PARQUET, COMPRESSION ZSTD, COMPRESSION_LEVEL {level}"
    if row_group:
        options += f", ROW_GROUP_SIZE {row_group}"
    sql = f"COPY (SELECT * FROM read_csv('{csv}')) TO '{out}' ({options})"
    subprocess.run([DUCKDB, "-no-agent", "-c", sql], check=True, capture_output=True)
    return os.path.getsize(out)


def ours_size(src, out, level):
    cmd = [PQT, "bench", src, "--out", out,
           "--with", "compression=zstd", "--with", f"compression_level={level}"]
    subprocess.run(cmd, check=True, capture_output=True)
    return os.path.getsize(out)


if __name__ == "__main__":
    for shape in ["events", "random", "sorted"]:
        csv = f"{DIR}/{shape}.csv"
        duck = f"{DIR}/{shape}-duckdb.parquet"
        subprocess.run([DUCKDB, "-no-agent", "-c",
                        f"COPY (SELECT * FROM read_csv('{csv}')) TO '{duck}' "
                        f"(FORMAT PARQUET, COMPRESSION ZSTD, COMPRESSION_LEVEL 1)"],
                       check=True, capture_output=True)
        print(f"\n=== {shape}")
        print(f"  {'level':>7} {'DuckDB':>12} {'我们':>12} {'差':>9}")
        for level in [1, 2, 3, 9, 19]:
            d = duckdb_size(csv, f"{DIR}/tmp-d.parquet", level)
            o = ours_size(duck, f"{DIR}/tmp-o.parquet", level)
            mark = "  ← 我们更小" if o < d else ""
            print(f"  {level:>7} {d:>12} {o:>12} {100*(o-d)/d:>+8.1f}%{mark}")
