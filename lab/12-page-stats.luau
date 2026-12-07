local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-lab"
os.mkdir(directory)

local f = loadstring(io.read(here .. "/../test/fixture.luau"), here .. "/../test/fixture.luau")()

local path = directory .. "/page-stats.parquet"
pqt.write(path, f.rows("sorted"), {
	compression = "zstd",
	row_group_size = f.params.row_group_size,
	data_page_row_count_limit = 1000,
})

print("每一页的值范围（读者拿它决定要不要读这一页）：")
for _, page in ipairs(pqt.page(path, "id", 0).pages) do
	print(string.format("  行组 %d 页 %d  值 %6d  %s .. %s",
		page.row_group, page.page, page.values or 0,
		tostring(page.min), tostring(page.max)))
end

print("")
print("⇒ 排过序 ⇒ 每一页的范围互不相交 ⇒ 一个谓词只碰一页；")
print("   打乱了 ⇒ 每页的范围都很大 ⇒ 每页都得读。")
print("（这一格与实验 11 是同一件事的两层：11 是行组一级，这一格是页一级。）")
