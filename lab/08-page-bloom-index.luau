local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-lab"
os.mkdir(directory)

local f = loadstring(io.read(here .. "/../test/fixture.luau"), here .. "/../test/fixture.luau")()
local rows = f.rows("sorted")

local path = directory .. "/per-column.parquet"
pqt.write(path, rows, {
	compression = "zstd",
	row_group_size = f.params.row_group_size,
	write_bloom_filter = "on",
})

local facts = pqt.info(path)
print(string.format("%s（%d 字节 · %d 行组 · %d 列）", path, facts.size_bytes,
	facts.row_groups, facts.columns))
print("")
print(string.format("%-14s %10s %10s %10s %8s %8s", "column", "整列", "数据页", "字典页",
	"filter", "页数"))
for _, column in pqt.columns(path).columns do
	print(string.format("%-14s %10d %10d %10d %8d %8d", column.name, column.bytes,
		column.data_bytes, column.dictionary_bytes, column.bloom_filter_bytes,
		column.page_count))
end
print("")
print(string.format("整份：bloom filter %d 个共 %d 字节 · 页索引 %d 字节 · 页脚 %d 字节",
	facts.bloom_filter_count, facts.bloom_filter_bytes, facts.page_index_bytes,
	facts.metadata_bytes))
print("（页数要文件写了页索引才数得出来 —— 读页索引用 PageIndexPolicy::Optional，")
print("  arrow-rs 的默认是 Skip，不读。）")
