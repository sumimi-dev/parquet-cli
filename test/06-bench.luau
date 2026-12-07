-- 换写法：一次只动一个旋钮。
--
-- 这一格来自 parquet-cli#1（主人开的）与 sumimi 的压缩实验。
-- 基线是同一份文件 ⇒ 每一次只动一个设置 ⇒ 那些数可以横向比。

local dir = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local f = loadstring(io.read(dir .. "/fixture.luau"), dir .. "/fixture.luau")()

local written = f.write("bench.parquet")

-- 基线用**同一份设置**（页脚里没有压缩级别 ⇒ 「文件自己的设置」那个基线用的是默认级别）
local base = pqt.bench(written.out, f.plan()).runs[1].bytes

local cases = {
	{ name = "zstd:19", options = { compression = "zstd", compression_level = 19 } },
	{ name = "snappy", options = { compression = "snappy" } },
	{ name = "字典关掉", options = { dictionary = "off" } },
	{ name = "行组一千", options = { row_group_size = 1000 } },
	{ name = "写 bloom filter", options = { write_bloom_filter = "on" } },
	{ name = "统计截断到 16", options = { statistics_truncate_length = 16 } },
}

local lines = {}
for _, case in cases do
	local bytes = pqt.bench(written.out, f.plan(case.options)).runs[1].bytes
	table.insert(lines, string.format("%-18s %10d 字节（%+.1f%%）", case.name, bytes,
		100 * (bytes - base) / base))
end

-- 基线是 zstd:9 ⇒ 拿 snappy 比：它该更大
local snappy = pqt.bench(written.out, f.plan({ compression = "snappy" })).runs[1].bytes
f.check(snappy > base, "snappy 应该比 zstd 大：" .. tostring(snappy) .. " 对 " .. tostring(base))

-- 关掉字典：**这份数据上反而更小** —— id 是连着的，字典是倒贴；
-- 而 country 只有七个数，字典是赚的 ⇒ **全局开关是错的工具，要按列**（`dictionary.id=off`）。
local no_dictionary = pqt.bench(written.out, f.plan({ dictionary = "off" })).runs[1].bytes
f.check(no_dictionary < base,
	"这份数据上关掉字典应该更小：" .. tostring(no_dictionary) .. " 对 " .. tostring(base))

-- 按列关：id 这一列不要字典，country 那一列要
local per_column = pqt.bench(written.out, f.plan({ ["dictionary.id"] = "off" })).runs[1].bytes
f.check(per_column <= base,
	"只给 id 关掉字典不该比全关大：" .. tostring(per_column) .. " 对 " .. tostring(base))

-- 一次查找读多少（基线）
local cost = pqt.lookup_cost(written.out)
f.check(cost.lookup_reads_typical > cost.footer_bytes, "一次查找要读页脚加行组")

print("OK  基线 " .. tostring(base) .. " 字节")
for _, line in lines do
	print("    " .. line)
end
