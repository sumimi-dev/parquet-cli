-- 实验：换个写法，看它多重；一次查找要读多少。
--
-- 这一格来自 parquet-cli#1（主人开的）：页脚多大、一次查找读多少、
-- 每行组的统计、再写一遍比大小。

local function check(ok, message)
	if not ok then error(message, 2) end
end

local path = "/tmp/pqt-test-06.parquet"

local rows = {}
for i = 1, 20000 do
	table.insert(rows, { id = i, country = "country-" .. tostring(i % 5) })
end
pqt.write(path, rows, { row_group_size = 2000 })

-- 一次查找读多少
local cost = pqt.lookup_cost(path)
check(cost.footer_bytes > 0, "页脚得有字节")
check(cost.lookup_reads_typical > cost.footer_bytes, "一次查找要读页脚加行组")
check(cost.lookup_reads_worst >= cost.lookup_reads_typical, "最坏的不该比典型的便宜")
check(#cost.rows_per_group == 10, "应该有 10 个行组，其实是 " .. tostring(#cost.rows_per_group))

-- 换个写法
local plain = pqt.bench(path, {})
local zstd = pqt.bench(path, { compression = "zstd", compression_level = 19 })
check(zstd.runs[1].bytes < plain.runs[1].bytes,
	"zstd:19 应该比默认的小：" .. tostring(zstd.runs[1].bytes) .. " 对 " .. tostring(plain.runs[1].bytes))

-- 每行组的统计：每列在每个行组里的 min/max
local columns = pqt.columns(path)
local id_column = columns.columns[1]   -- Luau 的下标从 1 起
check(#id_column.row_groups == 10, "id 列应该有 10 个行组的统计")
check(id_column.row_groups[1].min < id_column.row_groups[2].min,
	"排过序的行组，min 应该一个比一个大")

print("OK  一次查找读 " .. tostring(cost.lookup_reads_typical) .. " 字节；zstd:19 比默认小 "
	.. tostring(plain.runs[1].bytes - zstd.runs[1].bytes) .. " 字节")
