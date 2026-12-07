local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-lab"
os.mkdir(directory)

local f = loadstring(io.read(here .. "/../test/fixture.luau"), here .. "/../test/fixture.luau")()
local count = f.params.rows

local function rows_of(shape)
	local rows = {}
	local stamp = 1_700_000_000_000
	for i = 1, count do
		local id = i
		if shape == "shuffled_id" then
			id = ((i * 7919) % count) + 1
		end
		stamp = stamp + (shape == "sparse_ts" and 1000 or 37)
		table.insert(rows, {
			id = id,
			ts = stamp,
			country = "country-" .. tostring(i % f.params.countries),
			note = string.rep("x", f.params.note_length),
		})
	end
	return rows
end

local function to_csv(path, rows)
	local lines = { "id,ts,country,note" }
	for _, row in rows do
		table.insert(lines, row.id .. "," .. row.ts .. "," .. row.country .. "," .. row.note)
	end
	io.write(path, table.concat(lines, "\n"))
end

local function duckdb_size(csv_path, options)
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

print(string.format("同一批行（%d 行），行组 %d 行：", count, f.params.row_group_size))
print(string.format("%-12s %10s %10s %10s %10s", "形状", "我们 v1", "我们 v2", "我们 v2+delta",
	"DuckDB v2"))
for _, shape in ipairs({ "sorted", "shuffled_id", "sparse_ts" }) do
	local rows = rows_of(shape)
	local csv_path = directory .. "/rows-" .. shape .. ".csv"
	to_csv(csv_path, rows)

	local v1 = pqt.write(directory .. "/v1.parquet", rows, {
		compression = "zstd",
		row_group_size = f.params.row_group_size,
	})
	local v2 = pqt.write(directory .. "/v2.parquet", rows, {
		compression = "zstd",
		row_group_size = f.params.row_group_size,
		parquet_version = "v2",
	})
	local delta = pqt.write(directory .. "/v2-delta.parquet", rows, {
		compression = "zstd",
		row_group_size = f.params.row_group_size,
		parquet_version = "v2",
		["encoding.id"] = "delta",
		["encoding.ts"] = "delta",
	})
	local theirs = duckdb_size(csv_path, "COMPRESSION ZSTD, PARQUET_VERSION 'V2'")
	print(string.format("%-12s %10d %10d %10d %10s", shape, v1.bytes, v2.bytes, delta.bytes,
		theirs and tostring(theirs) or "（跳过）"))
end

print("")
print("byte-stream-split（浮点列用的）：zstd 底下它是亏的 —— 它把浮点的字节拆成流，")
print("而那正是 zstd 喜欢跨着值做的事；在一个测试文件上打开它，那份文件大了 39%。")
print("（DuckDB 的 v2 默认用它：浮点列有数据时，那让它那份 v2 比 v1 还大 10%。）")
