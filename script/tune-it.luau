-- 调一份写法，然后看它多重。
--
-- 词表是 DuckDB 的：compression / compression_level / row_group_size /
-- dictionary / write_bloom_filter / write_page_index / parquet_version …
--
-- 用法：pqt script examples/tune-it.luau <某个 parquet 文件>

local file = arg[1]
if not file then
	print("用法：pqt script examples/tune-it.luau <file>")
	return
end

-- 我们自己加的那一个：一列的不同值超过行数的这个比例，字典就不划算
local plans = {
	{ name = "文件自己的设置", options = {} },
	{ name = "zstd:19", options = { compression = "zstd", compression_level = 19 } },
	{ name = "zstd:19 + 按列判断字典", options = { compression = "zstd", compression_level = 19, dictionary_compression_ratio_threshold = 0.5 } },
	{ name = "十万行一个行组", options = { row_group_size = 100000 } },
	{ name = "写 bloom filter", options = { write_bloom_filter = "on" } },
}

for _, plan in plans do
	local result = pqt.bench(file, plan.options)
	local bytes = result.runs[1].bytes
	print(string.format("%-28s %10d 字节", plan.name, bytes))
end
