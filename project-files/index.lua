-- 每日打卡 · XTApp API 2.18（应用内可切换横竖屏）
--
-- 固定的 6 个每日事项，每天本地时间 5:00 重新开始：
--   1 百题斩  2 数学解答练习  3 俄语每日词汇
--   4 俄语每日阅读  5 错题整理重做  6 地理每日一课
--
-- 画面（横向 800×480 / 竖向 480×800 都自适应）：
--   顶部：激励语 + 大字号时间与日期
--   事项：6 条，点按 / 确定键打勾划掉
--   统计：累计任务、已完成、完成比例、全勤天数 + 今日进度条 + 第几天
--   右上角两颗小键：转横屏 / 转竖屏、设为锁屏
--
-- 方向：manifest 声明竖屏；解锁后按上次的选择（首次横屏），右上角小键可随时切换。
-- 锁屏跟着应用内的选择走：竖屏时锁屏是竖页，横屏时锁屏把整页旋转 90° 画成横页
-- （锁屏会话不能自己改屏幕方向，只能这样画）。选择存在 ctx.state.orientation 里。
-- 数据：全部在 ctx.state（很小），换日结算在 shared.sync 里做一次，锁屏读同一份。

local M = require("shared")

local PAPER, INK = M.PAPER, M.INK
local MARGIN = M.MARGIN
local N = M.N

-- 焦点槽：1..6 事项，7 锁屏键，8 方向切换键
local SLOT_LOCK = N + 1
local SLOT_TURN = N + 2
local SLOTS = N + 2

local DEFAULT_ORIENT = "landscape"   -- 解锁后首次打开用横屏

local sel = 1
local cursor = false       -- 用过按键才画焦点框
local lock_pending = false
local timer
local first_frame = true   -- 首帧要光栅化很多字，先延长一次时间预算

-- 字号：一处定义，画的时候只用这几个
local PX = {
  clock = 54,
  motto = 22,
  stat = 36,
  task = 23,
  label = 16,
  keyhint = 24,
}

local MOTTO_SAMPLE = "Why not today?"
local LABEL_SAMPLE = "累计任务已完成比例全勤天数转横竖屏第天"
-- 事项字体取样：直接取事项表，改事项名时字体自动覆盖到新字
local TASK_SAMPLE = table.concat(M.TASKS, "")

local function fonts(ctx)
  return {
    clock = M.font(ctx, PX.clock, "0123456789:"),
    date = M.font(ctx, 22, "0123456789.SUNMONTUEWEDTHUFRISAT"),
    date_small = M.font(ctx, 17, "0123456789.SUNMONTUEWEDTHUFRISAT"),
    week = M.font(ctx, 17, "SUNMONTUEWEDTHUFRISAT"),
    motto = M.font(ctx, PX.motto, MOTTO_SAMPLE),
    stat = M.font(ctx, PX.stat, "0123456789%"),
    stat_large = M.font(ctx, 48, "0123456789%"),
    stat_small = M.font(ctx, 28, "0123456789%"),
    task = M.font(ctx, PX.task, TASK_SAMPLE),
    label = M.font(ctx, PX.label, LABEL_SAMPLE),
    keyhint = M.font(ctx, PX.keyhint, "返回确定上下"),
  }
end
-- ---------------------------------------------------------------- 布局

