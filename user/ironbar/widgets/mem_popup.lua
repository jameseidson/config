local cfg = (os.getenv("XDG_CONFIG_HOME") or ((os.getenv("HOME") or "") .. "/.config")) .. "/ironbar/lib/?.lua"
if not package.path:find(cfg, 1, true) then package.path = cfg .. ";" .. package.path end

local UI = require("ui")
local S = require("sysmon")
local C = UI.C

local function draw(cr, w, h)
  w = w or 460
  h = h or 338
  local st = S.sample_mem()

  UI.draw_rect_card(cr, 0, 0, w, h, C.bg, C.border_outer)

  local pad, gap = 10, 8
  local cw = w - pad * 2

  -- 1. Top summary card
  local y1 = pad
  local h1 = UI.draw_popup_header(
    cr, pad, y1, cw, UI.ICONS.mem, "Memory Usage",
    string.format("%s / %s RAM · %s Swap", S.fmt_bytes(st.mem_used), S.fmt_bytes(st.mem_total), S.fmt_bytes(st.swap_used)),
    string.format("%.0f%%", st.mem_pct or 0), C.blue
  )

  -- 2. RAM & Swap graph card
  local y2, h2 = y1 + h1 + gap, 152
  UI.draw_pct_plot(cr, pad, y2, cw, h2, function(px, py, pw, ph)
    UI.draw_series(cr, st.ram_hist or {}, S.MAX_HIST, px, py, pw, ph, C.blue, 2.0, 0.16)
    UI.draw_series(cr, st.swap_hist or {}, S.MAX_HIST, px, py, pw, ph, C.purple, 2.0, 0.14)
  end)

  -- 3. RAM & Swap detail cards
  local y3 = y2 + h2 + gap
  local h3 = h - y3 - pad
  local half_w = math.floor((cw - gap) / 2)

  local items = {
    { title = "RAM",  col = C.blue,   used = st.mem_used,  total = st.mem_total,  pct = st.mem_pct,  x = pad },
    { title = "SWAP", col = C.purple, used = st.swap_used, total = st.swap_total, pct = st.swap_pct, x = pad + half_w + gap },
  }

  for _, it in ipairs(items) do
    local x = it.x
    UI.draw_rect_card(cr, x, y3, half_w, h3, C.card_bg, C.border_inner)

    UI.set_col(cr, it.col)
    cr:rectangle(x + 12, y3 + 12, 8, 8)
    cr:fill()
    UI.draw_text(cr, it.title, x + 26, y3 + 10, "Tamzen Bold 11", C.fg, "left")
    UI.draw_text(cr, string.format("%.1f%%", it.pct or 0), x + half_w - 12, y3 + 10, "Tamzen Bold 12", it.col, "right")

    UI.draw_progress_bar(cr, x + 12, y3 + 32, half_w - 24, 6, it.pct, it.col)

    UI.draw_text(cr, "Used", x + 12, y3 + 48, "Tamzen 10", C.muted, "left")
    UI.draw_text(cr, S.fmt_bytes(it.used), x + half_w - 12, y3 + 48, "Tamzen 10", C.fg, "right")

    UI.draw_text(cr, "Total", x + 12, y3 + 68, "Tamzen 10", C.muted, "left")
    UI.draw_text(cr, S.fmt_bytes(it.total), x + half_w - 12, y3 + 68, "Tamzen 10", C.gray, "right")
  end
end

return draw
