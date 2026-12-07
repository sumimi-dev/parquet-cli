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

local source = directory .. "/source.parquet"
pqt.write(source, rows, {
	compression = "zstd",
	row_group_size = f.params.row_group_size,
})

local probe = os.execute(
	"dudb sql \"COPY (SELECT * FROM read_csv('" .. csv_path .. "')) TO '"
		.. directory .. "/probe.parquet' (FORMAT PARQUET)\""
)
if not probe.ok then
	print("（跳过：这一格要本机有 dudb）")
	return
end

print(string.format("同一批行（%d 行），同一个行组大小（%d 行）：",
	f.params.rows, f.params.row_group_size))
print("（这份数据很小，元数据会盖过压缩的差别 ⇒ 一起看数据页那一栏）")
print(string.format("%-6s %10s %10s %10s %10s %8s", "级别", "我们", "DuckDB", "我们的数据页",
	"它的数据页", "差"))
for _, level in ipairs({ 1, 2, 3, 9, 19 }) do
	local bench = pqt.bench(source, { compression = "zstd", compression_level = level })
	local ours = bench.runs[1].bytes
	local ours_path = directory .. "/ours-level.parquet"
	pqt.write(ours_path, rows, {
		compression = "zstd",
		compression_level = level,
		row_group_size = f.params.row_group_size,
	})
	local ours_data = pqt.info(ours_path).data_bytes

	local theirs_path = directory .. "/theirs.parquet"
	local run = os.execute(
		"dudb sql \"COPY (SELECT * FROM read_csv('" .. csv_path .. "')) TO '" .. theirs_path
			.. "' (FORMAT PARQUET, COMPRESSION ZSTD, COMPRESSION_LEVEL " .. tostring(level)
			.. ", ROW_GROUP_SIZE " .. tostring(f.params.row_group_size) .. ")\""
	)
	if not run.ok then
		print("（DuckDB 那一格跑不了，跳过）")
		break
	end
	local theirs_facts = pqt.info(theirs_path)
	print(string.format("%-6d %10d %10d %10d %10d %7d%s", level, ours, theirs_facts.size_bytes,
		ours_data, theirs_facts.data_bytes, ours_data - theirs_facts.data_bytes,
		ours_data == theirs_facts.data_bytes and "" or
			(ours_data > theirs_facts.data_bytes and "  我们大" or "  我们小")))
end
