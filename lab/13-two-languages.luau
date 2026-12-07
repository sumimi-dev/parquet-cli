local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-lab"
os.mkdir(directory)

local f = loadstring(io.read(here .. "/../test/fixture.luau"), here .. "/../test/fixture.luau")()

local PAIRS = {
	{
		title = "01 元数据的账",
		python = here .. "/python/acct.py",
		lua = here .. "/01-metadata-cost.luau",
		file = f.write("two-languages.parquet", "sorted", { compression = "zstd" }).out,
	},
	{
		title = "02 逐列对账",
		python = here .. "/python/coldiff.py",
		lua = here .. "/02-column-diff.luau",
		file = f.write("two-languages.parquet", "sorted", { compression = "zstd" }).out,
		second_file = f.write("two-languages-2.parquet", "shuffled", { compression = "zstd" }).out,
	},
	{
		title = "03 压缩级别的曲线",
		python = here .. "/python/levels.py",
		lua = here .. "/03-level-curve.luau",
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
		local opens = string.match(stripped, "^%-%-%[%[") or string.match(stripped, '^%\"%\"%\"')
		local closes = string.match(stripped, "%]%]") or string.match(stripped, '%\"%\"%\"')
		if in_block then
			if closes then
				in_block = false
			end
		elseif opens then
			local opens_at = string.find(stripped, opens, 1, true)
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

local function pqt_command()
	local local_binary = here .. "/../target/release/pqt"
	if io.exists(local_binary) then
		return local_binary
	end
	return "pqt"
end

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
