local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local f = loadstring(io.read(here .. "/../test/fixture.luau"), here .. "/../test/fixture.luau")()
local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-lab"
os.mkdir(directory)

local function write_csv(path, rows)
	local lines = { "id,ts,country,note" }
	for _, row in rows do
		table.insert(lines, row.id .. "," .. row.ts .. "," .. row.country .. "," .. row.note)
	end
	io.write(path, table.concat(lines, "\n"))
end

local function duckdb_write(csv, out, level)
	os.execute(string.format(
		"dudb sql \"COPY (SELECT * FROM read_csv('%s')) TO '%s' (FORMAT PARQUET, COMPRESSION ZSTD, COMPRESSION_LEVEL %d)\"",
		csv, out, level))
	return pqt.info(out).size_bytes
end

local function pqt_write(src, out, settings)
	local plan = { compression = "zstd", compression_level = 1 }
	for _, setting in ipairs(settings) do
		plan[setting] = "v2"
	end
	local rows = {}
	for batch in pqt.rows(src, 4096) do
		for _, row in batch do
			table.insert(rows, row)
		end
	end
	return pqt.write(out, rows, plan).bytes
end

local function rows_of(shape)
	local rows = {}
	local stamp = 1_700_000_000_000
	for i = 1, f.params.rows do
		stamp = stamp + (shape == "sparse_ts" and 1000 or 37)
		table.insert(rows, {
			id = shape == "shuffled_id" and ((i * 7919) % f.params.rows) + 1 or i,
			ts = stamp,
			country = "country-" .. tostring(i % f.params.countries),
			note = string.rep("x", f.params.note_length),
		})
	end
	return rows
end

for _, shape in ipairs({ "sorted", "shuffled_id", "sparse_ts" }) do
	local rows = rows_of(shape)
	local csv = directory .. "/rows-" .. shape .. ".csv"
	write_csv(csv, rows)
	local duck = directory .. "/shape-duckdb.parquet"
	local duck_size = duckdb_write(csv, duck, 1)
	print(string.format("\n=== %s  (%d 行)", shape, f.params.rows))
	print(string.format("  DuckDB zstd:1          %10d", duck_size))
	for _, label in ipairs({ "我们 v1", "我们 v2" }) do
		local out = directory .. "/shape-ours.parquet"
		local settings = label == "我们 v2" and { "parquet_version" } or {}
		local size = pqt_write(duck, out, settings)
		print(string.format("  %-24s%10d   %+.1f%%", label, size, 100 * (size - duck_size) / duck_size))
	end
end
