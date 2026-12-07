#!/usr/bin/env python3
"""最终那一组数：真数据上，每个旋钮各值多少字节。"""
import os
import subprocess

DUCKDB = "/tmp/duckdb"
PQT = os.path.expanduser("~/.x-repo/github.com/sumimi-dev/parquet-cli/target/release/pqt")
SRC = "/tmp/zstd-umami.parquet"
RG = 120505


def duck(version, level):
    out = f"/tmp/f-d-v{version}-l{level}.parquet"
    option = ", PARQUET_VERSION 'V2'" if version == 2 else ""
    sql = (f"COPY (SELECT * FROM read_parquet('{SRC}')) TO '{out}' "
           f"(FORMAT PARQUET, COMPRESSION ZSTD, COMPRESSION_LEVEL {level}, ROW_GROUP_SIZE {RG}{option})")
    subprocess.run([DUCKDB, "-no-agent", "-c", sql], check=True, capture_output=True)
    return os.path.getsize(out)


def ours(settings, tag):
    out = f"/tmp/f-o-{tag}.parquet"
    cmd = [PQT, "bench", SRC, "--out", out, "--with", "compression=zstd",
           "--with", f"row_group_size={RG}"]
    for setting in settings:
        cmd += ["--with", setting]
    subprocess.run(cmd, check=True, capture_output=True)
    return os.path.getsize(out)


if __name__ == "__main__":
    print(f"源：{SRC}  {os.path.getsize(SRC)} 字节（2,892,125 行 · 30 列 · 行组 {RG} 行）\n")
    rows = []
    for level in (3, 19):
        rows.append((f"DuckDB v1 级别 {level}", duck(1, level)))
        rows.append((f"我们   v1 级别 {level}", ours([f"compression_level={level}"], f"v1l{level}")))
        rows.append((f"DuckDB v2 级别 {level}", duck(2, level)))
        rows.append((f"我们   v2 级别 {level}", ours([f"compression_level={level}", "parquet_version=v2"], f"v2l{level}")))
        rows.append((f"我们   v2 级别 {level} +页行数",
                     ours([f"compression_level={level}", "parquet_version=v2",
                           "data_page_row_count_limit=100000"], f"v2l{level}pg")))
        rows.append((f"我们   v2 级别 {level} +页行数 +无页索引",
                     ours([f"compression_level={level}", "parquet_version=v2",
                           "data_page_row_count_limit=100000", "write_page_index=off"], f"v2l{level}pgpi")))
    base = rows[0][1]
    print(f"  {'写法':<34}{'字节':>12}{'对 DuckDB v1 L3':>16}")
    for label, size in rows:
        print(f"  {label:<34}{size:>12}{100*(size-base)/base:>+15.1f}%")
