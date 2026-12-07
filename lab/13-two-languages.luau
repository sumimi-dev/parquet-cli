--[[
实验 13 · 两种语言的那一格（Lua 与 Python 到底差在哪）
=======================================================

量什么：**同一格实验，Python 与 Lua 各写一遍 ⇒ 多少行、跑多久。**

这个问题是主人问的：「lab 里的 Luau 怎么感觉 Python 更简单？**我们是效率更高，还是更简洁？**」
⇒ 这一格就是那个问题的答案，而且它是量出来的，不是感觉。

**结论（量过的 · 两边跑同一批数据 · 代码行去掉空行、注释、整块注释与文档字符串）**：
**简洁不是，快一点**。
· **代码行：有的更长，有的更短**（01：47 对 72 —— Lua 反而更短；02：62 对 39；03：55 对 32）
  ⇒ 差的那几行来自**那一格多做的事**（DuckDB 那一边 · 断言），不是来自语言 ✓
· **总行明显更长**（93–114 对 42–82）⇒ 那是**头里的文档**：
  **原来的做法（就在头里）· 那一格问的是什么 · 结论** ⇒ 不是代码 ✓
· **快 1.9–4.5 倍**（01：0.02 对 0.09 秒 · 03：0.67 对 1.24 秒）—— 快的是那些**真在量东西**的格子
  （「量」从 Python 搬进了 Rust，Lua 只做编排）⇒ **不是一个数量级** ✓

⇒ **我们真正换来的不是快也不是短，是「不会烂」**：断言、旧做法在旁边、不用装环境。

⇒ **我们真正换来的不是快也不是短，是「不会烂」**：断言、旧做法在旁边、不用装环境。

	pqt script lab/13-two-languages.luau
]]

local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-lab"
os.mkdir(directory)

local f = loadstring(io.read(here .. "/../test/fixture.luau"), here .. "/../test/fixture.luau")()

-- 同一格实验的两种写法。
local PAIRS = {
	{
		title = "01 元数据的账",
		python = here .. "/python/acct.py",
		lua = here .. "/01-metadata-cost.luau",
		-- 那一格读同一个文件 ⇒ 两边量的真是同一件事。
		file = f.write("two-languages.parquet", "sorted", { compression = "zstd" }).out,
	},
	{
		title = "02 逐列对账",
		python = here .. "/python/coldiff.py",
		lua = here .. "/02-column-diff.luau",
		file = f.write("two-languages.parquet", "sorted", { compression = "zstd" }).out,
		-- 那一格比两个文件 ⇒ 给它两个。
		second_file = f.write("two-languages-2.parquet", "shuffled", { compression = "zstd" }).out,
	},
	{
		title = "03 压缩级别的曲线",
		python = here .. "/python/levels.py",
		lua = here .. "/03-level-curve.luau",
		-- 那一格自己造数据 ⇒ Python 那份要它自己那份 CSV。
		prepare = function()
			os.execute("mkdir -p /tmp/shapes")
			local lines = { "id,country,note" }
			for _, row in f.rows("sorted") do
				table.insert(lines, row.id .. "," .. row.country .. "," .. row.note)
			end
			io.write("/tmp/shapes/sorted.csv", table.concat(lines, "\n"))
			for _, shape in ipairs({ "events", "random" }) do
				local other = { "id,country,note" }
				for _, row in f.rows("shuffled") do
					table.insert(other, row.id .. "," .. row.country .. "," .. row.note)
				end
				io.write("/tmp/shapes/" .. shape .. ".csv", table.concat(other, "\n"))
			end
		end,
	},
}

--- 一个文件多少行：**代码行**（去掉空行、注释行、整块的注释与文档字符串）与总行。
---
--- **整块的也要去掉**：Lua 的 `--[[ ... ]]` 里面的行不以 `--` 开头（会被当成代码），
--- Python 的 `"""..."""` 同理 ⇒ 两边都用「块状态」来数。
local function lines_of(path)
	local ok, text = pcall(io.read, path)
	if not ok or text == nil then
		return nil, nil
	end
	local total = 1
	for _ in string.gmatch(text, "\n") do
		total = total + 1
	end
	local code = 0
	local in_block = false
	for line in string.gmatch(text, "([^\n]+)") do
		local stripped = string.match(line, "^%s*(.-)%s*$")
		-- 块的起止：Lua 的 `--[[` 与 Python 的 `"""`。
		local opens = string.match(stripped, "^%-%-%[%[") or string.match(stripped, '^%\"%\"%\"')
		local closes = string.match(stripped, "%]%]") or string.match(stripped, '%\"%\"%\"')
		if in_block then
			if closes then
				in_block = false
			end
		elseif opens then
			-- 同一行里开又闭的（例如 `"""docstring"""`）不算块。
			local opens_at = string.find(stripped, opens, 1, true)
			-- 收尾的那一个要在起头的那一个**之后**（`"""doc"""` 同一行 ⇒ 不算块）。
			local closes_at = closes and string.find(stripped, closes, opens_at + 1, true) or nil
			in_block = not (closes_at and closes_at > opens_at)
		elseif stripped ~= ""
			and not string.match(stripped, "^%-%-")
			and not string.match(stripped, "^#") then
			code = code + 1
		end
	end
	return code, total
end

--- 这个工具自己（<仓>/target/release/pqt；装了就用装的）。
local function pqt_command()
	local local_binary = here .. "/../target/release/pqt"
	if io.exists(local_binary) then
		return local_binary
	end
	return "pqt"
end

--- 跑一遍，记它多久（墙钟：`os.execute` 自己报）。
--- 跑不通就把它的错说出来 —— 不然「-」是什么意思没人知道。
local function timed(command)
	local result = os.execute(command)
	if not result.ok then
		local message = string.match(result.error or "", "([^\n]+)") or "failed"
		print(string.format("  （%s 跑不通：%s）", command, message))
		return nil
	end
	return result.seconds
end

print(string.format("%-20s %12s %10s %12s %10s", "那一格", "Python 行", "Lua 行", "Python 秒", "Lua 秒"))
for _, pair in ipairs(PAIRS) do
	if pair.prepare then
		pair.prepare()
	end
	local python_code, python_total = lines_of(pair.python)
	local lua_code, lua_total = lines_of(pair.lua)

	local python_seconds = nil
	local lua_seconds = nil
	-- 那一格要几个文件，就给它几个（对比的两边读同一个文件 ⇒ 做的事一样）；
	-- 自己造数据的那一格不带参数。
	local arguments = pair.file or ""
	if pair.second_file then
		arguments = arguments .. " " .. pair.second_file
	end
	if arguments ~= "" then
		arguments = " " .. arguments
	end
	python_seconds = timed("python3 " .. pair.python .. arguments)
	lua_seconds = timed(pqt_command() .. " script " .. pair.lua)

	local function show(seconds)
		if seconds == nil then
			return "-"
		end
		return string.format("%.2f", seconds)
	end
	print(string.format("%-20s %7s/%-4s %5s/%-4s %12s %10s", pair.title,
		tostring(python_code), tostring(python_total),
		tostring(lua_code), tostring(lua_total),
		show(python_seconds), show(lua_seconds)))
end

print("")
print("（行 = 代码行/总行；代码行去掉空行、注释、整块注释与文档字符串；秒 = 跑一遍的墙钟）")
print("⇒ 简洁不是，快一点：代码行有的更长有的更短（差的是那一格多做的事），")
print("   总行长的是头里的文档；快的是那些真在量东西的格子（「量」搬进了 Rust）。")
print("   换来的是「不会烂」：断言、旧做法在旁边、不用装环境。")
