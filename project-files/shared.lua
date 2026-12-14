-- 每日打卡：主程序（index.lua）与锁屏（lockscreen.lua）共用
--   · 固定的 6 个每日待办（不能增、不能删）
--   · 逻辑日：本地时间 5:00 换日，每天 5:00 重新设定当天的 6 个事项
--   · 统计：累计任务数、累计完成数、完成比例、全勤天数
--   · 存档：全部放在 ctx.state（很小），锁屏读同一份
local M = {}

M.PAPER, M.INK = 0, 15
M.MARGIN = 20
M.RADIUS = 8
M.LINE = 2

-- 每天 5:00 重新开始（前一天打好的勾全部清空，结果并入累计）
M.DAY_START_HOUR = 5

-- 固定事项：顺序即显示顺序，条数固定为 6
M.TASKS = {
  "百题斩",
  "数学解答练习",
  "俄语每日词汇",
  "俄语每日阅读",
  "错题整理重做",
  "地理每日一课",
}
M.N = #M.TASKS

-- 每天看的一句激励话（用户自己写的），用粗体绘制
M.MOTTO = "Why not today?"

local WEEK = { "SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT" }

-- ---------------------------------------------------------------- 字体与文字

local font_cache = {}

-- 任意字号（8–96）：用设备用户选的字体；没有可用 TTF 时退回系统字体
function M.font(ctx, px, sample)
  local key = px .. "|" .. (sample or "")
  local f = font_cache[key]
  if f then return f end
  if ctx.fonts.size then f = ctx.fonts:size(px, sample) end
  if not (f and f.px) then
    f = px >= 28 and ctx.fonts.large or ctx.fonts.medium
  end
  font_cache[key] = f
  return f
end

-- 位置用对齐方式定，不用字号估算宽度
function M.text(g, font, x, y, s, align, color, extra)
  local o = {
    font = font,
    color = color or M.INK,
    align = align or "left",
    valign = "middle",
  }
  if extra then
    for k, v in pairs(extra) do o[k] = v end
  end
  g:text(x, y, tostring(s), o)
end

function M.width(font, s)
  local w = font:measure(tostring(s))
  if type(w) == "number" then return w end
  return 0
end

function M.dotted(ctx, g, y, x0, x1)
  if ctx.capabilities and ctx.capabilities.pattern then
    g:pattern(x0, y, x1 - x0 + 1, 1, { kind = "dot", density = 50, color = M.INK })
  else
    g:rect(x0, y, x1 - x0 + 1, 1, { fill = true, color = M.INK })
  end
end

-- ---------------------------------------------------------------- 时间与日期

-- 公历日序号（Howard Hinnant 的 days_from_civil），不依赖时区
local function civil_day(y, m, d)
  if m <= 2 then y = y - 1 end
  local era = math.floor(y / 400)
  local yoe = y - era * 400
  local mp = (m + 9) % 12
  local doy = math.floor((153 * mp + 2) / 5) + d - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  return era * 146097 + doe
end

-- 逻辑日序号：过了本地 5:00 才算新的一天；时钟没对上时返回 nil
function M.today(ctx)
  local t = ctx.clock:now()
  if not t.valid or type(t.year) ~= "number" then return nil end
  local n = civil_day(t.year, t.month, t.day)
  if t.hour < M.DAY_START_HOUR then n = n - 1 end
  return n
end

-- "08:30"；设备用 12 小时制时另外返回 AM/PM
function M.clock_text(t)
  if not (t and t.valid) then return "--:--", nil end
  local h, ampm = t.hour, nil
  if t.hour12 then
    ampm = h < 12 and "AM" or "PM"
    h = h % 12
    if h == 0 then h = 12 end
  end
  return string.format("%02d:%02d", h, t.minute), ampm
end

-- 日期：月.日（如 11.20），不带年份
function M.date_text(t)
  if not (t and t.valid) then return "" end
  return string.format("%02d.%02d", t.month, t.day)
end

function M.week_text(t)
  if not (t and t.valid) then return "" end
  return WEEK[(t.weekday or 0) + 1] or ""
end

-- 日期 + 星期标签的总宽度（星期画成黑底白字的小标签）
local WEEK_PAD, WEEK_GAP = 8, 10

