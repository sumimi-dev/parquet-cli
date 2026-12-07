-- 编码要配得上列的类型。
--
-- arrow-rs 遇到配错的编码是**写到一半才 panic**（byte-stream-split 用在字符串列上就是那样）
-- ⇒ 我们要说清楚是哪一列配不上。

local dir = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local f = loadstring(io.read(dir .. "/fixture.luau"), dir .. "/fixture.luau")()

-- byte-stream-split 只对浮点列适用 ⇒ 用在字符串列上该报错
local ok, message = pcall(pqt.write, dir .. "/bad-encoding.parquet", f.rows(), {
	["encoding.note"] = "byte-stream-split",
})
f.check(not ok, "配错的编码应该报错，而不是崩")
f.check(string.find(tostring(message), "does not fit") ~= nil,
	"要说清楚哪一列配不上：" .. tostring(message))
f.check(string.find(tostring(message), "note") ~= nil, "要说出那一列的名字")

-- delta 用在整数列上是行的（v2）
local written = pqt.write(dir .. "/good-encoding.parquet", f.rows(), {
	compression = "zstd",
	parquet_version = "v2",
	["encoding.id"] = "delta",
})
f.check(written.bytes > 0, "整数列上用 delta 要写得出来")

print("OK  编码配错列 ⇒ 说清楚哪一列配不上，不崩")
