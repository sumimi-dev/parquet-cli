-- 排序这一格：把文件按查询键排一遍，剪枝才用得上。
--
-- 用法：pqt script script/sort-and-prune.luau <file> <列名>

local file, key = arg[1], arg[2]
if not file or not key then
	print("用法：pqt script script/sort-and-prune.luau <file> <列名>")
	return
end

local before = pqt.advise(file)
for _, finding in before.findings do
	if finding.rule == "not-sorted" then
		print("排序前：" .. finding.column .. " —— " .. finding.message)
	end
end

local out = file .. ".sorted.parquet"
local sorted = pqt.sort(file, key, out, false, nil)
print("排序后写出来：" .. sorted.bytes .. " 字节 -> " .. out)

local after = pqt.advise(out)
local still = 0
for _, finding in after.findings do
	if finding.rule == "not-sorted" then still = still + 1 end
end
if still == 0 then
	print("排序后：没有列再报 not-sorted ⇒ 带谓词的查找能跳过行组了")
else
	print("排序后：还有 " .. still .. " 列报 not-sorted")
end