function M.date_week_width(date_font, week_font, t)
  local ds, ws = M.date_text(t), M.week_text(t)
  local w = M.width(date_font, ds)
  if ws ~= "" then w = w + WEEK_GAP + M.width(week_font, ws) + WEEK_PAD * 2 end
  return w
end

-- 画「11.20 + 黑底 FRI」：日期粗体，星期用小标签，居中对齐到 cy
function M.draw_date_week(g, x, cy, t, date_font, week_font)
  local ds, ws = M.date_text(t), M.week_text(t)
  M.text(g, date_font, x, cy, ds, "left", M.INK, { bold = true })
  x = x + M.width(date_font, ds)
  if ws == "" then return x end

  local tw = M.width(week_font, ws)
  local tag_w = tw + WEEK_PAD * 2
  local tag_h = math.max(22, week_font.line_height)
  local tag_x = x + WEEK_GAP
  g:rect(tag_x, cy - tag_h // 2, tag_w, tag_h, { radius = 6, fill = true, color = M.INK })
  M.text(g, week_font, tag_x + WEEK_PAD, cy, ws, "left", M.PAPER, { bold = true })
  return tag_x + tag_w
end

-- ---------------------------------------------------------------- 存档与统计

local function blank(s)
  s.cur = {}
  for i = 1, M.N do s.cur[i] = false end
end

-- 当天已完成几项
function M.today_done(s)
  local n = 0
  for i = 1, M.N do
    if s.cur and s.cur[i] == true then n = n + 1 end
  end
  return n
end

-- 补齐存档字段并在换日后结算：把上一天的结果并入累计，再把当天清零。
-- 返回 true 表示改动了存档（调用方应 save_state）。
function M.sync(ctx)
  local s = ctx.state
  if type(s.days) ~= "number" or s.days < 1 then s.days = 1 end
  if type(s.done) ~= "number" or s.done < 0 then s.done = 0 end
  if type(s.full) ~= "number" or s.full < 0 then s.full = 0 end
  if type(s.cur) ~= "table" then blank(s) end
  for i = 1, M.N do
    if type(s.cur[i]) ~= "boolean" then s.cur[i] = false end
  end

  local today = M.today(ctx)
  if not today then return false end              -- 还没校时：先按存档里的记录
  if type(s.day) ~= "number" then
    s.day = today
    return true
  end
  if today <= s.day then return false end         -- 同一天，或时间被往回拨

  -- 结算上一天
  local n = M.today_done(s)
  s.done = s.done + n
  if n >= M.N then s.full = s.full + 1 end
  -- 中间没打开过的日子也算天数，那些天完成 0 项
  s.days = s.days + (today - s.day)
  s.day = today
  blank(s)
  return true
end

-- 累计统计：今天勾选 + 已结算的累计
function M.stats(s)
  local n = M.today_done(s)
  local days = (type(s.days) == "number" and s.days >= 1) and s.days or 1
  local total = days * M.N
  local done = (type(s.done) == "number" and s.done or 0) + n
  local pct = 0
  if total > 0 then pct = math.floor(done * 100 / total + 0.5) end
  if pct > 100 then pct = 100 end
  local full = (type(s.full) == "number" and s.full or 0)
  if n >= M.N then full = full + 1 end
  return total, done, pct, full, days
end

-- 锁屏只读快照：换了日就按新的一天算（上一天的结果先并进累计），
-- 但不写存档、不改 ctx.state。返回 cur, days, done, full。
function M.snap(ctx)
  local s = ctx.state
  local days = tonumber(s.days) or 1
  local done = tonumber(s.done) or 0
  local full = tonumber(s.full) or 0
  local cur = {}
  for i = 1, M.N do
    cur[i] = (type(s.cur) == "table" and s.cur[i] == true) or false
  end
  local today = M.today(ctx)
  if today and type(s.day) == "number" and today > s.day then
    local n = M.today_done(s)
    done = done + n
    if n >= M.N then full = full + 1 end
    days = days + (today - s.day)
    for i = 1, M.N do cur[i] = false end
  end
  return cur, days, done, full
end

return M
