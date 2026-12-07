local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-lab"
os.mkdir(directory)

local f = loadstring(io.read(here .. "/../test/fixture.luau"), here .. "/../test/fixture.luau")()
local rows = f.rows("sorted")

local source = directory .. "/source.parquet"
pqt.write(source, rows, {
	compression = "zstd",
	row_group_size = f.params.row_group_size,
})

local with_bloom = directory .. "/with-bloom.parquet"
local without_bloom = directory .. "/without-bloom.parquet"
pqt.write(with_bloom, rows, {
	compression = "zstd",
	row_group_size = f.params.row_group_size,
	write_bloom_filter = "on",
})
pqt.write(without_bloom, rows, {
	compression = "zstd",
	row_group_size = f.params.row_group_size,
	write_bloom_filter = "off",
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

print("「数据与页脚之间那一段是什么」—— 不用猜字节，问就行：")
print(string.format("%-28s %10s %8s %10s %10s", "文件", "整份", "filter 个数", "filter 字节",
	"页索引字节"))
local function line(label, path)
	local facts = pqt.info(path)
	print(string.format("%-28s %10d %8d %10d %10d", label, facts.size_bytes,
		facts.bloom_filter_count, facts.bloom_filter_bytes, facts.page_index_bytes))
end
line("我们 · 带 bloom filter", with_bloom)
line("我们 · 不带", without_bloom)
if run.ok then
	line("DuckDB（默认带）", theirs_path)
else
	print("（跳过 DuckDB 那一格：要本机有 dudb）")
end
print("")
print("DuckDB 的规矩（源码注释写明）：「一列的不同值超过行组大小的五分之一，")
print("就放弃 bloom filter 与字典」—— 它写的 filter 个数少，是因为它会放弃。")
