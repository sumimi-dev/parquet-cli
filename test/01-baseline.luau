-- 基线：统一参数写出来的那份文件，它的数在这里定下来。
--
-- 别的脚本只动一个变量；要改基线，改 params.json。

local dir = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local f = loadstring(io.read(dir .. "/fixture.luau"), dir .. "/fixture.luau")()

local written = f.write("baseline.parquet")
local facts = pqt.info(written.out)

f.check(facts.rows == f.params.rows,
	"行数应该是 " .. f.params.rows .. "，其实是 " .. tostring(facts.rows))
f.check(facts.columns == 3, "应该是 3 列，其实是 " .. tostring(facts.columns))
f.check(facts.row_groups == f.params.rows / f.params.row_group_size,
	"行组数应该是 " .. tostring(f.params.rows / f.params.row_group_size)
		.. "，其实是 " .. tostring(facts.row_groups))

-- 每列的字节：连着的数最贵，值都一样的文本几乎不要钱
local columns = pqt.columns(written.out)
local by_name = {}
for _, column in columns.columns do
	by_name[column.name] = column
end
f.check(by_name.id.bytes > by_name.note.bytes,
	"一万多个不同的数应该比一列一样的文本贵："
		.. tostring(by_name.id.bytes) .. " 对 " .. tostring(by_name.note.bytes))
f.check(by_name.country.bytes < by_name.id.bytes,
	"七个值的字符串列应该最便宜")

-- 每一列的字节加起来不超过文件
local sum = 0
for _, column in columns.columns do
	sum = sum + column.bytes
end
f.check(sum <= facts.size_bytes, "各列加起来不该超过文件大小")

-- 一次查找读多少
local cost = pqt.lookup_cost(written.out)
f.check(cost.footer_bytes > 0, "页脚得有字节")
f.check(cost.lookup_reads_typical > cost.footer_bytes, "一次查找要读页脚加行组")

print(string.format("OK  基线：%d 行 · %d 字节 · 页脚 %d · 一次查找读 %d",
	facts.rows, facts.size_bytes, cost.footer_bytes, cost.lookup_reads_typical))
