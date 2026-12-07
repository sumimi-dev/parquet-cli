local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
local f = loadstring(io.read(here .. "/../test/fixture.luau"), here .. "/../test/fixture.luau")()

local function lines_of(path)
	local ok, text = pcall(io.read, path)
	if not ok then
		return nil, nil
	end
	local total, code, in_block = 1, 0, false
	for _ in string.gmatch(text, "\n") do
		total = total + 1
	end
	for line in string.gmatch(text, "([^\n]+)") do
		local stripped = string.match(line, "^%s*(.-)%s*$")
		local opens = string.match(stripped, "^%-%-%[%[") or string.match(stripped, '^%\"%\"%\"')
		local closes = string.match(stripped, "%]%]") or string.match(stripped, '%\"%\"%\"')
		if in_block then
			in_block = not closes
		elseif opens then
			local at = string.find(stripped, opens, 1, true)
			local after = closes and string.find(stripped, closes, at + 1, true) or nil
			in_block = not (after and after > at)
		elseif stripped ~= "" and not string.match(stripped, "^%-%-") and not string.match(stripped, "^#") then
			code = code + 1
		end
	end
	return code, total
end

local function timed(command)
	local result = os.execute(command .. " >/dev/null 2>&1")
	return result.ok and result.seconds or nil
end

local source = f.write("two-languages.parquet", "sorted", { compression = "zstd" }).out
local pqt = here .. "/../target/release/pqt"
local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-lab"
os.mkdir(directory)

local csv = directory .. "/rows.csv"
local lines = { "id,country,note" }
for _, row in f.rows("sorted") do
	table.insert(lines, row.id .. "," .. row.country .. "," .. row.note)
end
io.write(csv, table.concat(lines, "\n"))
os.execute("mkdir -p /tmp/shapes && cp '" .. csv .. "' /tmp/shapes/sorted.csv")

local PAIRS = {
	{ "01 元数据的账", "acct.py", "01-metadata-cost.luau", source },
	{ "02 逐列对账", "coldiff.py", "02-column-diff.luau", source .. " " .. source },
	{ "03 压缩级别的曲线", "levels.py", "03-level-curve.luau", "sorted" },
	{ "04 形状与编码", "shapes.py", "04-shapes.luau", tostring(f.params.rows) },
	{ "05 矩阵", "final.py", "05-matrix.luau", source },
}

print(string.format("%-20s%10s%10s%10s%10s", "那一格", "Python", "Lua", "Python 秒", "Lua 秒"))
for _, pair in ipairs(PAIRS) do
	local pc, pt = lines_of(here .. "/python/" .. pair[2])
	local lc, lt = lines_of(here .. "/" .. pair[3])
	local ps = timed("python3 " .. here .. "/python/" .. pair[2] .. " " .. pair[4])
	local ls = timed(pqt .. " script " .. here .. "/" .. pair[3])
	print(string.format("%-20s%6d/%-3d%6d/%-3d%10s%10s", pair[1], pc, pt, lc, lt,
		ps and string.format("%.2f", ps) or "-", ls and string.format("%.2f", ls) or "-"))
end
