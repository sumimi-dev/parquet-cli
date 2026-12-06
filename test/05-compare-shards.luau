-- 实验：一批片之间对一遍 —— schema 漂了没有。
--
-- 这一格来自冷层：一个 glob 里的片必须 schema 完全一致，而跑偏的方式是**阴的**
-- —— 后一个片多一列，那一列的值被静默丢掉（第一个片的 schema 说了算）。

local function check(ok, message)
	if not ok then error(message, 2) end
end

local first = "/tmp/pqt-test-05-a.parquet"
local second = "/tmp/pqt-test-05-b.parquet"

pqt.write(first, { { id = 1, country = "US" } })
pqt.write(second, { { id = 2, country = "CN", referrer = "example.com" } })

local comparison = pqt.compare({ first, second })
check(#comparison.files == 2, "应该有两个文件")

local rules = {}
for _, finding in comparison.findings do
	rules[finding.rule] = finding.message
end
-- 两个形状不一样：当尺子的是列多的那个 ⇒ 少列的那个报 column-missing
check(rules["column-missing"] ~= nil, "应当报 column-missing（少了一个列）")

-- 两个一样的文件 ⇒ 没有意见
local same = pqt.compare({ first, first })
check(#same.findings == 0, "一样的文件之间不该有意见")

print("OK  两个片差在哪，compare 说得出来")
