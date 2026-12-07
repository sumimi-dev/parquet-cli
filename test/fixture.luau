-- 共享的那些东西：**统一的参数** · 造行 · 写文件 · 断言。
--
-- 这个文件是**一套参数与一套行**的唯一出处：测试集里的每个脚本都用它，
-- 所以各个测试之间的数是可比的，而每个脚本**只动一个变量**（顺序 / schema / 路径 / 一个设置）。
--
-- Luau 没有 require（要用预加载器），所以用 loadstring 加载。

-- 参数与助手在脚本旁边，**写出来的文件在临时目录里**（别把仓弄脏）。
local here = string.match(arg[0] or "", "^(.*)/[^/]*$") or "."
-- **我住在哪**：调用方把路径作为 chunk 名传进来（loadstring 的第二个参数）
-- ⇒ 参数就在我旁边。没有的话就用运行脚本的目录。
--
-- 注意 `debug.getinfo(1, ...)` 在 chunk 里给的是**调用者** ⇒ 得在一个函数里问，
-- 那个函数的 source 才是这个 chunk 的。
local function chunk_source()
	local info = debug.getinfo and debug.getinfo(1, "S")
	return info and info.source or ""
end
local mine = string.match(chunk_source(), "^@(.*)$") or ""
local home = string.match(mine, "^(.*)/[^/]*$") or here

-- 参数在哪：我旁边，或者往上找 test/params.json
-- （lab/ 里的脚本、仓库外的脚本，都从这里借这个 fixture ⇒ 得自己找得到）。
local function params_path()
	local candidates = { home .. "/params.json", here .. "/params.json" }
	local up = here
	for _ = 1, 4 do
		up = up .. "/.."
		table.insert(candidates, up .. "/test/params.json")
	end
	for _, candidate in ipairs(candidates) do
		if io.exists(candidate) then
			return candidate
		end
	end
	return candidates[1]
end

local params = json.decode(io.read(params_path()))
local directory = (os.getenv("TMPDIR") or "/tmp") .. "/pqt-test"
os.mkdir(directory)

local fixture = {}
fixture.params = params
fixture.directory = directory

-- 造一批行。order 决定行的顺序：sorted（默认）· shuffled · reversed。
function fixture.rows(order)
	local rows = {}
	for i = 1, params.rows do
		table.insert(rows, {
			id = i,
			country = "country-" .. tostring(i % params.countries),
			note = string.rep("x", params.note_length),
		})
	end
	if order == "shuffled" then
		local shuffled = {}
		for i = 1, params.rows do
			table.insert(shuffled, rows[((i * 7919) % params.rows) + 1])
		end
		return shuffled
	elseif order == "reversed" then
		local reversed = {}
		for i = params.rows, 1, -1 do
			table.insert(reversed, rows[i])
		end
		return reversed
	end
	return rows
end

-- 统一的那份设置（bench 的基线也要用它：页脚里没有压缩级别，
-- 所以「文件自己的设置」那个基线其实用的是默认级别 —— 这里我们自己给准）。
function fixture.plan(extra)
	local plan = {
		compression = params.compression,
		compression_level = params.compression_level,
		row_group_size = params.row_group_size,
	}
	for key, value in pairs(extra or {}) do
		plan[key] = value
	end
	return plan
end

-- 写一份文件：用统一的参数，只多一个 order 与额外的设置。
function fixture.write(name, order, extra)
	local plan = fixture.plan(extra)
	local path = directory .. "/" .. name
	local written = pqt.write(path, fixture.rows(order or "sorted"), plan)
	written.out = path
	return written
end

-- 断言：不对就报错（测试以报错为失败）。
function fixture.check(ok, message)
	if not ok then error(message, 2) end
end

return fixture
