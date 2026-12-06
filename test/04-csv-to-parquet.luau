-- 实验：CSV → 按条件 → parquet。
--
-- 主人问过的那一件：「将 csv 或者 json 转成 parquet，用 lua，基于条件和 lua 逻辑过滤，
-- 再变成 parquet」。这里是 pqt 那一侧：csv 是 csv 那一侧的，
-- 过滤的条件由 Lua 写，写出来的是 parquet。

local function check(ok, message)
	if not ok then error(message, 2) end
end

local csv_path = "/tmp/pqt-test-04.csv"
local out_path = "/tmp/pqt-test-04.parquet"

-- 一份 CSV
local lines = { "id,country,score" }
for i = 1, 5000 do
	table.insert(lines, i .. "," .. (i % 2 == 0 and "US" or "CN") .. "," .. tostring(i * 1.5))
end
io.write(csv_path, table.concat(lines, "\n"))

-- 读进来，过滤，写出去
local records = csv.read(csv_path)
check(#records == 5001, "CSV 应该有 5001 行（含表头），其实是 " .. tostring(#records))

local header = records[1]
local kept = {}
for index = 2, #records do
	local row = records[index]
	if row[2] == "US" then
		table.insert(kept, { id = tonumber(row[1]), country = row[2], score = tonumber(row[3]) })
	end
end
check(#kept == 2500, "该留下 2500 行，其实是 " .. tostring(#kept))

local written = pqt.write(out_path, kept, { compression = "zstd", compression_level = 9 })
check(written.bytes > 0, "写出来的文件得有字节")

local facts = pqt.info(out_path)
check(facts.rows == 2500, "parquet 里应该有 2500 行，其实是 " .. tostring(facts.rows))
check(facts.columns == 3, "应该有 3 列，其实是 " .. tostring(facts.columns))

print("OK  CSV → Lua 过滤 → parquet：" .. tostring(#records - 1) .. " 行里留下 " .. tostring(#kept))
