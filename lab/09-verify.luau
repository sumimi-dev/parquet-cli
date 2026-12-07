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

local other_path = directory .. "/other.parquet"
pqt.write(other_path, rows, {
	compression = "snappy",
	row_group_size = f.params.row_group_size,
})

local ours_facts = pqt.info(ours_path)
local other_facts = pqt.info(other_path)
print(string.format("两份：%d 字节（v2 + delta） 对 %d 字节（snappy）",
	ours_facts.size_bytes, other_facts.size_bytes))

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
