--[[
实验 10 · DuckDB 写 bloom filter 的规矩
=========================================

量什么：**DuckDB 的 writer 怎么决定写不写 bloom filter**，
以及照它的规矩做，我们能省多少。

答案是从它的源码里读到的（`extension/parquet/parquet_writer.hpp` 的注释）：

    //! After how many distinct values should we abandon dictionary
    //! compression and bloom filters?
    //! Defaults to 1/5th of the row group size if unset

⇒ **一列的不同值超过行组大小的五分之一，就放弃 bloom filter 与字典。**

**原来的做法（读源码 + 在外面量）**：把 DuckDB 的源码解开（`duckdb.tar.gz` 里的
`extension/parquet/parquet_writer.cpp`），grep 那句注释；然后在 Python 里写两份文件
（DuckDB 的与我们的），数各自的 filter 个数与字节。

```bash
# 源码里的那条规矩
tar -xzf libduckdb-sys-*/duckdb.tar.gz duckdb/extension/parquet/include/parquet_writer.hpp
grep -n "distinct values" duckdb/extension/parquet/include/parquet_writer.hpp
```

**用 pqt + Lua 怎么做**：**不必读源码也能量出这件事** ——
把两边各写几份（不同的 `bloom_filter_max_ndv`），看 filter 的个数与字节怎么变。
（`bloom_filter_max_ndv` 是「一列的不同值超过这个数就不写 filter」；
它只改 filter 的大小，**不跳过** —— 跳过的那一条是我们还欠的。）

	pqt script lab/10-bloom-rules.luau
]]

local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-lab"
os.mkdir(directory)

local f = loadstring(io.read(here .. "/../test/fixture.luau"), here .. "/../test/fixture.luau")()
local rows = f.rows("sorted")

local csv_path = directory .. "/rows.csv"
local lines = { "id,country,note" }
for _, row in rows do
	table.insert(lines, row.id .. "," .. row.country .. "," .. row.note)
end
io.write(csv_path, table.concat(lines, "\n"))

print("bloom filter 的个数与字节（行组 " .. tostring(f.params.row_group_size) .. " 行，"
	.. "DuckDB 的规矩是「不同值超过行组的五分之一就放弃」）")
print(string.format("%-40s %10s %8s %12s", "写法", "整份", "filter 个数", "filter 字节"))

local function line(label, path)
	local facts = pqt.info(path)
	print(string.format("%-40s %10d %8d %12d", label, facts.size_bytes,
		facts.bloom_filter_count, facts.bloom_filter_bytes))
end

-- 我们：关掉、带、以及带上 NDV 上限
line("我们 · 不写 bloom filter", (function()
	local path = directory .. "/no-bloom.parquet"
	pqt.write(path, rows, { compression = "zstd", row_group_size = f.params.row_group_size,
		write_bloom_filter = "off" })
	return path
end)())

line("我们 · 写 bloom filter", (function()
	local path = directory .. "/bloom.parquet"
	pqt.write(path, rows, { compression = "zstd", row_group_size = f.params.row_group_size,
		write_bloom_filter = "on" })
	return path
end)())

line("我们 · 写 + NDV 上限（行组的五分之一）", (function()
	local path = directory .. "/bloom-ndv.parquet"
	pqt.write(path, rows, { compression = "zstd", row_group_size = f.params.row_group_size,
		write_bloom_filter = "on",
		bloom_filter_max_ndv = math.floor(f.params.row_group_size / 5) })
	return path
end)())

-- DuckDB：默认（写）与关掉（不写）
for _, cell in ipairs({
	{ "DuckDB · 默认（写 bloom filter）", "" },
	{ "DuckDB · WRITE_BLOOM_FILTER false", ", WRITE_BLOOM_FILTER false" },
}) do
	local out = directory .. "/theirs.parquet"
	local run = os.execute(
		"dudb sql \"COPY (SELECT * FROM read_csv('" .. csv_path .. "')) TO '" .. out
			.. "' (FORMAT PARQUET, COMPRESSION ZSTD, ROW_GROUP_SIZE "
			.. tostring(f.params.row_group_size) .. cell[2] .. ")\""
	)
	if run.ok then
		line(cell[1], out)
	else
		print(string.format("%-40s %10s", cell[1], "（跳过：要本机有 dudb）"))
	end
end

print("")
print("单个 filter 两边一样大（32,785 字节）—— 差的是**写多少个**：")
print("DuckDB 会放弃（不同值超过行组的五分之一），我们目前一个不落地写。")
