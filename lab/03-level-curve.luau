-- 实验三 · **压缩级别的曲线**：同一个级别上，两个 writer 压得一样吗。
--
-- 这一格以前用 Python 调两个命令行跑（ours 用 pqt bench，DuckDB 用它的 COPY），
-- 现在都是 pqt 自己的事：`pqt.bench` 写我们的，`os.execute` 叫 `dudb` 写 DuckDB 的。
--
-- **要按你真正用的级别比，不是按级别这个名字比** —— 这一格就是量那件事的。
--
-- 跑：pqt script lab/03-level-curve.luau   （要本机有 dudb）

local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-lab"
os.mkdir(directory)

local f = loadstring(io.read(here .. "/../test/fixture.luau"))()
local rows = f.rows("sorted")

local csv_path = directory .. "/rows.csv"
local lines = { "id,country,note" }
for _, row in rows do
	table.insert(lines, row.id .. "," .. row.country .. "," .. row.note)
end
io.write(csv_path, table.concat(lines, "\n"))

local source = directory .. "/source.parquet"
pqt.write(source, rows, {
	compression = "zstd",
	row_group_size = f.params.row_group_size,
})

-- DuckDB 那边先问一句：本机有没有它
local probe = os.execute(
	"dudb sql \"COPY (SELECT * FROM read_csv('" .. csv_path .. "')) TO '"
		.. directory .. "/probe.parquet' (FORMAT PARQUET)\""
)
if not probe.ok then
	print("（跳过：这一格要本机有 dudb）")
	return
end

print(string.format("同一批行（%d 行），同一个行组大小（%d 行）：",
	f.params.rows, f.params.row_group_size))
print("（这份数据很小，元数据会盖过压缩的差别 ⇒ 一起看数据页那一栏）")
print(string.format("%-6s %10s %10s %10s %10s %8s", "级别", "我们", "DuckDB", "我们的数据页",
	"它的数据页", "差"))
for _, level in ipairs({ 1, 2, 3, 9, 19 }) do
	-- 我们：pqt bench（用文件自己的设置，只动压缩级别）
	local bench = pqt.bench(source, { compression = "zstd", compression_level = level })
	local ours = bench.runs[1].bytes
	local ours_path = directory .. "/ours-level.parquet"
	pqt.write(ours_path, f.rows("sorted"), {
		compression = "zstd",
		compression_level = level,
		row_group_size = f.params.row_group_size,
	})
	local ours_data = pqt.info(ours_path).data_bytes

	-- DuckDB：同一批行、同一个行组大小、同一个级别
	local theirs_path = directory .. "/theirs.parquet"
	local run = os.execute(
		"dudb sql \"COPY (SELECT * FROM read_csv('" .. csv_path .. "')) TO '" .. theirs_path
			.. "' (FORMAT PARQUET, COMPRESSION ZSTD, COMPRESSION_LEVEL " .. tostring(level)
			.. ", ROW_GROUP_SIZE " .. tostring(f.params.row_group_size) .. ")\""
	)
	if not run.ok then
		print("（DuckDB 那一格跑不了，跳过）")
		break
	end
	local theirs_facts = pqt.info(theirs_path)
	print(string.format("%-6d %10d %10d %10d %10d %7d%s", level, ours, theirs_facts.size_bytes,
		ours_data, theirs_facts.data_bytes, ours_data - theirs_facts.data_bytes,
		ours_data == theirs_facts.data_bytes and "" or
			(ours_data > theirs_facts.data_bytes and "  我们大" or "  我们小")))
end
