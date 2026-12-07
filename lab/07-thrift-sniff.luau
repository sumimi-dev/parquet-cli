--[[
实验 07 · 从字节认出 thrift（那 1.81 MB 到底是什么）
====================================================

量什么：**文件里有一段没人告诉你的字节，它是什么？**
2026-12-07 的那一段：DuckDB 写的文件，数据与页脚之间有 1,812,057 字节，
pyarrow 说「没有页索引」，源码里也没有写页索引的代码 ⇒ 只能去看那些字节。

**原来的做法（Python 猜 thrift）**：把那段字节倒出来，按 thrift compact protocol 的
编码去认结构 —— `15 40` 是「字段 1，整数，值 32」，接着 `1c` 是「一个 12 个元素的
布尔列表」…… 认出那是 **BloomFilterHeader**（`numBytes` + 算法 + 压缩 + 散列），
后面跟着的就是 filter 本体。

```python
# 那 94 字节（一个小文件里同样的东西）长这样：
# 15 40 1c 1c 00 00 1c 1c 00 00 1c 1c 00 00 00 09 41 14 08 03 04 05 20 00 ...
#     ^^ ^^
#     |  +-- numBytes = 32（zigzag 解码）
#     +----- 字段 1，类型 I32 ⇒ BloomFilterHeader.numBytes
```

**用 pqt + Lua 怎么做：不必猜了。** arrow-rs 直接知道每个列块的 bloom filter 在哪儿、
多长 ⇒ **pqt 现在自己报得出**：`pqt info` 的 `bloom_filter_bytes` 与 `bloom_filter_count`。
（数出来 DuckDB 那份是 598 个、共 1,812,057 字节；我们那份 1,475 个、共 11,836,137 字节。）

**这一格在 pqt 里的样子**：把「那一段是什么」问出来，而不是去猜字节。

	pqt script lab/07-thrift-sniff.luau
]]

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

-- 我们写两份：一份带 bloom filter，一份不带。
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

-- DuckDB 那一份（它默认就写 bloom filter）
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
