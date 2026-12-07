-- 剪枝：按**文件自己的统计**，一个谓词要读几个行组。
--
-- 这一格来自 sumimi 的 parquet_prune。pqt 给的是「文件自己说的」那个数，
-- 与任何一个引擎实际读了多少是两个数。

local dir = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local f = loadstring(io.read(dir .. "/fixture.luau"), dir .. "/fixture.luau")()

local written = f.write("prune.parquet")
local groups = written.rows and 0 or 0
local facts = pqt.info(written.out)
groups = facts.row_groups

-- 谓词落在最后一个行组里 ⇒ 别的都能跳
local high = pqt.prune(written.out, { column = "id", op = ">", value = f.params.rows - 1000 })
f.check(high.groups_skipped == groups - 1,
	"应该能跳 " .. tostring(groups - 1) .. " 个行组，其实是 " .. tostring(high.groups_skipped))
f.check(high.groups_read == 1, "应该读 1 个行组，其实是 " .. tostring(high.groups_read))
f.check(high.bytes_read < high.bytes_total, "要读的字节应该比整个文件少")

-- 一个跳不掉的谓词：区间覆盖了全部
local all = pqt.prune(written.out, { column = "id", op = "<", value = f.params.rows })
f.check(all.groups_skipped == 0, "这个谓词跳不掉任何行组")

-- 组合条件：两个条件里有一个排除了就跳
local both = pqt.prune(written.out, {
	["and"] = {
		{ column = "id", op = ">", value = f.params.rows - 1000 },
		{ column = "country", op = "==", value = "country-3" },
	},
})
f.check(both.groups_read <= high.groups_read, "加上第二个条件不该读得更多")

print(string.format("OK  剪枝：谓词 id>%d 只读 %d/%d 个行组",
	f.params.rows - 1000, high.groups_read, groups))
