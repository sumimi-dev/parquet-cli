-- 顺序：同样的行，排过与没排过，剪枝差很多。
--
-- 这一格来自 sumimi 的 order_cost：ClickHouse 的排序键是四键元组，我们是 created_at。
-- **唯一的变量是顺序** —— 行一样，参数一样。

local dir = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local f = loadstring(io.read(dir .. "/fixture.luau"), dir .. "/fixture.luau")()

local sorted = f.write("order-sorted.parquet")
local shuffled = f.write("order-shuffled.parquet", "shuffled")

local condition = { column = "id", op = ">", value = f.params.rows - 1000 }
local sorted_stats = pqt.prune(sorted.out, condition)
local shuffled_stats = pqt.prune(shuffled.out, condition)

f.check(sorted_stats.groups_skipped > 0, "排过序的文件应该能跳过一些行组")
f.check(shuffled_stats.groups_skipped == 0,
	"打乱的文件跳不掉任何行组，其实是 " .. tostring(shuffled_stats.groups_skipped))

-- advise 要看得出来
local advice = pqt.advise(shuffled.out)
local found = false
for _, finding in advice.findings do
	if finding.rule == "not-sorted" then found = true end
end
f.check(found, "advise 应当报 not-sorted")

-- 排过序的那个：按 id 排过了，所以 id 这一列不该报
-- （country 与 note 仍是轮流的 ⇒ 它们该报 —— 这一条是**按列**的）
local clean = pqt.advise(sorted.out)
local complained_about_id = false
for _, finding in clean.findings do
	if finding.rule == "not-sorted" and finding.column == "id" then
		complained_about_id = true
	end
end
f.check(not complained_about_id, "排过序的那一列不该报 not-sorted")

print(string.format("OK  同样的行：排过序的跳 %d 个行组，打乱的跳 %d 个",
	sorted_stats.groups_skipped, shuffled_stats.groups_skipped))
