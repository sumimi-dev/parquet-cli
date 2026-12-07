--[[
实验 06 · 把数据页原样解出来（两个 writer 的字节到底差在哪）
==========================================================

量什么：**两边的字节是不是一样的东西**。2026-12-07 那一轮最要紧的一条发现就是靠它：
把两边的数据页原样解出来，才发现**同一个压缩级别上两个 writer 压得不一样**
（级别 1 时我们压得更狠，级别 19 时才拉平）—— 只看字节数是看不出这一点的。

**原来的做法（Python + 外部 zstd）**：按列块的偏移读出那一段字节，在里面找 zstd 帧的
魔数（`28 b5 2f fd`），把帧解出来，再跟另一边的解出来的东西逐字节比。

```python
# bytes.py —— 解出数据页，一个字节一个字节地对
ZSTD_MAGIC = b"\x28\xb5\x2f\xfd"

def chunk(path, rg, column):
    c = pq.ParquetFile(path).metadata.row_group(rg).column(column)
    with open(path, "rb") as handle:
        handle.seek(c.data_page_offset)
        return handle.read(c.total_compressed_size)

def inflate(raw):
    start = raw.find(ZSTD_MAGIC)
    payload = raw[start:]
    return subprocess.run(["zstd", "-d", "-c"], input=payload, capture_output=True).stdout

ours = inflate(chunk(ours_path, 0, 4))
theirs = inflate(chunk(theirs_path, 0, 4))
print("一样的字节：", ours[:common] == theirs[:common])
```

**用 pqt + Lua 怎么做：今天还做不了。** 差两样东西：
**读某一页的原始字节** 与 **解 zstd**（Luau 的标准库没有 zstd，pqt 也没有「读一页的字节」这件事）。
⇒ **要 pqt 补一个能力**：`pqt page <文件> [--列 X]` ——
每一页的偏移、压缩前后的大小、头几个字节的十六进制。

下面这个版本量的是**今天能测的**：每一列有多少页、每页多大（从页索引读），
以及那几页合起来占多少字节。**页的大小就是压缩的上下文窗口** ——
页越大，压缩器能比对的远的东西越多。

	pqt script lab/06-page-bytes.luau
]]

local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-lab"
os.mkdir(directory)

local f = loadstring(io.read(here .. "/../test/fixture.luau"))()
local rows = f.rows("sorted")

local path = directory .. "/pages.parquet"
pqt.write(path, rows, {
	compression = "zstd",
	row_group_size = f.params.row_group_size,
	data_page_row_count_limit = 100000,
})

local facts = pqt.info(path)
print(string.format("%s（%d 字节 · %d 行组 · %d 列 · %d 页）", path, facts.size_bytes,
	facts.row_groups, facts.columns, facts.page_count))
print(string.format("数据页 %d 字节 · 字典页 %d 字节 · 页索引 %d 字节 · 页脚 %d 字节",
	facts.data_bytes, facts.dictionary_bytes, facts.page_index_bytes, facts.footer_bytes))
print("")
print(string.format("%-14s %10s %10s %8s %12s", "column", "字节", "数据页", "页数", "每页平均"))
for _, column in pqt.columns(path).columns do
	local pages = column.page_count
	local average = pages > 0 and math.floor(column.data_bytes / pages) or 0
	print(string.format("%-14s %10d %10d %8d %12d", column.name, column.bytes,
		column.data_bytes, pages, average))
end
print("")
print("要真正看字节（两边的页是不是一样的东西），要 pqt 多一个 `pqt page`：")
print("读某一页的原始字节、把它解开 —— Luau 两样都做不了。")
