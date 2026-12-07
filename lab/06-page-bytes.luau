--[[
实验 06 · 把数据页原样解出来（两个 writer 的字节到底差在哪）
==========================================================

量什么：**两边的字节是不是一样的东西**。2026-12-07 那一轮最要紧的一条发现就是靠它：
把两边的数据页原样解出来，才发现**同一个压缩级别上两个 writer 压得不一样**
（级别 1 时我们压得更狠，级别 19 时才拉平）—— 只看字节数是看不出这一点的。

**原来的做法（Python + 外部 zstd）**：按列块的偏移读出那一段字节，在里面找 zstd 帧的
魔数（`28 b5 2f fd`），把帧解出来，再跟另一边的解出来的东西逐字节比。

```python
# bytes.py —— 解出数据页，一个字节一个字节地对
ZSTD_MAGIC = b"\x28\xb5\x2f\xfd"

def chunk(path, rg, column):
    c = pq.ParquetFile(path).metadata.row_group(rg).column(column)
    with open(path, "rb") as handle:
        handle.seek(c.data_page_offset)
        return handle.read(c.total_compressed_size)

def inflate(raw):
    start = raw.find(ZSTD_MAGIC)
    payload = raw[start:]
    return subprocess.run(["zstd", "-d", "-c"], input=payload, capture_output=True).stdout

ours = inflate(chunk(ours_path, 0, 4))
theirs = inflate(chunk(theirs_path, 0, 4))
print("一样的字节：", ours[:common] == theirs[:common])
```

**用 pqt + Lua 怎么做**：`pqt.page` 直接给出每一页的偏移、压缩前后的大小、
以及**压缩字节与解开字节的头几��**（工具自己解 thrift 的页头、自己解 zstd）。
**同一个压缩级别上，两边的压缩字节不一样长** —— 这一格量到的就是它。

	pqt script lab/06-page-bytes.luau
]]

local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-lab"
os.mkdir(directory)

local f = loadstring(io.read(here .. "/../test/fixture.luau"), here .. "/../test/fixture.luau")()
local rows = f.rows("sorted")

-- 我们：zstd 级别 1
local ours_path = directory .. "/ours.parquet"
pqt.write(ours_path, rows, {
	compression = "zstd",
	compression_level = 1,
	row_group_size = f.params.row_group_size,
})

-- DuckDB：同一批行、同一个行组大小、同一个级别
local csv_path = directory .. "/rows.csv"
local lines = { "id,country,note" }
for _, row in rows do
	table.insert(lines, row.id .. "," .. row.country .. "," .. row.note)
end
io.write(csv_path, table.concat(lines, "\n"))

local theirs_path = directory .. "/theirs.parquet"
local run = os.execute(
	"dudb sql \"COPY (SELECT * FROM read_csv('" .. csv_path .. "')) TO '" .. theirs_path
		.. "' (FORMAT PARQUET, COMPRESSION ZSTD, COMPRESSION_LEVEL 1, ROW_GROUP_SIZE "
		.. tostring(f.params.row_group_size) .. ")\""
)
if not run.ok then
	print("（跳过：这一格要本机有 dudb）")
	return
end

--- 每一列的第一页：压多少、解多少、每个值多少字节、头几个字节是什么。
--- **两边页里的行数可能不同**（页的大小是各自定的）⇒ 要按「每个值」比，不是按页比。
--- 返回那一列的「每值多少字节」。
local function first_pages(label, path, column)
	local pages = pqt.page(path, nil, 12).pages
	local rate = nil
	print(label)
	for _, page in ipairs(pages) do
		if page.row_group == 0 and page.page == 0 and page.kind == "data" then
			local values = page.values or 1
			rate = page.compressed_bytes / values
			print(string.format("  %-10s 值 %6d  压 %7d  解 %7d  每值 %5.2f 字节  %-18s %s",
				page.column, values, page.compressed_bytes, page.uncompressed_bytes,
				rate, page.encoding or "-", page.compressed_head))
		end
	end
	return rate
end

print("同一个压缩级别（zstd 1）、同一批行、同一个行组大小 —— 两边的页：")
local ours_rate = first_pages("我们", ours_path)
local theirs_rate = first_pages("DuckDB", theirs_path)

print("")
if ours_rate and theirs_rate then
	local difference = 100 * (ours_rate - theirs_rate) / theirs_rate
	if difference < -1 then
		print(string.format("我们每值少压 %.1f%% ⇒ 同一个级别上我们压得更狠", -difference))
	elseif difference > 1 then
		print(string.format("我们每值多压 %.1f%% ⇒ 同一个级别上它压得更狠", difference))
	else
		print(string.format("每值一样（%.2f 对 %.2f 字节）⇒ 这一批数据上两个 writer 压得一样",
			ours_rate, theirs_rate))
	end
end
print("（真数据上级别 1 时我们压得更狠、级别 19 时才拉平 —— 见 lab/03-level-curve.luau）")
print("")
print("解开来的字节是那一页的值（定义级别在前）：")
for _, path in ipairs({ ours_path, theirs_path }) do
	local pages = pqt.page(path, "id", 24).pages
	print(string.format("  %s: %s", path:match("([^/]+)$") or path,
		pages[1] and pages[1].plain_head or "-"))
end
