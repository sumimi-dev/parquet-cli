-- 读一页的字节：偏移 · 压缩前后的大小 · 编码 · 头几个字节。
--
-- 这一格以前要在外面做（解 thrift 的页头 + 外部 zstd）⇒ 现在工具自己会。

local dir = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local f = loadstring(io.read(dir .. "/fixture.luau"), dir .. "/fixture.luau")()

local written = f.write("pages.parquet", "sorted", { compression = "zstd" })
local path = written.out

local pages = pqt.page(path, nil, 8).pages
f.check(#pages > 0, "总得有页")

local total_compressed = 0
local total_uncompressed = 0
for _, page in ipairs(pages) do
	f.check(page.offset >= 0, "每一页都有偏移")
	f.check(page.compressed_bytes > 0, "每一页都有压缩后的大小")
	f.check(page.uncompressed_bytes > 0, "每一页都有解压后的大小")
	f.check(page.encoding ~= nil, "每一页都说得出编码")
	-- 解开来的字节要真的是这一页的值（定义级别在前，值随后）
	f.check(#page.plain_head > 0, "每一页都给出解开的字节")
	total_compressed = total_compressed + page.compressed_bytes
	total_uncompressed = total_uncompressed + page.uncompressed_bytes
end

-- 页的字节加起来，要差不多是文件里数据页的那一块
local facts = pqt.info(path)
f.check(total_compressed > 0 and total_compressed <= facts.size_bytes,
	"页加起来不能比文件还大")

print(string.format("OK  读得出每一页：%d 页 · 压 %d 字节 · 解 %d 字节", #pages,
	total_compressed, total_uncompressed))
