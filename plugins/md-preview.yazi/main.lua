--- Markdown 排版预览：调用 glow 把 .md 渲染成带颜色的排版文本
-- 依赖：glow（brew install glow）
local M = {}

local MIN_WIDTH = 40 -- 预览栏太窄时也要保证 glow 的最小换行宽度
local MAX_SIZE = 1024 * 1024 -- 超过 1 MiB 的文件退回内置的纯文本预览
local MAX_CACHE = 40

local cache = {}

--- 以「路径 + 宽度 + 修改时间」为键缓存 glow 的输出，滚动时不必重复渲染
local function cache_key(job)
	local cha = job.file.cha
	return string.format("%s|%d|%s", tostring(job.file.url), job.area.w, cha and cha.mtime or "?")
end

--- 去掉终端超链接转义序列（OSC 8），只保留颜色和粗斜体
local function strip_osc8(s)
	return (s:gsub("\27%]8;[^\27\7]*(\7|\27\\)", ""))
end

local function split_lines(s)
	return strip_osc8(s):gsub("\r\n", "\n"):gsub("\r", "\n"):gsub("[ \t]+\n", "\n"):gmatch("[^\n]*")
end

---@param job Job
---@return string[]? lines
local function render(job)
	local key = cache_key(job)
	if cache[key] then
		return cache[key]
	end

	local width = math.max(MIN_WIDTH, job.area.w)
	local output, err = Command("glow")
		:arg({ "-s", "dark", "-w", tostring(width), tostring(job.file.url) })
		-- glow 会读标准输入，不关掉的话在 yazi 里会卡住
		:stdin(Command.NULL)
		:stdout(Command.PIPED)
		:stderr(Command.PIPED)
		:output()

	if not output then
		ya.err(string.format("[md-preview] Failed to start `glow`: %s", err))
		return nil
	elseif not output.status.success then
		ya.err(string.format("[md-preview] `glow` exited with %s: %s", output.status.code, output.stderr))
		return nil
	end

	local lines = {}
	for line in split_lines(output.stdout) do
		lines[#lines + 1] = line
	end
	if #lines > 0 and lines[#lines] == "" then
		lines[#lines] = nil
	end

	local n = 0
	for _ in pairs(cache) do
		n = n + 1
	end
	if n >= MAX_CACHE then
		-- 缓存条数过多时整体清空，避免长时间使用后内存无限增长
		cache = {}
	end
	cache[key] = lines
	return lines
end

---@param job Job
function M:peek(job)
	-- 文件过大或 glow 渲染失败时，退回 yazi 内置的纯文本预览
	local cha = job.file.cha
	local lines
	if not (cha and cha.len and cha.len > MAX_SIZE) then
		lines = render(job)
	end
	if not lines then
		return require("code"):peek(job)
	end

	local skip, limit = math.max(0, job.skip), job.area.h
	if #lines == 0 or skip >= #lines then
		-- 已滚动超过末尾时，把位置拉回最后一屏
		if skip > 0 then
			ya.emit("peek", { math.max(0, #lines - limit), only_if = job.file.url, upper_bound = true })
		end
		return
	end

	-- 预览栏的内容必须通过 ya.preview_widget 一次性提交，直接渲染不会显示
	local elements = {}
	for i = skip + 1, math.min(#lines, skip + limit) do
		elements[#elements + 1] = ui.Line.parse(lines[i]):area(ui.Rect {
			x = job.area.x,
			y = job.area.y + i - skip - 1,
			w = job.area.w,
			h = 1,
		})
	end
	ya.preview_widget(job, elements)
end

---@param job Job
function M:seek(job)
	local h = cx.active.current.hovered
	if h and h.url == job.file.url then
		ya.emit("peek", { math.max(0, cx.active.preview.skip + job.units), only_if = job.file.url })
	end
end

return M
