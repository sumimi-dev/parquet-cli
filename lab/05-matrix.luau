local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local f = loadstring(io.read(here .. "/../test/fixture.luau"), here .. "/../test/fixture.luau")()
local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-lab"
os.mkdir(directory)

local source = arg[1] or f.write("matrix-source.parquet", "sorted", { compression = "zstd" }).out
local rows = {}
for batch in pqt.rows(source, 4096) do
	for _, row in batch do
		table.insert(rows, row)
	end
end
local csv = directory .. "/rows.csv"
local lines = { "id,country,note" }
for _, row in rows do
	table.insert(lines, row.id .. "," .. row.country .. "," .. row.note)
end
io.write(csv, table.concat(lines, "\n"))

local function duck(version, level)
	local out = directory .. "/m-d-v" .. version .. "-l" .. level .. ".parquet"
	local option = version == 2 and ", PARQUET_VERSION 'V2'" or ""
	os.execute(string.format(
		"dudb sql \"COPY (SELECT * FROM read_csv('%s')) TO '%s' (FORMAT PARQUET, COMPRESSION ZSTD, COMPRESSION_LEVEL %d, ROW_GROUP_SIZE %d%s)\"",
		csv, out, level, f.params.row_group_size, option))
	return pqt.info(out).size_bytes
end

local function ours(settings)
	local plan = { compression = "zstd", compression_level = 1, row_group_size = f.params.row_group_size }
	for key, value in pairs(settings) do
		plan[key] = value
	end
	local ok, written = pcall(pqt.write, directory .. "/m-o.parquet", rows, plan)
	return ok and written.bytes or nil
end

local cells = {}
for _, level in ipairs({ 1, 19 }) do
	cells[#cells + 1] = { "DuckDB v1 级别 " .. level, duck(1, level) }
	cells[#cells + 1] = { "我们   v1 级别 " .. level, ours({ compression_level = level }) }
	cells[#cells + 1] = { "DuckDB v2 级别 " .. level, duck(2, level) }
	cells[#cells + 1] = { "我们   v2 级别 " .. level, ours({ compression_level = level, parquet_version = "v2" }) }
	cells[#cells + 1] = { "我们   v2 级别 " .. level .. " +页行数",
		ours({ compression_level = level, parquet_version = "v2", data_page_row_count_limit = 100000 }) }
	cells[#cells + 1] = { "我们   v2 级别 " .. level .. " +页行数 +无页索引",
		ours({ compression_level = level, parquet_version = "v2", data_page_row_count_limit = 100000, write_page_index = "off" }) }
end

local base = cells[1][2]
print(string.format("  %-34s%12s%16s", "写法", "字节", "对 DuckDB v1"))
for _, cell in ipairs(cells) do
	print(string.format("  %-34s%12d%+15.1f%%", cell[1], cell[2], 100 * (cell[2] - base) / base))
end
