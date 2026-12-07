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
