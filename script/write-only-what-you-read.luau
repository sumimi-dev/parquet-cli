-- 只写要读的那几列：没人读的列，写它就是白占地方。
--
-- 用法：pqt script script/write-only-what-you-read.luau <file> <列1,列2,...>

local file, wanted = arg[1], arg[2]
if not file or not wanted then
	print("用法：pqt script script/write-only-what-you-read.luau <file> <列1,列2,...>")
	return
end

local columns = {}
for name in string.gmatch(wanted, "[^,]+") do
	-- Luau 没有 string.trim，自己去空格
	local trimmed = string.match(name, "^%s*(.-)%s*$")
	table.insert(columns, trimmed)
end

local before = pqt.info(file)
local out = file .. ".slim.parquet"
local written = pqt.project(file, out, columns)
print(string.format("%d 字节 -> %d 字节（省了 %.1f%%）",
	before.size_bytes, written.bytes,
	100 * (1 - written.bytes / before.size_bytes)))
print("写出来的列：" .. table.concat(columns, ", "))
