--[[
实验 09 · 验数（两个 writer 写出来的值一样吗）
==============================================

量什么：**更小的那一份，是不是同一批数据？** 写坏了、类型变了、有一列被静默丢掉 ——
这些都不会让文件变小这件事暴露出来。**小不等于对**，所以这一格是那一问的另一半。

**原来的做法（SQL）**：用 DuckDB 读两份文件，各算一遍 `sum(hash(列))`，
散列一样就说明每一列的每一个值都一样。

```sql
-- 两份文件各跑一遍，结果要一样
SELECT count(*), sum(hash(city)), sum(hash(user_agent)),
       sum(octet_length(session_id)), min(created_at), max(created_at)
FROM read_parquet('ours.parquet');
```

**用 pqt + Lua 怎么做**：**逐行比**（比散列更直接：散列要 SQL，这是 pqt 自己的事）。
`pqt.rows` 按批给行，两边对着走，一行一行比列的值；**第一个不一样的��报出来**。
（这是 SQL 不方便做的一格 —— 它要一个引擎，而这里只要两个读文件的迭代器。）

	pqt script lab/09-verify.luau
]]

local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-lab"
os.mkdir(directory)

local f = loadstring(io.read(here .. "/../test/fixture.luau"), here .. "/../test/fixture.luau")()
local rows = f.rows("sorted")

local ours_path = directory .. "/ours.parquet"
pqt.write(ours_path, rows, {
	compression = "zstd",
	row_group_size = f.params.row_group_size,
	parquet_version = "v2",
	["encoding.id"] = "delta",
})

-- 另一份：同样的行，换一套写法（v1 + 别的压缩器）—— 值必须一样，字节可以不一样。
local other_path = directory .. "/other.parquet"
pqt.write(other_path, rows, {
	compression = "snappy",
	row_group_size = f.params.row_group_size,
})

local ours_facts = pqt.info(ours_path)
local other_facts = pqt.info(other_path)
print(string.format("两份：%d 字节（v2 + delta） 对 %d 字节（snappy）",
	ours_facts.size_bytes, other_facts.size_bytes))

--- 一行行地比：值不一样就报出来。
--- 注意 Luau 的 `for a, b in x, y` **不是两个迭代器**（第二个被当成迭代器的状态参数了），
--- 所以这里手动推进两边。
local function compare(left_path, right_path)
	local left = pqt.rows(left_path, 1024)
	local right = pqt.rows(right_path, 1024)
	local compared = 0
	local left_batch = left()
	local right_batch = right()
	while left_batch do
		if right_batch == nil then
			return false, string.format("右边先没了（比到第 %d 行）", compared)
		end
		if #left_batch ~= #right_batch then
			return false, string.format("一批的行数不一样：%d 对 %d", #left_batch, #right_batch)
		end
		for index = 1, #left_batch do
			local one, other = left_batch[index], right_batch[index]
			for key, value in pairs(one) do
				local theirs = other[key]
				if theirs ~= value then
					return false, string.format("第 %d 行的 %s：%s 对 %s", compared + index, key,
						tostring(value), tostring(theirs))
				end
			end
			for key in pairs(other) do
				if one[key] == nil then
					return false, string.format("第 %d 行多了一列 %s", compared + index, key)
				end
			end
		end
		compared = compared + #left_batch
		left_batch = left()
		right_batch = right()
	end
	return true, string.format("%d 行，逐行逐列都一样", compared)
end

local same, message = compare(ours_path, other_path)
print((same and "✓ " or "✗ ") .. message)
