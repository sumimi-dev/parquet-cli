-- FSST 能省多少？（字符串列：Parquet 的字典那一路 vs FSST 那一路）
--
-- **FSST 不是 Parquet 的编码**（Parquet 只有八种：PLAIN · PLAIN_DICTIONARY · RLE · BIT_PACKED ·
-- DELTA_BINARY_PACKED · DELTA_LENGTH_BYTE_ARRAY · DELTA_BYTE_ARRAY · BYTE_STREAM_SPLIT），
-- DuckDB 的 Parquet writer 用的也不是它（它的 FSST 在自己数据库格式里）。
-- ⇒ 所以这一格量的不是「Parquet 能不能用 FSST」，而是
-- **「如果我们自己写一个 writer，把字符串这样存，能省多少」**。

local dir = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local f = loadstring(io.read(dir .. "/fixture.luau"), dir .. "/fixture.luau")()

-- 一列像 URL 的字符串：有些重复，有些各不相同
local values = {}
local slugs = { "shoes", "boots", "jackets", "coats", "hats", "bags" }
for i = 1, 50000 do
	local slug = slugs[(i * 7) % #slugs + 1]
	values[i] = "/products/" .. tostring(i) .. "/" .. slug
end

-- 字典那一路：我们写出来的那一列占多少
local written = pqt.write(dir .. "/fsst.parquet", { { url = values[1] } }, f.plan())
local rows = {}
for _, value in values do
	table.insert(rows, { url = value })
end
written = pqt.write(dir .. "/fsst.parquet", rows, f.plan())

local column_bytes = 0
for _, column in ipairs(pqt.columns(dir .. "/fsst.parquet").columns) do
	column_bytes = column.compressed_size
end

-- FSST 那一路
local fsst = pqt.fsst(values)
local fsst_total = fsst.fsst_bytes + fsst.symbol_table_bytes

print(string.format(
	"  字典那一路 %d 字节   FSST 那一路 %d 字节（数据 %d + 符号表 %d）",
	column_bytes, fsst_total, fsst.fsst_bytes, fsst.symbol_table_bytes))
print(string.format("  原始 %d 字节", fsst.raw_bytes))

-- **在 Parquet 这一层，FSST 输给 zstd**：页本来就是整块压的，
-- 而 FSST 的长处是「可随机访问」（不用整窗就能从任意位置解）—— 那是列式存储需要的。
f.check(fsst_total > column_bytes,
	"这份数据上 FSST 那一路应该更大：" .. tostring(fsst_total) .. " 对 " .. tostring(column_bytes))

print(string.format("OK  FSST 那一路是字典那一路的 %.1f 倍（这份数据上）",
	fsst_total / column_bytes))