local function layout(ctx, W, H)
  local L = { W = W, H = H, wide = W > H }
  L.body_top = 104
  -- 有触摸：不留提示行；无触摸：底部留出系统样式的按键页签
  L.body_bottom = H - (ctx.input.pointer and 16 or 60)
  local avail = W - MARGIN * 2
  local rows_h = L.body_bottom - L.body_top

  -- 右上角两颗小图标键：左为方向切换，右为锁屏。32×32 方形，竖屏也不会顶到日期
  local ICON = 32
  L.icon = ICON
  L.icon_y = 30                                  -- 与时钟中线对齐
  L.lock_x = W - MARGIN - ICON
  L.lock_y = L.icon_y
  L.lock_hit = { x = L.lock_x - 6, y = L.icon_y - 10, w = ICON + 12, h = 44 }
  L.turn_x = L.lock_x - ICON - 12
  L.turn_y = L.icon_y
  L.turn_hit = { x = L.turn_x - 6, y = L.icon_y - 10, w = ICON + 12, h = 44 }
  -- 顶栏右侧留给图标的宽度（时间与日期不能超过这里）
  L.head_right = L.turn_x - 12

  if L.wide then
    -- 横向：左栏只放事项，右栏统计给足宽度，数字用更大的字号
    L.gap = 28
    L.right_w = math.min(404, math.floor(avail * 0.53))
    L.list_x = MARGIN
    L.list_w = avail - L.right_w - L.gap
    L.row_h = math.min(60, math.max(36, rows_h // N))

    L.card_gap = 14
    L.card_w = (L.right_w - L.card_gap) // 2
    L.card_h = math.min(120, math.max(64, (rows_h - 96) // 2))
    L.card_x1 = L.list_x + L.list_w + L.gap
    L.card_x2 = L.card_x1 + L.card_w + L.card_gap
    L.card_y1 = L.body_top + 6
    L.card_y2 = L.card_y1 + L.card_h + L.card_gap
    L.bar_x, L.bar_w = L.card_x1, L.right_w
    L.bar_y = L.card_y2 + L.card_h + 32
    L.bar_h = 18
    L.note_y = L.bar_y + L.bar_h + 22
  else
    -- 竖向：上事项，下统计；高度从下往上排，保证卡片、进度条、注释行各有位置
    L.list_x = MARGIN
    L.list_w = avail

    L.card_gap = 12
    L.card_w = (avail - L.card_gap) // 2
    L.card_h = 100
    L.bar_h = 16
    -- 卡片两行 + 进度标题与条 + 底部注释行共需要的高度，剩下才给事项
    local need = 22 + L.card_h * 2 + L.card_gap + 32 + L.bar_h + 18 + 26
    L.row_h = math.max(30, math.min(56, (rows_h - need) // N))

    L.card_x1 = MARGIN
    L.card_x2 = MARGIN + L.card_w + L.card_gap
    L.card_y1 = L.body_top + N * L.row_h + 22
    L.card_y2 = L.card_y1 + L.card_h + L.card_gap
    L.bar_x, L.bar_w = MARGIN, avail
    L.bar_y = L.card_y2 + L.card_h + 32
    L.note_y = L.bar_y + L.bar_h + 18
  end
  return L
end

-- ---------------------------------------------------------------- 方向

local function orient_of(ctx)
  local o = ctx.screen and ctx.screen.orientation
  if o == "portrait" or o == "landscape" then return o end
  if ctx.screen.width > ctx.screen.height then return "landscape" end
  return "portrait"
end

local function can_turn(ctx)
  return ctx.screen ~= nil and ctx.screen.set_orientation ~= nil
end

local function toggle_orientation(ctx)
  if not can_turn(ctx) then return false end
  local o = orient_of(ctx) == "landscape" and "portrait" or "landscape"
  ctx.state.orientation = o
  if ctx.screen:set_orientation(o) ~= true then return false end
  ctx:save_state()
  ctx:invalidate()
  return true
end

-- ---------------------------------------------------------------- 存档

local function sync_save(ctx)
  if M.sync(ctx) then ctx:save_state() end
end

local function toggle(ctx, i)
  sync_save(ctx)
  local s = ctx.state
  s.cur = s.cur or {}
  s.cur[i] = not (s.cur[i] == true)
  ctx:save_state()
  ctx:invalidate()
end

-- 每分钟对准整分重画一次：时间、以及 5:00 的换日与结算都在这里发生
local function schedule(ctx)
  if timer then timer:cancel() end
  local t = ctx.clock:now()
  local wait = (t.valid and (60 - t.second) or 60) * 1000
  timer = ctx:after(wait, function(c)
    sync_save(c)
    c:invalidate()
    schedule(c)
  end)
end

-- ---------------------------------------------------------------- 锁屏开关

local function lock_is_on(ctx)
  return ctx.lockscreen ~= nil and ctx.lockscreen:is_default() == true
end

local function lock_toast(ctx, text)
  if ctx.dialog and ctx.dialog.toast then ctx.dialog:toast(text) end
end

local function toggle_lock(ctx)
  local L = ctx.lockscreen
  if not L then return false end
  if L:is_default() then
    if L.clear_default then
      L:clear_default()
      lock_pending = false
      lock_toast(ctx, "已关闭锁屏")
    end
  else
    L:set_default()
    if L:is_default() then
      lock_pending = false
      lock_toast(ctx, "已设为锁屏")
    else
      lock_pending = true
    end
  end
  ctx:invalidate()
  return true
end

-- ---------------------------------------------------------------- 绘制

local function draw_lock_icon(ctx, g, L)
  local on = lock_is_on(ctx)
  local cx = L.lock_x + L.icon // 2
  local top = L.lock_y + 4

  -- 锁梁：半径 6 的上半圆，两端落在锁体上沿
  local body_top = top + 8
  g:arc(cx, body_top, 6, 180, 360, { line_width = 3, color = INK })

  -- 锁体：18×13 圆角 3
  local bw, bh = 18, 13
  local bx = cx - bw // 2
  if on then
    g:rect(bx, body_top, bw, bh, { radius = 3, fill = true, color = INK })
    g:circle(cx, body_top + 5, 1, { fill = true, color = PAPER })
    g:rect(cx - 1, body_top + 5, 2, 4, { fill = true, color = PAPER })
  else
    g:rect(bx, body_top, bw, bh, { radius = 3, line_width = 3, color = INK })
    g:circle(cx, body_top + 5, 1, { fill = true, color = INK })
    g:rect(cx - 1, body_top + 5, 2, 4, { fill = true, color = INK })
  end
end

-- 方向切换图标：一圈顺时针箭头，缺口在右下，箭头指向转动方向
local function draw_turn_key(ctx, g, L, F)
  local s = L.icon
  local cx, cy = L.turn_x + s // 2, L.turn_y + s // 2
  local r = 9

  -- 顺时针画到正右方就停（90° 是下方，270° 是上方）
  g:arc(cx, cy, r, 90, 355, { line_width = 3, color = INK })

  -- 箭头：接在右端的实心三角，朝下，表示「转一圈」
  g:polygon({
    cx + r, cy + 9,
    cx + r - 5, cy + 1,
    cx + r + 5, cy + 1,
  }, { fill = true, color = INK })

  if not can_turn(ctx) then
    -- 设备不支持在会话中换方向：划一道斜线
    g:line(cx - 12, cy + 12, cx + 12, cy - 12, { line_width = 2, color = INK })
  end
  if cursor and sel == SLOT_TURN then
    g:rect(L.turn_x - 5, L.turn_y - 5, s + 10, s + 10, { radius = 10, line_width = 2, color = INK })
  end
end

local function draw_header(ctx, g, L, F)
  -- 大字号时间 + 日期与周次（都用粗体）
  local t = ctx.clock:now()
  local hm, ampm = M.clock_text(t)
  local clock_cy = 44
  M.text(g, F.clock, MARGIN, clock_cy, hm, "left", INK, { tabular = true, bold = true })
  local x = MARGIN + M.width(F.clock, hm) + 38
  if ampm then
    M.text(g, F.date, x, clock_cy + 4, ampm, "left", INK, { bold = true })
    x = x + M.width(F.date, ampm) + 14
  end

  local date_s = M.date_text(t)
  if date_s ~= "" and x < L.head_right then
    -- 剩余宽度不够时降一档字号，不与右上角图标叠在一起
    local dfont, wfont = F.date, F.week
    if x + M.date_week_width(dfont, wfont, t) > L.head_right then
      dfont, wfont = F.date_small, F.week
    end
    if x + M.date_week_width(dfont, wfont, t) <= L.head_right then
      M.draw_date_week(g, x, clock_cy + 4, t, dfont, wfont)
    end
  end

  draw_turn_key(ctx, g, L, F)
  draw_lock_icon(ctx, g, L)
  if cursor and sel == SLOT_LOCK then
    g:rect(L.lock_hit.x, L.lock_hit.y, L.lock_hit.w, L.lock_hit.h,
      { radius = M.RADIUS, line_width = 2, color = INK })
  end

  g:rect(0, 96, L.W, 2, { fill = true, color = INK })
end

local function draw_task(ctx, g, L, F, i, top)
  local done = ctx.state.cur and ctx.state.cur[i] == true
  local cx = L.list_x + 22
  local cy = top + L.row_h // 2
  local text = M.TASKS[i]
  local tx = L.list_x + 46

  if done then
    -- 完成：实心圆 + 白勾 + 文字删除线
    g:circle(cx, cy, 13, { fill = true, color = INK })
    g:polyline({ cx - 6, cy + 1, cx - 2, cy + 5, cx + 6, cy - 4 }, { color = PAPER, line_width = 2 })
    local w = M.width(F.task, text)
    if w > 2 then g:rect(tx, cy - 1, w, 2, { fill = true, color = INK }) end
  else
    g:circle(cx, cy, 13, { line_width = 3, color = INK })
  end

  M.text(g, F.task, tx, cy, text)

  if i < N then M.dotted(ctx, g, top + L.row_h - 1, tx, L.list_x + L.list_w) end
  if cursor and sel == i then
    g:rect(L.list_x, top, L.list_w, L.row_h, { radius = M.RADIUS, line_width = 2, color = INK })
  end
end

-- 一张统计卡：小标题在上，大数字在下（黑底白字用于完成比例）
-- 字号按卡片实际高度选：从 48 开始试，放不下就降一档，保证标题与数字不会压住
local function draw_card(ctx, g, F, x, y, w, h, label, value, invert)
  local pad = 12
  local label_y = y + pad + F.label.line_height // 2
  local label_bottom = label_y + F.label.line_height // 2

  local vf = F.stat_small
  local cands = { F.stat_large, F.stat, F.stat_small }
  for k = 1, #cands do
    local f = cands[k]
    if y + h - pad - f.line_height >= label_bottom + 4 then
      vf = f
      break
    end
  end
  local value_y = y + h - pad - vf.line_height // 2

  if invert then
    g:rect(x, y, w, h, { radius = M.RADIUS, fill = true, color = INK })
    M.text(g, F.label, x + pad, label_y, label, "left", PAPER)
    M.text(g, vf, x + pad, value_y, value, "left", PAPER, { bold = true })
  else
    g:rect(x, y, w, h, { radius = M.RADIUS, line_width = 2, color = INK })
    M.text(g, F.label, x + pad, label_y, label)
    M.text(g, vf, x + pad, value_y, value, "left", INK, { bold = true })
  end
end

local function draw_stats(ctx, g, L, F, s)
  local total, done, pct, full, days = M.stats(s)
  local x1, x2 = L.card_x1, L.card_x2
  local y1, y2 = L.card_y1, L.card_y2

  draw_card(ctx, g, F, x1, y1, L.card_w, L.card_h, "累计任务", tostring(total), false)
  draw_card(ctx, g, F, x2, y1, L.card_w, L.card_h, "已完成", tostring(done), false)
  draw_card(ctx, g, F, x1, y2, L.card_w, L.card_h, "完成比例", pct .. "%", true)
  draw_card(ctx, g, F, x2, y2, L.card_w, L.card_h, "全勤天数", tostring(full), false)

  -- 今日进度条
  local today = M.today_done(s)
  M.text(g, F.label, L.bar_x, L.bar_y - 18, "今日进度")
  M.text(g, F.label, L.bar_x + L.bar_w, L.bar_y - 18, string.format("%d/%d", today, N), "right")
  g:rect(L.bar_x, L.bar_y, L.bar_w, L.bar_h, { line_width = 2, color = INK })
  local inner = L.bar_w - 8
  local fillw = math.floor(inner * today / N + 0.5)
  if fillw > 0 then
    g:rect(L.bar_x + 4, L.bar_y + 4, fillw, L.bar_h - 8, { fill = true, color = INK })
  end

  -- 「第几天」在左，激励语在右（只占一行，不另起一块）
  M.text(g, F.label, L.bar_x, L.note_y, string.format("第 %d 天", days))
  local mw = M.width(F.motto, M.MOTTO) + 1
  M.text(g, F.motto, L.bar_x + L.bar_w - mw, L.note_y, M.MOTTO, "left", INK, { bold = true })
end

-- 没有触摸的设备：底部两个系统样式的按键页签，对应机身按键
local function draw_key_hints(ctx, g, L, F)
  if ctx.input.pointer then return end
  local k = ctx.input.keys
  local function tab(x, a, b)
    local y, w, h = L.H - 42, 184, 42
    g:rect(x, y, w, h, { radius = M.RADIUS, line_width = 2, color = INK })
    g:rect(x, L.H - 8, w, 8, { fill = true, color = PAPER })
    g:rect(x, L.H - 10, 2, 10, { fill = true, color = INK })
    g:rect(x + w - 2, L.H - 10, 2, 10, { fill = true, color = INK })
    g:rect(x + 91, y + 12, 1, 18, { fill = true, color = INK })
    M.text(g, F.keyhint, x + 46, y + 21, a, "center")
    M.text(g, F.keyhint, x + 138, y + 21, b, "center")
  end
  tab(40, k.back and "返回" or "", k.ok and "确定" or "")
  if k.up or k.down then
    tab(L.W - 224, k.up and "上" or "", k.down and "下" or "")
  end
end

function on_load(ctx)
  -- 打开时按上次选的方向（首次横屏）；manifest 声明竖屏，锁屏因此默认竖屏
  local want = ctx.state.orientation
  if want ~= "portrait" and want ~= "landscape" then want = DEFAULT_ORIENT end
  -- 锁屏也读这份选择：无论能不能当场换方向，都把选择写进存档
  ctx.state.orientation = want
  if can_turn(ctx) then
    ctx.screen:set_orientation(want)
  end
  ctx:save_state()

  sync_save(ctx)
  if ctx.budget and ctx.budget.extend then ctx.budget:extend() end
  fonts(ctx)
  schedule(ctx)
end

function on_resume(ctx)
  if lock_pending then
    lock_pending = false
    if lock_is_on(ctx) then
      lock_toast(ctx, "已设为锁屏")
    else
      lock_toast(ctx, "未设置锁屏")
    end
  end
  sync_save(ctx)
  ctx:invalidate()
end

function on_draw(ctx, g)
  if first_frame then
    first_frame = false
    if ctx.budget and ctx.budget.extend then ctx.budget:extend() end
  end
  g:clear(PAPER)
  local W, H = g:size()
  local L = layout(ctx, W, H)
  local F = fonts(ctx)
  local s = ctx.state

  draw_header(ctx, g, L, F)

  local top = L.body_top
  for i = 1, N do
    draw_task(ctx, g, L, F, i, top)
    top = top + L.row_h
  end

  draw_stats(ctx, g, L, F, s)
  draw_key_hints(ctx, g, L, F)
end

local function row_at(L, x, y)
  if y < L.body_top or y >= L.body_top + N * L.row_h then return nil end
  if x < L.list_x or x >= L.list_x + L.list_w then return nil end
  local i = (y - L.body_top) // L.row_h + 1
  if i < 1 or i > N then return nil end
  return i
end

local function in_rect(r, x, y)
  return x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h
end

local function activate(ctx, slot)
  if slot == SLOT_LOCK then return toggle_lock(ctx) end
  if slot == SLOT_TURN then return toggle_orientation(ctx) end
  toggle(ctx, slot)
  return true
end

function on_input(ctx, ev)
  if ev.type == "key" then
    if ev.key == "back" then
      -- 最外层：短按的 up 返回 false，交给宿主退出
      if ev.phase == "up" then return false end
      return true
    end
    if ev.phase ~= "down" then return true end
    cursor = true
    sync_save(ctx)
    local handled = true
    if ev.key == "down" then
      sel = sel % SLOTS + 1
    elseif ev.key == "up" then
      sel = (sel - 2) % SLOTS + 1
    elseif ev.key == "ok" then
      activate(ctx, sel)
    else
      handled = false
    end
    if handled then ctx:invalidate() end
    return handled
  end

  if ev.type == "pointer" then
    if ev.phase ~= "up" then return true end
    cursor = false
    local L = layout(ctx, ctx.screen.width, ctx.screen.height)
    if ev.gesture == "tap" then
      if in_rect(L.turn_hit, ev.x, ev.y) then return toggle_orientation(ctx) end
      if in_rect(L.lock_hit, ev.x, ev.y) then return toggle_lock(ctx) end
      local i = row_at(L, ev.x, ev.y)
      if i then
        toggle(ctx, i)
        return true
      end
    end
  end
  return false
end

function on_leave(ctx)
  if timer then timer:cancel() timer = nil end
  sync_save(ctx)
end
