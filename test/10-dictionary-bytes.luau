-- 字典那一格：**按字节称**，不是按行数。
--
-- 同一批行，一列 16 字节的值、约一半各不相同：
-- 按行数看（不到一半各不相同 ⇒ 字典划算），按字节看（字典页比数据还贵 ⇒ 不划算）。
-- 默认那一版（我们自己判断）应该比「一律上字典」那一版小很多。
--
-- 只动一个变量：字典开不开。

local dir = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local f = loadstring(io.read(dir .. "/fixture.luau"), dir .. "/fixture.luau")()

-- 造一批行：一列 16 字节的值，一半各不相同（另一半是同一个值）
local rows = {}
for i = 1, f.params.rows do
	local wide
	if i % 2 == 0 then
		wide = string.rep("z", 16)
	else
		wide = string.format("%016d", i)
	end
	table.insert(rows, { id = i, wide = wide })
end

-- 默认：字典由我们自己按字节判断
local decided = pqt.write(dir .. "/dictionary-decided.parquet", rows, f.plan())
-- 反过来：一律上字典
local forced = pqt.write(dir .. "/dictionary-forced.parquet", rows, f.plan({
	dictionary = "on",
}))

local decided_bytes = 0
for _, column in pqt.columns(dir .. "/dictionary-decided.parquet").columns do
	if column.name == "wide" then decided_bytes = column.bytes end
end
local forced_bytes = 0
for _, column in pqt.columns(dir .. "/dictionary-forced.parquet").columns do
	if column.name == "wide" then forced_bytes = column.bytes end
end

f.check(decided_bytes < forced_bytes,
	"按字节判断应该更小：" .. tostring(decided_bytes) .. " 对 " .. tostring(forced_bytes))
f.check(decided_bytes < forced_bytes * 0.8,
	"应该差得明显（差不到两成说明规则没起作用）：" .. tostring(decided_bytes) .. " 对 "
		.. tostring(forced_bytes))

print(string.format(
	"OK  字典按字节称：16 字节的值、一半各不相同 —— 自己判断 %d 字节，一律上字典 %d 字节",
	decided_bytes, forced_bytes))
