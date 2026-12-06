-- 钱花在哪：每一列占多少，占全文件多少。
--
-- 用法：pqt script examples/where-do-the-bytes-go.luau <某个 parquet 文件>

local file = arg[1]
if not file then
	print("用法：pqt script examples/where-do-the-bytes-go.luau <file>")
	return
end

local columns = pqt.columns(file)
local rows = {}
for _, column in columns.columns do
	table.insert(rows, { column = column, share = column.share })
end
table.sort(rows, function(left, right) return left.share > right.share end)

for _, row in rows do
	print(string.format("%8.2f%%  %-24s %10d 字节  %s", row.share * 100, row.column.name, row.column.compressed_size, row.column.type))
end
