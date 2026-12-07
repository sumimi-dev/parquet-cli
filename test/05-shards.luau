-- 一批片：schema 漂了没有。
--
-- **唯一的变量是 schema**：同样的行，一份两列，一份三列。
-- 这一格来自冷层：多一列 ⇒ 那一列的值被静默丢掉（第一个片的 schema 说了算）。

local dir = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local f = loadstring(io.read(dir .. "/fixture.luau"), dir .. "/fixture.luau")()

local two = f.write("shard-two.parquet")
local rows = f.rows()
local with_extra = {}
for _, row in rows do
	table.insert(with_extra, { id = row.id, country = row.country, note = row.note, extra = "x" })
end
local three = pqt.write(dir .. "/shard-three.parquet", with_extra, {
	compression = f.params.compression,
	compression_level = f.params.compression_level,
	row_group_size = f.params.row_group_size,
})

local comparison = pqt.compare({ two.out, three.out })
f.check(#comparison.files == 2, "应该有两个文件")

local rules = {}
for _, finding in comparison.findings do
	rules[finding.rule] = finding.message
end
-- 两个形状不一样：当尺子的是列多的那个 ⇒ 少列的那个报 column-missing，
-- 消息里要说得清是哪个列
local said = false
for _, finding in comparison.findings do
	if string.find(finding.message, "extra", 1, true) then said = true end
end
f.check(said, "差异里要说得清是哪个列")

-- 两个一样的文件 ⇒ 没有意见
local same = pqt.compare({ two.out, two.out })
f.check(#same.findings == 0, "一样的文件之间不该有意见")

print("OK  两个片差在哪，compare 说得出来")
