local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-lab"
os.mkdir(directory)

local f = loadstring(io.read(here .. "/../test/fixture.luau"), here .. "/../test/fixture.luau")()
local condition = { column = "id", op = ">", value = f.params.rows - 1000 }

local function cost(label, path)
	local facts = pqt.lookup(path, condition)
	print(string.format(
		"%-22s 先付 %6d  行组 %d/%d  读 %7d  合计 %7d 字节",
		label, facts.fixed_bytes, facts.row_groups_read, facts.row_groups_total,
		facts.row_group_bytes, facts.bytes_read))
	if facts.pages_read then
		print(string.format(
			"%-22s 页一级：%d/%d 页可能要读 ⇒ %d 字节，%d 行",
			"", facts.pages_read, facts.pages_total, facts.page_bytes, facts.rows_read))
	end
	return facts
end

local sorted_path = directory .. "/lookup-sorted.parquet"
pqt.write(sorted_path, f.rows("sorted"), {
	compression = "zstd",
	row_group_size = f.params.row_group_size,
})

local shuffled_path = directory .. "/lookup-shuffled.parquet"
pqt.write(shuffled_path, f.rows("shuffled"), {
	compression = "zstd",
	row_group_size = f.params.row_group_size,
})

print(string.format("点查：id > %d（%d 行，行组 %d 行）",
	condition.value, f.params.rows, f.params.row_group_size))
cost("排过序", sorted_path)
cost("打乱的", shuffled_path)

print("")
print("⇒ 排过序与打乱的差别，就是「排序」在取得那一侧的价值：")
print("   行组的区间互不相交 ⇒ 读者只碰一个行组；打乱了 ⇒ 每个行组都可能命中。")

print("")
print("另外两笔固定成本（读数据之前就得付）：")
for _, path in ipairs({ sorted_path, shuffled_path }) do
	local facts = pqt.info(path)
	print(string.format("  %-14s 页脚 %6d  页索引 %6d  bloom filter %6d 字节",
		path:match("([^/]+)$") or path, facts.metadata_bytes, facts.page_index_bytes,
		facts.bloom_filter_bytes))
end
