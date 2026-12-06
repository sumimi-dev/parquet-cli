-- 实验：从 Lua 写一份 parquet，再量它。
--
-- 这一格来自 sumimi 的 column_cost / parquet_shard_size：同一批行，每列占多少字节、
-- 占全文件多少。pqt 能不能从「一份数据」出发把这些数说出来。

local function check(ok, message)
	if not ok then error(message, 2) end
end

local path = "/tmp/pqt-test-01.parquet"

-- 一批行：一列是连着的数（好压），一列是七个值来回（字典），一列是长文本（不好压）
local rows = {}
for i = 1, 10000 do
	table.insert(rows, { id = i, country = "country-" .. tostring(i % 7), note = string.rep("x", 40) })
end

local written = pqt.write(path, rows, { compression = "zstd", compression_level = 9 })
check(written.bytes > 0, "写出来的文件得有字节")

local facts = pqt.info(path)
check(facts.rows == 10000, "行数应该是 10000，其实是 " .. tostring(facts.rows))
check(facts.columns == 3, "列数应该是 3，其实是 " .. tostring(facts.columns))

local columns = pqt.columns(path)
local by_name = {}
for _, column in columns.columns do
	by_name[column.name] = column
end

check(by_name.id ~= nil, "应该有 id 列")
check(by_name.id.share > 0, "id 列得有份额")
-- 值都一样的列几乎不要钱（字典里就一个值）；一万个不同的数才要字节
check(by_name.note.bytes < by_name.id.bytes,
	"值都一样的列应该更便宜：" .. tostring(by_name.note.bytes) .. " 对 " .. tostring(by_name.id.bytes))

-- 每一列的字节加起来不超过文件
local sum = 0
for _, column in columns.columns do
	sum = sum + column.bytes
end
check(sum <= facts.size_bytes, "各列加起来不该超过文件大小")

print("OK  写了一份 " .. tostring(written.bytes) .. " 字节的文件，每列的份额都算得出来")
