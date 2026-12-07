--[[
实验 01 · 元数据的账（一个文件的钱花在哪）
=========================================

量什么：一个 parquet 文件的字节分五处 —— **数据页 · 字典页 · 页索引 · bloom filter · 页脚**。
读者在读任何数据之前先付页脚（还要先付页索引与 bloom filter 才读得到数据），
所以「元数据」不是零头。

**原来的做法（Python + pyarrow）**：pyarrow 只给「列块多大」，其余几处要自己按文件的
字节布局切一遍：读页脚的长度，算出页脚从哪儿开始，往前找数据结束的地方，剩下的
就是页索引与 bloom filter —— 再靠猜 thrift 结构认出那是 bloom filter。

```python
# acct.py —— 按字节布局把文件切开
import pyarrow.parquet as pq

def account(path):
    md = pq.ParquetFile(path).metadata
    size = os.path.getsize(path)
    total_chunk = 0
    for i in range(md.num_row_groups):
        for j in range(md.row_group(i).num_columns):
            c = md.row_group(i).column(j)
            total_chunk += c.total_compressed_size
    footer = md.serialized_size
    # 剩下的：页索引 + bloom filter + 8 字节的尾巴
    index_bytes = size - footer - 8 - total_chunk
    print("footer", footer, "index region", index_bytes)
```

**用 pqt + Lua 怎么做**：pqt 现在自己报得出这几项（`pqt info` / `pqt.lookup_cost`），
脚本只负责把它们排成一张账。下面这个版本不需要 pyarrow，也不需要猜 thrift。

	pqt script lab/01-metadata-cost.luau
]]

local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-lab"
os.mkdir(directory)

local path = arg[1] or (here .. "/../test/rows.parquet")

--- 把一个文件的钱算成一笔一笔的账。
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
	print(string.format("%s（%d 字节 · %d 行组 · %d 列 · %d 页）", label, total,
		facts.row_groups, facts.columns, facts.page_count))
	for _, part in ipairs(parts) do
		print(string.format("  %-14s %10d  %5.1f%%", part[1], part[2],
			total > 0 and 100 * part[2] / total or 0))
	end
	-- 读者先付的那一笔：页脚 + 页索引 + bloom filter（读数据之前就要拿到）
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
local rows = {}
for batch in pqt.rows(path, 4096) do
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
