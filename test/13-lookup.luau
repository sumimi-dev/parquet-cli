-- 点查要读多少字节（读者那一侧的账）。
--
-- 排过序 ⇒ 行组的区间互不相干 ⇒ 读者只碰一个行组；打乱了 ⇒ 每个行组都可能命中。

local dir = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local f = loadstring(io.read(dir .. "/fixture.luau"), dir .. "/fixture.luau")()

local condition = { column = "id", op = ">", value = f.params.rows - 1000 }

local sorted = f.write("lookup-sorted.parquet", "sorted", {
	compression = "zstd",
	row_group_size = f.params.row_group_size,
})
local shuffled = f.write("lookup-shuffled.parquet", "shuffled", {
	compression = "zstd",
	row_group_size = f.params.row_group_size,
})

local sorted_cost = pqt.lookup(sorted.out, condition)
local shuffled_cost = pqt.lookup(shuffled.out, condition)

-- 排过序：只有一个行组可能有命中
f.check(sorted_cost.row_groups_read < sorted_cost.row_groups_total,
	"排过序 ⇒ 只有一个行组可能有命中：" .. tostring(sorted_cost.row_groups_read))
-- 打乱的：每个行组都可能命中
f.check(shuffled_cost.row_groups_read == shuffled_cost.row_groups_total,
	"打乱了 ⇒ 每个行组都可能命中：" .. tostring(shuffled_cost.row_groups_read))
-- 读的字节：排过序的明显少
f.check(sorted_cost.bytes_read < shuffled_cost.bytes_read,
	"排过序要读的更少")
-- 固定成本：读数据之前先付的
f.check(sorted_cost.fixed_bytes > 0, "读数据之前先付的那一笔要算出来")

print(string.format(
	"OK  点查的账：排过序读 %d 字节（%d/%d 行组），打乱读 %d 字节（%d/%d 行组）",
	sorted_cost.bytes_read, sorted_cost.row_groups_read, sorted_cost.row_groups_total,
	shuffled_cost.bytes_read, shuffled_cost.row_groups_read, shuffled_cost.row_groups_total))
