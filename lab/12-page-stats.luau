--[[
实验 12 · 每页的值范围（读者跳页用的就是它）
=============================================

量什么：**每一页的值范围**（列索引里的 min/max）——
读者拿它决定「这一页要不要读」，所以它是「取得」那一侧最要紧的一格。

这一格以前要在外面读列索引（Python 加 pyarrow 读不到 ⇒ 要自己解 thrift 的列索引）。

**原来的做法（Python 手工解 thrift 的列索引）**：读列索引那段字节，
按 thrift compact protocol 解出 `list<binary> min_values` 与 `max_values`。

```python
# 外面解的版本（要点：thrift 的 compact protocol 要自己解）
#   1 是 I32，5 是 I32，12 是 struct，8 是 binary
def read_column_index(raw):
    # 跳过 struct 头，按字段 2（min_values）与 3（max_values）取
    ...
    return mins, maxs
```

**用 pqt + Lua 怎么做**：`pqt.page` 直接给出每一页的 min 与 max ✓
（工具自己解 thrift 的页头与列索引）。

	pqt script lab/12-page-stats.luau
]]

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
