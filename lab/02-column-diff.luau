local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local f = loadstring(io.read(here .. "/../test/fixture.luau"), here .. "/../test/fixture.luau")()

local function columns(path)
	local out = {}
	for _, column in pqt.columns(path).columns do
		out[column.name] = column
	end
	return out
end

local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-lab"
os.mkdir(directory)
local rows = f.rows("sorted")
local ours_path = directory .. "/ours.parquet"
local theirs_path = directory .. "/theirs.parquet"
pqt.write(ours_path, rows, { compression = "zstd", row_group_size = f.params.row_group_size })
local csv = directory .. "/rows.csv"
local lines = { "id,country,note" }
for _, row in rows do
	table.insert(lines, row.id .. "," .. row.country .. "," .. row.note)
end
io.write(csv, table.concat(lines, "\n"))
os.execute(string.format(
	"dudb sql \"COPY (SELECT * FROM read_csv('%s')) TO '%s' (FORMAT PARQUET, COMPRESSION ZSTD, ROW_GROUP_SIZE %d)\"",
	csv, theirs_path, f.params.row_group_size))

local a = columns(ours_path)
local b = columns(theirs_path)
local a_facts = pqt.info(ours_path)
local b_facts = pqt.info(theirs_path)
print(string.format("A = %s  %d 行组  footer %d", ours_path, a_facts.row_groups, a_facts.metadata_bytes))
print(string.format("B = %s  %d 行组  footer %d", theirs_path, b_facts.row_groups, b_facts.metadata_bytes))
print(string.format("\n%-18s%12s%12s%12s%8s  encodings", "column", "A bytes", "B bytes", "差", "差%"))
local total_a, total_b = 0, 0
for name, column in pairs(a) do
	local other = b[name]
	local ca, cb = column.bytes, other and other.bytes or 0
	total_a = total_a + ca
	total_b = total_b + cb
	local diff = cb - ca
	print(string.format("%-18s%12d%12d%12d%7.1f%%  %s%s", name, ca, cb, diff,
		ca > 0 and 100 * diff / ca or 0, table.concat(column.encodings, ","),
		diff > 0 and "  ← B 大" or (diff < 0 and "  ← B 小" or "")))
end
print(string.format("%-18s%12d%12d%12d%7.1f%%", "合计", total_a, total_b, total_b - total_a,
	total_a > 0 and 100 * (total_b - total_a) / total_a or 0))
