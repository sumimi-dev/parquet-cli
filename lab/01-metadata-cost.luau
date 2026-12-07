-- 实验一 · **元数据的账**：一个文件的钱花在哪。
--
-- 文件的字节分五处：数据页 · 字典页 · 页索引 · bloom filter · 页脚。
-- 读者先付页脚（还要先付页索引与 bloom filter 才读得到数据），所以「元数据」不是零头。
--
-- 这一格以前要用 Python 加 pyarrow 手工算（把文件的字节按布局切一遍），
-- 现在 pqt 自己就说得出：`pqt info` 报 data_bytes / dictionary_bytes /
-- page_index_bytes / bloom_filter_bytes / footer_bytes。
--
-- 跑：pqt script lab/01-metadata-cost.luau [文件.parquet]

local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-lab"
os.mkdir(directory)

local path = arg[1] or (here .. "/../test/rows.parquet")

local function report(label, file)
	local facts = pqt.info(file)
	local total = facts.size_bytes
	local parts = {
		{ "数据页", facts.data_bytes },
		{ "字典页", facts.dictionary_bytes },
		{ "页索引", facts.page_index_bytes },
		{ "bloom filter", facts.bloom_filter_bytes },
		{ "页脚", facts.footer_bytes },
	}
	print(string.format("%s（%d 字节，%d 行组，%d 列，%d 页）", label, total,
		facts.row_groups, facts.columns, facts.page_count))
	for _, part in ipairs(parts) do
		print(string.format("  %-14s %10d  %5.1f%%", part[1], part[2],
			total > 0 and 100 * part[2] / total or 0))
	end
	-- 读者先付的那笔：页脚 + 页索引 + bloom filter
	local before = facts.footer_bytes + facts.page_index_bytes + facts.bloom_filter_bytes
	print(string.format("  %-14s %10d  %5.1f%%", "读数据前先付", before,
		total > 0 and 100 * before / total or 0))
	return facts
end

if not io.exists(path) then
	print("（没有那个文件：" .. path .. "）")
	return
end

report("这份文件", path)

-- 再写一遍：关掉 bloom filter 与页索引，看那两笔各值多少。
local source = path
local rows = {}
for batch in pqt.rows(source, 4096) do
	for _, row in batch do
		table.insert(rows, row)
	end
end

local without_bloom = pqt.write(directory .. "/no-bloom.parquet", rows, {
	compression = "zstd",
	write_bloom_filter = "off",
})
local without_index = pqt.write(directory .. "/no-index.parquet", rows, {
	compression = "zstd",
	write_page_index = "off",
})
print("")
print(string.format("同一批行重写一遍：关掉 bloom filter %d 字节 · 关掉页索引 %d 字节",
	without_bloom.bytes, without_index.bytes))
