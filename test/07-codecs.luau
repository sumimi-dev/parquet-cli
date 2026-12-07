-- 各个压缩器的三笔账：写多久 · 多大 · 读多久。
--
-- **只动一个变量**：压缩器（其余全是统一参数）。
-- 时间的断言留得很松（机器会抖），**大小**才是硬的那一头。

local dir = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local f = loadstring(io.read(dir .. "/fixture.luau"), dir .. "/fixture.luau")()

local rows = f.rows()
local codecs = {
	{ name = "none", options = { compression = "none" } },
	{ name = "snappy", options = { compression = "snappy" } },
	{ name = "lz4", options = { compression = "lz4" } },
	{ name = "gzip", options = { compression = "gzip", compression_level = 6 } },
	{ name = "brotli", options = { compression = "brotli", compression_level = 6 } },
	{ name = "zstd1", options = { compression = "zstd", compression_level = 1 } },
	{ name = "zstd9", options = { compression = "zstd", compression_level = 9 } },
	{ name = "zstd19", options = { compression = "zstd", compression_level = 19 } },
}

local sizes = {}
local lines = {}
for _, codec in codecs do
	local plan = f.plan(codec.options)
	local t0 = os.clock()
	local written = pqt.write(dir .. "/codec-" .. codec.name .. ".parquet", rows, plan)
	local write_time = os.clock() - t0

	local t1 = os.clock()
	local count = 0
	for batch in pqt.rows(written.out, 8192) do
		count = count + #batch
	end
	local read_time = os.clock() - t1

	f.check(count == f.params.rows, "读回来的行数不对：" .. tostring(count))
	sizes[codec.name] = written.bytes
	table.insert(lines, string.format("  %-8s 写 %5.2f 秒  %9d 字节  读 %5.2f 秒",
		codec.name, write_time, written.bytes, read_time))
end

-- 压缩器之间是量级的差距（这份数据上：zstd 比不压缩小四倍多，snappy 小一半）
f.check(sizes.none > sizes.snappy * 1.2,
	"压缩应该小不少：" .. tostring(sizes.none) .. " 对 " .. tostring(sizes.snappy))
f.check(sizes.snappy > sizes.zstd1, "zstd:1 应该比 snappy 小")
f.check(sizes.gzip > sizes.zstd1, "zstd:1 应该比 gzip:6 小")
-- 级别几乎不值：这个规模上 zstd:19 与 zstd:1 差在噪声里（20 万行时 zstd:19 小 7.5%，
-- 但写慢四倍 ⇒ 级别是坏买卖）
f.check(sizes.zstd1 > sizes.zstd19 * 0.8 and sizes.zstd1 < sizes.zstd19 * 1.2,
	"zstd 的级别在这个规模上差不了多少：" .. tostring(sizes.zstd1) .. " 对 " .. tostring(sizes.zstd19))

print(string.format("OK  各压缩器（不压缩 %d 字节）：", sizes.none))
for _, line in lines do print(line) end
