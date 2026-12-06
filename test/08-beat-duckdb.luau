-- 同一批数据：**DuckDB 的 writer** 与**我们**各写一份，逐列比。
--
-- 这一格量的是「差在哪」：
-- · 我们**排过序**（DuckDB 的 writer 不会排 ⇒ 那一格我们赢）；
-- · 我们**按列判断字典**（默认开着）⇒ 数值列与 DuckDB 追平；
-- · 剩下的差在**字符串列**上 —— 那是 DuckDB 的 **FSST**，Arrow 没有。
--
-- 要本机有 `dudb`（没有就跳过这一格）。

local dir = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local f = loadstring(io.read(dir .. "/fixture.luau"))()

-- 我们：排过序，zstd:1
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

-- DuckDB 的 writer：同一批行，按插入顺序（它不会排）
local theirs_path = dir .. "/theirs.parquet"
local run = os.execute(
	"dudb sql \"COPY (SELECT * FROM read_csv('" .. csv_path .. "')) TO '" .. theirs_path
		.. "' (FORMAT PARQUET, COMPRESSION ZSTD, COMPRESSION_LEVEL 1)\""
)
if not run.ok then
	print("（跳过：这一格要本机有 dudb）")
	return
end

local our_columns = pqt.columns(dir .. "/ours.parquet")
local their_columns = pqt.columns(theirs_path)
local by_name = {}
for _, column in our_columns.columns do
	by_name[column.name] = column
end

-- 数值列：按列判断字典之后，我们与 DuckDB 追平（差在 5% 以内）
for _, column in their_columns.columns do
	if column.name == "id" then
		local ours_id = by_name.id
		f.check(ours_id.bytes <= column.bytes * 1.05,
			"数值列应该追平：" .. tostring(ours_id.bytes) .. " 对 " .. tostring(column.bytes))
	end
end

-- 剪枝：我们排过序 ⇒ 行组区间不相交 ⇒ 跳得更多
local condition = { column = "id", op = ">", value = f.params.rows - 1000 }
local our_prune = pqt.prune(dir .. "/ours.parquet", condition)
local their_prune = pqt.prune(theirs_path, condition)
f.check(our_prune.groups_skipped > their_prune.groups_skipped,
	"我们那份应该跳得更多：" .. tostring(our_prune.groups_skipped) .. " 对 "
		.. tostring(their_prune.groups_skipped))

local theirs = pqt.info(theirs_path)
print(string.format(
	"OK  同一批数据：我们（排过序）%d 字节，DuckDB 的 writer %d 字节；剪枝 %d 对 %d（我们的行组区间不相交）",
	ours.bytes, theirs.size_bytes, our_prune.groups_skipped, their_prune.groups_skipped))
