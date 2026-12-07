-- CSV → 按 Lua 的条件过滤 → parquet。
--
-- **唯一的变量是路径**：同一批行，先写成 CSV，读回来，用 Lua 过滤，再写成 parquet。

local dir = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local f = loadstring(io.read(dir .. "/fixture.luau"), dir .. "/fixture.luau")()

-- 先写成 CSV
local rows = f.rows()
local lines = { "id,country,note" }
for _, row in rows do
	table.insert(lines, row.id .. "," .. row.country .. "," .. row.note)
end
local csv_path = dir .. "/rows.csv"
io.write(csv_path, table.concat(lines, "\n"))

-- 读回来，过滤（Lua 的逻辑），写成 parquet
local records = csv.read(csv_path)
f.check(#records == f.params.rows + 1,
	"CSV 应该有 " .. tostring(f.params.rows + 1) .. " 行（含表头），其实是 " .. tostring(#records))

local kept = {}
for index = 2, #records do
	local row = records[index]
	if row[2] == "country-3" then
		table.insert(kept, { id = tonumber(row[1]), country = row[2], note = row[3] })
	end
end
local expected = 0
for i = 1, f.params.rows do
	if i % f.params.countries == 3 then expected = expected + 1 end
end
f.check(#kept == expected, "该留下 " .. expected .. " 行，其实是 " .. tostring(#kept))

local written = pqt.write(dir .. "/rows.parquet", kept, {
	compression = f.params.compression,
	compression_level = f.params.compression_level,
	row_group_size = f.params.row_group_size,
})
local facts = pqt.info(written.out)
f.check(facts.rows == expected, "parquet 里应该有 " .. expected .. " 行，其实是 " .. tostring(facts.rows))
f.check(facts.columns == 3, "应该有 3 列，其实是 " .. tostring(facts.columns))

print(string.format("OK  CSV → Lua 过滤 → parquet：%d 行里留下 %d", f.params.rows, expected))
