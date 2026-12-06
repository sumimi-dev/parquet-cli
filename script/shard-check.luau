-- 一批片之间对一遍：schema 漂了没有、哪一列变大了。
--
-- 用法：pqt script script/shard-check.luau <目录>

local directory = arg[1]
if not directory then
	print("用法：pqt script script/shard-check.luau <目录>")
	return
end

-- 目录里找 parquet 文件（冷层的形状：目录下面还有一层 week=…）
local files = {}
for _, entry in pqt.list(directory) do
	if string.match(entry, "%.parquet$") then
		table.insert(files, directory .. "/" .. entry)
	else
		local inside = directory .. "/" .. entry
		local ok = pcall(function()
			for _, name in pqt.list(inside) do
				if string.match(name, "%.parquet$") then
					table.insert(files, inside .. "/" .. name)
				end
			end
		end)
		if not ok then
			-- 不是目录，忽略
		end
	end
end
if #files < 2 then
	print("那个目录里的 parquet 不到两个")
	return
end

local comparison = pqt.compare(files)
for _, finding in comparison.findings do
	print(string.format("%-7s %-20s %s", finding.severity, finding.rule, finding.message))
end
if #comparison.findings == 0 then
	print("这批片彼此一致")
end
