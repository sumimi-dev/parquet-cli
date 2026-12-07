--[[
实验 05 · 矩阵（版本 × 编码 × 页行数 × bloom filter）
=====================================================

量什么：把几个旋钮摆成一张矩阵，每一格写一遍报字节。
**每一格只动一两个旋钮**（相对基线），所以差多少就是那个旋钮的功劳。

**原来的做法（Python 循环）**：Python 里 for 每个设定调一次 `pqt bench` 与 DuckDB 的
`COPY`，把结果收成一张表。

```python
# final.py —— 矩阵
rows = []
for version in (1, 2):
    for level in (3, 19):
        rows.append((f"DuckDB v{version} 级别 {level}", duck(version, level)))
        rows.append((f"我们   v{version} 级别 {level}", ours(version, level)))
        rows.append((f"我们   v{version} 级别 {level} +页行数",
                     ours(version, level, ["data_page_row_count_limit=100000"])))
        rows.append((f"我们   v{version} 级别 {level} +页行数 +无页索引",
                     ours(version, level, ["data_page_row_count_limit=100000",
                                            "write_page_index=off"])))
```

**用 pqt + Lua 怎么做**：`pqt.write` 写每一格（DuckDB 那一边用 `dudb sql`），
Lua 把格子排成表。**同一批行、同一个行组大小**。

	pqt script lab/05-matrix.luau
]]

local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-lab"
os.mkdir(directory)

local f = loadstring(io.read(here .. "/../test/fixture.luau"), here .. "/../test/fixture.luau")()
local rows = f.rows("sorted")

-- 基线那一套设置：压缩器、行组大小
local base = {
	compression = "zstd",
	row_group_size = f.params.row_group_size,
}

--- 写一格：设定叠在基线上。
--- 写不了的那一格（编码配错了列）⇒ 把工具说的话写进表里（它会明说，而不是崩）。
local function write(name, extra)
	local plan = {}
	for key, value in pairs(base) do
		plan[key] = value
	end
	for key, value in pairs(extra or {}) do
		plan[key] = value
	end
	local ok, result = pcall(pqt.write, directory .. "/" .. name .. ".parquet", rows, plan)
	if not ok then
		return nil, tostring(result)
	end
	return result.bytes
end

-- DuckDB 那一格：同一批行（先过 CSV），同一个行组大小
local csv_path = directory .. "/rows.csv"
local lines = { "id,country,note" }
for _, row in rows do
	table.insert(lines, row.id .. "," .. row.country .. "," .. row.note)
end
io.write(csv_path, table.concat(lines, "\n"))

local function duckdb_bytes(options)
	local out = directory .. "/theirs.parquet"
	local run = os.execute(
		"dudb sql \"COPY (SELECT * FROM read_csv('" .. csv_path .. "')) TO '" .. out
			.. "' (FORMAT PARQUET, " .. options .. ", ROW_GROUP_SIZE "
			.. tostring(f.params.row_group_size) .. ")\""
	)
	if not run.ok then
		return nil
	end
	return pqt.info(out).size_bytes
end

print(string.format("同一批行（%d 行），行组 %d 行 —— 每一格相对基线只动一两个旋钮：",
	f.params.rows, f.params.row_group_size))
print(string.format("%-34s %10s", "写法", "字节"))
local base_bytes = write("base", {})
for _, cell in ipairs({
	{ "我们 v1", {} },
	{ "我们 v1 + bloom filter", { write_bloom_filter = "on" } },
	{ "我们 v2", { parquet_version = "v2" } },
	{ "我们 v2 + delta（只给整数列）", { parquet_version = "v2", ["encoding.id"] = "delta" } },
	{ "我们 v2 + byte-stream-split（浮点列专用）", { parquet_version = "v2",
		["encoding.note"] = "byte-stream-split" } },
	{ "我们 v2 + 一个行组一页", { parquet_version = "v2",
		data_page_row_count_limit = 100000 } },
	{ "我们 v2 + 无页索引", { parquet_version = "v2", write_page_index = "off" } },
	{ "我们 v2 + bloom filter", { parquet_version = "v2", write_bloom_filter = "on" } },
}) do
	local bytes, message = write(cell[1]:gsub("%s", "-"), cell[2])
	if bytes then
		print(string.format("%-34s %10d%s", cell[1], bytes,
			bytes == base_bytes and "" or string.format("  (%+.1f%%)",
				100 * (bytes - base_bytes) / base_bytes)))
	else
		-- 工具把话说清楚了（编码配错了列）—— 这也是一格答案。
		-- 只取第一行（后面是调用栈）。
		local first = string.match(tostring(message), "^([^\n]*)") or tostring(message)
		print(string.format("%-34s %10s", cell[1], "写不了"))
		print(string.format("%-34s %10s", "", first))
	end
end

local theirs = duckdb_bytes("COMPRESSION ZSTD")
if theirs then
	print(string.format("%-34s %10d%s", "DuckDB v1", theirs,
		theirs == base_bytes and "" or string.format("  (%+.1f%%)",
			100 * (theirs - base_bytes) / base_bytes)))
end
