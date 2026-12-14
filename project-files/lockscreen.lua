-- 每日打卡 · 锁屏
--
-- 一次锁屏会话只有 on_load / on_draw，两个回调合计 ≤ 2000 ms，不能延长，
-- 也没有 on_input：只读 ctx.state 里主程序存下的数据，写盘和结算都留给主程序。
--
-- 内容：时间、日期（带星期标签）、四项统计、当天全部 6 个事项（待完成在前），
-- 激励语跟在日期后面。锁屏不显示操作提示小字。
--
-- 方向：锁屏固定横屏（manifest 的 display.orientation 写 landscape），画布 800×480。
-- 这里仍按画布宽高自适应（宽画布两栏、窄画布一列），但默认走的就是横版。

local M = require("shared")

local F
local cur = {}
local order = {}          -- 展示顺序：待完成在前，已完成在后
local done_n = 0
local total, done_total, pct, full, days = 0, 0, 0, 0, 1

local ORDER_SAMPLE = table.concat(M.TASKS, "") .. "累计任务已完成比例全勤天数待办事项第天"

local function load_fonts(ctx)
  F = {
    clock = M.font(ctx, 86, "0123456789:"),
    ampm = M.font(ctx, 22),
    date = M.font(ctx, 26, "0123456789.SUNMONTUEWEDTHUFRISAT"),
    week = M.font(ctx, 19, "SUNMONTUEWEDTHUFRISAT"),
    motto = M.font(ctx, 22, "Why not today?"),
    stat = M.font(ctx, 32, "0123456789%"),
    label = M.font(ctx, 15, ORDER_SAMPLE),
    task = M.font(ctx, 22, ORDER_SAMPLE),
    tag = M.font(ctx, 20, ORDER_SAMPLE),
  }
end

-- 一项：完成的画实心圆 + 白勾 + 删除线
local function draw_item(ctx, g, x, y, row_h, i)
  local cy = y + row_h // 2
  local text = M.TASKS[i]
  if cur[i] then
    g:circle(x + 18, cy, 11, { fill = true, color = M.INK })
    g:polyline({ x + 13, cy + 1, x + 16, cy + 4, x + 23, cy - 4 }, { color = M.PAPER, line_width = 2 })
    local w = M.width(F.task, text)
    if w > 2 then g:rect(x + 36, cy - 1, w, 2, { fill = true, color = M.INK }) end
  else
    g:circle(x + 18, cy, 11, { line_width = 3, color = M.INK })
  end
  M.text(g, F.task, x + 36, cy, text)
end

-- 一行四项统计：小标题在上，大数字在下
local function draw_stats(ctx, g, x, y, w, h)
  local gap = 8
  local cw = (w - gap * 3) // 4
  local cells = {
    { "累计任务", tostring(total) },
    { "已完成", tostring(done_total) },
    { "完成比例", pct .. "%" },
    { "全勤天数", tostring(full) },
  }
  for k = 1, 4 do
    local cx = x + (k - 1) * (cw + gap)
    M.text(g, F.label, cx, y + 16, cells[k][1])
    M.text(g, F.stat, cx, y + h - 24, cells[k][2])
  end
end

function on_load(ctx)
  load_fonts(ctx)

  local days_n, done_sum, full_n
  cur, days_n, done_sum, full_n = M.snap(ctx)
  done_n = 0
  for i = 1, M.N do if cur[i] then done_n = done_n + 1 end end

  -- 统计口径与主程序一致（含今天还没结算的部分）
  days = days_n
  total = days * M.N
  done_total = done_sum + done_n
  pct = 0
  if total > 0 then pct = math.floor(done_total * 100 / total + 0.5) end
  if pct > 100 then pct = 100 end
  full = full_n
  if done_n >= M.N then full = full + 1 end

  -- 待完成在前，已完成在后，两边都保持固定事项的顺序
  order = {}
  for i = 1, M.N do if not cur[i] then order[#order + 1] = i end end
  for i = 1, M.N do if cur[i] then order[#order + 1] = i end end
end

function on_draw(ctx, g)
  local W, H = ctx.screen.width, ctx.screen.height
  local wide = W > H
  local m = M.MARGIN
  local cw = W - m * 2
  local t = ctx.clock:now()

  -- ---- 时间与日期（大字号，粗体）
  local hm, ampm = M.clock_text(t)
  local clock_cy = wide and 62 or 100
  M.text(g, F.clock, m, clock_cy, hm, "left", M.INK, { tabular = true, bold = true })
  local cwid = M.width(F.clock, hm)

  local date_s = M.date_text(t)
  local motto_w = M.width(F.motto, M.MOTTO) + 1

  -- 日期（带黑底星期标签）后面接一句激励语；放不下就不画，不挤出屏幕
  local function date_line(x, y)
    if date_s ~= "" then
      x = M.draw_date_week(g, x, y, t, F.date, F.week) + 20
    end
    if x + motto_w <= W - m and M.MOTTO ~= "" then
      M.text(g, F.motto, x, y, M.MOTTO, "left", M.INK, { bold = true })
    end
  end

  if wide then
    local dx = m + cwid + 34
    if ampm then
      M.text(g, F.ampm, dx, clock_cy, ampm)
      dx = dx + M.width(F.ampm, ampm) + 12
    end
    date_line(dx, clock_cy)
  else
    local dy = clock_cy + 74
    date_line(m, dy)
    if ampm then
      M.text(g, F.ampm, m + M.date_week_width(F.date, F.week, t) + 14, dy, ampm)
    end
  end

  local head_line = wide and 128 or 208
  g:rect(0, head_line, W, 2, { fill = true, color = M.INK })

  -- ---- 统计
  local stat_y = head_line + 12
  local stat_h = wide and 70 or 78
  draw_stats(ctx, g, m, stat_y, cw, stat_h)

  -- ---- 黑标「待办事项」+ 右侧完成数
  local tag_y = stat_y + stat_h + 12
  local tag_w, tag_h = 128, wide and 36 or 34
  g:rect(m, tag_y, tag_w, tag_h, { radius = M.RADIUS, fill = true, color = M.INK })
  M.text(g, F.tag, m + 14, tag_y + tag_h // 2, "待办事项", "left", M.PAPER)
  M.text(g, F.task, W - m, tag_y + tag_h // 2,
    string.format("%d/%d", done_n, M.N), "right")

  -- ---- 事项：待完成在前、已完成在后
  local top = tag_y + tag_h + 12
  local row_h = wide and 54 or 56
  if wide then
    -- 横向：两栏三行
    local col_gap = 24
    local col_w = (cw - col_gap) // 2
    for k = 1, #order do
      local col = (k - 1) % 2
      local row = (k - 1) // 2
      draw_item(ctx, g, m + col * (col_w + col_gap), top + row * row_h, row_h, order[k])
    end
  else
    -- 竖向：一列，行间加点线
    for k = 1, #order do
      local y = top + (k - 1) * row_h
      draw_item(ctx, g, m, y, row_h, order[k])
      if k < #order then M.dotted(ctx, g, y + row_h - 2, m + 36, W - m) end
    end
  end
end
