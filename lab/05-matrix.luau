local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-lab"
os.mkdir(directory)

local f = loadstring(io.read(here .. "/../test/fixture.luau"), here .. "/../test/fixture.luau")()
local rows = f.rows("sorted")

local base = {
	compression = "zstd",
	row_group_size = f.params.row_group_size,
}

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
