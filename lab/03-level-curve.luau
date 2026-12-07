local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local f = loadstring(io.read(here .. "/../test/fixture.luau"), here .. "/../test/fixture.luau")()
local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-lab"
os.mkdir(directory)

local function duckdb_size(csv, out, level)
	local options = string.format("FORMAT PARQUET, COMPRESSION ZSTD, COMPRESSION_LEVEL %d", level)
	os.execute(string.format(
		"dudb sql \"COPY (SELECT * FROM read_csv('%s')) TO '%s' (%s)\"", csv, out, options))
	return pqt.info(out).size_bytes
end

local function ours_size(src, level)
	return pqt.bench(src, { compression = "zstd", compression_level = level }).runs[1].bytes
end

local rows = f.rows("sorted")
local csv = directory .. "/rows.csv"
local lines = { "id,country,note" }
for _, row in rows do
	table.insert(lines, row.id .. "," .. row.country .. "," .. row.note)
end
io.write(csv, table.concat(lines, "\n"))

local duck = directory .. "/rows-duckdb.parquet"
duckdb_size(csv, duck, 1)
for _, level in ipairs({ 1, 2, 3, 9, 19 }) do
	local d = duckdb_size(csv, directory .. "/tmp-d.parquet", level)
	local o = ours_size(duck, level)
	print(string.format("  %7d %12d %12d %+8.1f%%%s", level, d, o, 100 * (o - d) / d,
		o < d and "  ← 我们更小" or ""))
end
