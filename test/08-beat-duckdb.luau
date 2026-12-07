-- 同一批数据：**DuckDB 的 writer** 与**我们**各写一份，逐列比。
--
-- 比 writer 必须**对齐行组大小**（不对齐 ⇒ 字典页重复的次数不同 ⇒ 假的「差 35%」）。
-- 所以这一格给两边同一个 ROW_GROUP_SIZE，再比每一列。
--
-- 这一格量的是**两件分开的事**：
-- · **写法**：我们排过序 vs DuckDB 也排过序（ORDER BY）⇒ 比的是 writer；
-- · **剪枝**：我们排过序 vs DuckDB 没排 ⇒ 量的是排序带来的差别，不是 writer 的。
--
-- 要本机有 `dudb`（没有就跳过这一格）。

local dir = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local f = loadstring(io.read(dir .. "/fixture.luau"), dir .. "/fixture.luau")()

-- 我们：排过序，zstd:1，行组大小用统一的那一份
local rows = f.params.rows
local ours = pqt.write(dir .. "/ours.parquet", f.rows("sorted"), f.plan({
	compression = "zstd",
	compression_level = 1,
}))

-- 先写 CSV（插入顺序）
local csv_path = dir .. "/rows.csv"
local lines = { "id,country,note" }
for _, row in f.rows() do
	table.insert(lines, row.id .. "," .. row.country .. "," .. row.note)
end
io.write(csv_path, table.concat(lines, "\n"))

-- 打乱的那一份：给剪枝那一格（没排过的文件，跳不过行组）
local shuffled_path = dir .. "/rows-shuffled.csv"
local shuffled_lines = { "id,country,note" }
for _, row in f.rows("shuffled") do
	table.insert(shuffled_lines, row.id .. "," .. row.country .. "," .. row.note)
end
io.write(shuffled_path, table.concat(shuffled_lines, "\n"))

-- DuckDB 的 writer：同一批行、**同一个行组大小**。
-- 两份：一份没排（给剪枝那一格），一份排过（给写法那一格）。
local theirs_path = dir .. "/theirs.parquet"
local theirs_sorted_path = dir .. "/theirs-sorted.parquet"
local copy = "COPY (SELECT * FROM read_csv('"
local options = "' (FORMAT PARQUET, COMPRESSION ZSTD, COMPRESSION_LEVEL 1, ROW_GROUP_SIZE "
	.. tostring(f.params.row_group_size) .. ")"
local run = os.execute(
	"dudb sql \"" .. copy .. csv_path .. "')) TO '" .. theirs_path .. options
		.. "; COPY (SELECT * FROM read_csv('" .. csv_path .. "') ORDER BY id) TO '"
		.. theirs_sorted_path .. options
		.. "; COPY (SELECT * FROM read_csv('" .. shuffled_path .. "')) TO '"
		.. dir .. "/theirs-shuffled.parquet" .. options .. "\""
)
if not run.ok then
	print("（跳过：这一格要本机有 dudb）")
	return
end

local by_name = {}
for _, column in pqt.columns(dir .. "/ours.parquet").columns do
	by_name[column.name] = column
end

-- 写法那一格：两边都排过序、行组大小一样 ⇒ 逐列比
for _, column in pqt.columns(theirs_sorted_path).columns do
	local ours_column = by_name[column.name]
	if ours_column then
		-- 逐列按字节判断字典 ⇒ 每一列都应该追平
		f.check(ours_column.bytes <= column.bytes * 1.05,
			"逐列应该追平：" .. column.name .. " 我们 " .. tostring(ours_column.bytes)
				.. " 对 DuckDB " .. tostring(column.bytes))
	end
end

-- 剪枝那一格：我们排过序 vs DuckDB 没排 ⇒ 我们跳得更多
local condition = { column = "id", op = ">", value = rows - 1000 }
local our_prune = pqt.prune(dir .. "/ours.parquet", condition)
local their_prune = pqt.prune(dir .. "/theirs-shuffled.parquet", condition)
f.check(our_prune.groups_skipped > their_prune.groups_skipped,
	"我们那份应该跳得更多：" .. tostring(our_prune.groups_skipped) .. " 对 "
		.. tostring(their_prune.groups_skipped))

local theirs_sorted = pqt.info(theirs_sorted_path)
print(string.format(
	"OK  同一批数据（行组 %d 行）：写法 —— 我们（排过序）%d 字节，DuckDB（也排过）%d 字节；"
		.. "剪枝 —— 我们跳 %d 个行组，DuckDB（同一批行打乱着写）跳 %d 个",
	f.params.row_group_size, ours.bytes, theirs_sorted.size_bytes,
	our_prune.groups_skipped, their_prune.groups_skipped))
