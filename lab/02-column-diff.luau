local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-lab"
os.mkdir(directory)

local f = loadstring(io.read(here .. "/../test/fixture.luau"), here .. "/../test/fixture.luau")()
local rows = f.rows("sorted")

local ours_path = directory .. "/ours.parquet"
local ours = pqt.write(ours_path, rows, {
	compression = "zstd",
	row_group_size = f.params.row_group_size,
})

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
