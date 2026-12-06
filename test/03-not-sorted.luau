-- 实验：没按序排的文件，剪枝就没了。
--
-- 这一格来自 sumimi 的 order_cost：我们的 Parquet 按 created_at 排，
-- 而 ClickHouse 的排序键是 (website_id, toDate(created_at), session_start, visit_id)。
-- 「排不排」这件事，钱与读取都在里面。

local function check(ok, message)
	if not ok then error(message, 2) end
end

local sorted_path = "/tmp/pqt-test-03-sorted.parquet"
local shuffled_path = "/tmp/pqt-test-03-shuffled.parquet"

local rows = {}
for i = 1, 20000 do
	table.insert(rows, { id = i })
end
pqt.write(sorted_path, rows, { row_group_size = 2000 })

-- 同样的行，打乱顺序写（一个固定的置换：每个行组里都有大有小 ⇒ 区间横跨整个值域）
local shuffled = {}
for i = 1, 20000 do
	table.insert(shuffled, { id = ((i * 7919) % 20000) + 1 })
end
pqt.write(shuffled_path, shuffled, { row_group_size = 2000 })

-- 排过序的：谓词能跳
local sorted = pqt.prune(sorted_path, { column = "id", op = ">", value = 15000 })
check(sorted.groups_skipped > 0, "排过序的文件应该能跳过一些行组")

-- 打乱的：行组的区间横跨整个值域 ⇒ 跳不掉
local shuffled_stats = pqt.prune(shuffled_path, { column = "id", op = ">", value = 15000 })
check(shuffled_stats.groups_skipped == 0,
	"打乱的文件跳不掉任何行组，其实是 " .. tostring(shuffled_stats.groups_skipped))

-- advise 要看得出来
local advice = pqt.advise(shuffled_path)
local found = false
for _, finding in advice.findings do
	if finding.rule == "not-sorted" then found = true end
end
check(found, "advise 应当报 not-sorted")

print("OK  同样的行，排过序的能跳，打乱的跳不掉 —— advise 也看得出来")
