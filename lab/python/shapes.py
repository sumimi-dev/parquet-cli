#!/usr/bin/env python3
"""几种形状的数据，交给 DuckDB 与我们各写一遍，比字节。"""
import os
import random
import subprocess
import sys

DIR = "/tmp/shapes"
os.makedirs(DIR, exist_ok=True)
DUCKDB = "/tmp/duckdb"
PQT = os.path.expanduser("~/.x-repo/github.com/sumimi-dev/parquet-cli/target/release/pqt")

N = 200_000
random.seed(7)


def shape_events():
    """像事件表：id 顺序、时间戳单调、维度低基数、自由文本中等基数、分数浮点。"""
    rows = []
    words = ["alpha", "beta", "gamma", "delta", "epsilon", "zeta", "eta", "theta"]
    t = 1_700_000_000_000
    for i in range(N):
        t += random.randint(40, 900)
        rows.append(
            f"{i},{t},{random.randint(0, 6)},{random.choice(words)}-{random.randint(0, 999)},{random.random()*100:.4f}"
        )
    return ["id,ts,region,path,score"] + rows


def shape_random_id():
    """id 是随机 64 位（像哈希 / 雪花 id），时间戳也乱。"""
    rows = []
    for i in range(N):
        rows.append(f"{random.getrandbits(63)},{random.getrandbits(41)}")
    return ["id,ts"] + rows


def shape_sorted_id():
    """id 顺序（fixture 那种），时间戳顺序。"""
    rows = []
    t = 1_700_000_000_000
    for i in range(N):
        t += 120
        rows.append(f"{i},{t}")
    return ["id,ts"] + rows


SHAPES = {
    "events": shape_events,
    "random": shape_random_id,
    "sorted": shape_sorted_id,
}


def write_csv(name, rows):
    path = f"{DIR}/{name}.csv"
    with open(path, "w") as handle:
        handle.write("\n".join(rows) + "\n")
    return path


def duckdb_write(csv, out, level=1, row_group=None):
    options = f"FORMAT PARQUET, COMPRESSION ZSTD, COMPRESSION_LEVEL {level}"
    if row_group:
        options += f", ROW_GROUP_SIZE {row_group}"
    sql = f"COPY (SELECT * FROM read_csv('{csv}')) TO '{out}' ({options})"
    subprocess.run([DUCKDB, "-no-agent", "-c", sql], check=True, capture_output=True)


def pqt_write(src, out, settings):
    cmd = [PQT, "bench", src, "--out", out]
    for setting in settings:
        cmd += ["--with", setting]
    result = subprocess.run(cmd, capture_output=True, text=True)
    if result.returncode != 0:
        print(result.stdout, result.stderr)
        raise SystemExit(1)
    return os.path.getsize(out)


if __name__ == "__main__":
    for name, builder in SHAPES.items():
        rows = builder()
        csv = write_csv(name, rows)
        duck = f"{DIR}/{name}-duckdb.parquet"
        duckdb_write(csv, duck, level=1)
        duck_size = os.path.getsize(duck)
        print(f"\n=== {name}  ({N} 行)")
        print(f"  DuckDB zstd:1          {duck_size:>10}")
        for label, settings in [
            ("我们 v1", []),
            ("我们 v2", ["parquet_version=v2"]),
        ]:
            out = f"{DIR}/{name}-ours-{label.replace(' ', '_')}.parquet"
            size = pqt_write(duck, out, ["compression=zstd", "compression_level=1"] + settings)
            print(f"  {label:<24}{size:>10}   {100*(size-duck_size)/duck_size:+.1f}%")
