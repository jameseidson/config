local cfg = (os.getenv("XDG_CONFIG_HOME") or ((os.getenv("HOME") or "") .. "/.config")) .. "/ironbar/lib/?.lua"
if not package.path:find(cfg, 1, true) then package.path = cfg .. ";" .. package.path end

local UI = require("ui")
local S = require("sysmon")
local C = UI.C

local function draw(cr, w, h)
  w = w or 360
  h = h or 218
  local st = S.sample_disk()

  UI.draw_rect_card(cr, 0, 0, w, h, C.bg, C.border_outer)

  local pad, gap = 10, 8
  local cw = w - pad * 2
  local used_pct = math.max(0, math.min(100, st.disk_pct or 0))
  local free_pct = 100 - used_pct

  -- 1. Top summary card
  local y1 = pad
  local h1 = UI.draw_popup_header(
    cr, pad, y1, cw, UI.ICONS.disk, "Disk Usage",
    string.format("%s Total", S.fmt_bytes(st.disk_total)),
    string.format("%.0f%%", used_pct), C.yellow
  )

  -- 2. Pie chart + Used/Free breakdown card
  local y2 = y1 + h1 + gap
  local h2 = h - y2 - pad
  UI.draw_rect_card(cr, pad, y2, cw, h2, C.card_bg, C.border_inner)

  local cx = pad + 76
  local cy = y2 + h2 / 2
  local r = 52
  local start_a = -math.pi / 2
  local used_a = start_a + (used_pct / 100) * 2 * math.pi

  -- Free slice
  UI.set_col(cr, C.blue_dim)
  cr:arc(cx, cy, r, 0, 2 * math.pi)
  cr:fill()

  -- Used slice
  if used_pct > 0 then
    UI.set_col(cr, C.yellow_dim)
    cr:move_to(cx, cy)
    cr:arc(cx, cy, r, start_a, used_a)
    cr:close_path()
    cr:fill()
  end

  -- Crisp divider & outer ring
  UI.set_col(cr, C.bg)
  cr:set_line_width(2)
  cr:arc(cx, cy, r, 0, 2 * math.pi)
  cr:stroke()
  if used_pct > 0 and used_pct < 100 then
    cr:move_to(cx, cy)
    cr:line_to(cx + math.cos(start_a) * r, cy + math.sin(start_a) * r)
    cr:move_to(cx, cy)
    cr:line_to(cx + math.cos(used_a) * r, cy + math.sin(used_a) * r)
    cr:stroke()
  end

  -- Used & Free legend beside the pie chart
  local lx = pad + 152
  local rows = {
    { label = "Used", swatch = C.yellow_dim, val_col = C.yellow, bytes = st.disk_used, pct = used_pct, y = y2 + 24 },
    { label = "Free", swatch = C.blue_dim,   val_col = C.blue,   bytes = st.disk_free, pct = free_pct, y = y2 + 70 },
  }
  for _, row in ipairs(rows) do
    UI.set_col(cr, row.swatch)
    cr:rectangle(lx, row.y + 2, 10, 10)
    cr:fill()
    UI.draw_text(cr, row.label, lx + 16, row.y, "Tamzen Bold 11", C.fg, "left")
    UI.draw_text(
      cr,
      string.format("%s (%.1f%%)", S.fmt_bytes(row.bytes), row.pct),
      lx + 16, row.y + 18, "Tamzen 10", row.val_col, "left"
    )
  end
end

return draw
