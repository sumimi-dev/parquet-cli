-- 实验：按文件自己的统计，一个谓词要读几个行组。
--
-- 这一格来自 sumimi 的 parquet_prune：同一批数据的两种写法，剪枝差很多。
-- pqt 报的是「文件自己说的」那个数 —— 与任何一个引擎实际读了多少是两个数。

local function check(ok, message)
	if not ok then error(message, 2) end
end

local path = "/tmp/pqt-test-02.parquet"

-- 按 id 排好序写：行组的区间不重叠 ⇒ 谓词能跳
local rows = {}
for i = 1, 50000 do
	table.insert(rows, { id = i })
end
pqt.write(path, rows, { row_group_size = 5000 })

local stats = pqt.prune(path, { column = "id", op = ">", value = 40000 })
check(stats.groups_total == 10, "应该有 10 个行组，其实是 " .. tostring(stats.groups_total))
check(stats.groups_skipped == 8, "8 个行组应该能跳，其实是 " .. tostring(stats.groups_skipped))
check(stats.groups_read == 2, "2 个行组要读，其实是 " .. tostring(stats.groups_read))
check(stats.bytes_read < stats.bytes_total,
	"要读的字节应该比整个文件少：" .. tostring(stats.bytes_read) .. " 对 " .. tostring(stats.bytes_total))

-- 一个跳不掉的谓词：区间覆盖了全部 ⇒ 什么也跳不掉
local none = pqt.prune(path, { column = "id", op = "<", value = 50000 })
check(none.groups_skipped == 0, "这个谓词跳不掉任何行组，其实是 " .. tostring(none.groups_skipped))

print("OK  排过序的文件，谓词 id>40000 只要读 2/10 个行组")
