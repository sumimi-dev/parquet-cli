--[[
实验 02 · 逐列对账（我们写的与 DuckDB 写的，一列一列比字节）
=========================================================

量什么：同一批行，两个 writer 各写一份，**逐列**比字节 —— 谁大多少、差在哪。
这是「能不能比它小」那一问里最要紧的一格：整份文件的大小会骗人（元数据会盖过数据），
逐列看才看得出**哪一列**的差别。

**原来的做法（Python + pyarrow）**：读两边的列统计，按列名对齐再相减。

```python
# coldiff.py —— 两个文件的逐列对照
import pyarrow.parquet as pq

def columns(path):
    md = pq.ParquetFile(path).metadata
    out = {}
    for i in range(md.num_row_groups):
        rg = md.row_group(i)
        for j in range(rg.num_columns):
            c = rg.column(j)
            entry = out.setdefault(c.path_in_schema, {"comp": 0})
            entry["comp"] += c.total_compressed_size
    return out

a, b = columns(sys.argv[1]), columns(sys.argv[2])
for name in a:
    ca, cb = a[name]["comp"], b.get(name, {}).get("comp", 0)
    print(f"{name:<18}{ca:>12}{cb:>12}{cb-ca:>12}")
```

**用 pqt + Lua 怎么做**：`pqt.columns` 两边各读一遍（每一列的字节、字典页、数据页都在里面），
按列名对齐。DuckDB 那一份用 `dudb sql` 写 —— **行组大小必须对齐**（不对齐 ⇒ 字典页重复的
次数不同 ⇒ 假的「差 35%」）。

	pqt script lab/02-column-diff.luau
]]

local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-lab"
os.mkdir(directory)

local f = loadstring(io.read(here .. "/../test/fixture.luau"), here .. "/../test/fixture.luau")()
local rows = f.rows("sorted")

-- 我们：zstd，统一的行组大小
local ours_path = directory .. "/ours.parquet"
local ours = pqt.write(ours_path, rows, {
	compression = "zstd",
	row_group_size = f.params.row_group_size,
})

-- DuckDB：同一批行（先过 CSV），同一个行组大小
local csv_path = directory .. "/rows.csv"
local lines = { "id,country,note" }
for _, row in rows do
	table.insert(lines, row.id .. "," .. row.country .. "," .. row.note)
end
io.write(csv_path, table.concat(lines, "\n"))

local theirs_path = directory .. "/theirs.parquet"
local run = os.execute(
	"dudb sql \"COPY (SELECT * FROM read_csv('" .. csv_path .. "')) TO '" .. theirs_path
		.. "' (FORMAT PARQUET, COMPRESSION ZSTD, ROW_GROUP_SIZE "
		.. tostring(f.params.row_group_size) .. ")\""
)
if not run.ok then
	print("（跳过：这一格要本机有 dudb）")
	return
end

--- 每一列的字节，按列名对齐。
local function by_name(file)
	local out = {}
	for _, column in pqt.columns(file).columns do
		out[column.name] = column
	end
	return out
end

local ours_columns = by_name(ours_path)
local theirs_columns = by_name(theirs_path)

local ours_facts = pqt.info(ours_path)
local theirs_facts = pqt.info(theirs_path)
print(string.format("同一批行（%d 行，行组 %d 行）：我们 %d 字节， DuckDB %d 字节",
	f.params.rows, f.params.row_group_size, ours.bytes, theirs_facts.size_bytes))
print("")
print(string.format("%-14s %12s %12s %10s", "column", "我们", "DuckDB", "差"))
for name, column in pairs(ours_columns) do
	local other = theirs_columns[name]
	if other then
		local difference = column.bytes - other.bytes
		print(string.format("%-14s %12d %12d %9d%s", name, column.bytes, other.bytes,
			difference, difference == 0 and "" or
				(difference > 0 and "  ← 我们大" or "  ← 我们小")))
	end
end

-- 列之外的那几笔：页脚、页索引、bloom filter。
-- **差多少就是那一笔的功劳** —— 列加起来的差与整份文件的差常常对不上，差在元数据上。
print("")
print(string.format("%-14s %12s %12s %10s", "元数据", "我们", "DuckDB", "差"))
for _, part in ipairs({
	{ "页脚", "footer_bytes" },
	{ "页索引", "page_index_bytes" },
	{ "bloom filter", "bloom_filter_bytes" },
}) do
	local mine = ours_facts[part[2]]
	local theirs = theirs_facts[part[2]]
	print(string.format("%-14s %12d %12d %9d%s", part[1], mine, theirs, mine - theirs,
		mine == theirs and "" or (mine > theirs and "  ← 我们大" or "  ← 我们小")))
end
