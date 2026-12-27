local cfg = (os.getenv("HOME") or "") .. "/.config/ironbar/lib/?.lua"
if not package.path:find(cfg, 1, true) then
  package.path = cfg .. ";" .. package.path
end

local UI = require("ui")
local S = require("sysmon")
local C = UI.C

local function draw(cr, w, h)
  w = w or 460
  h = h or 340
  local st = S.sample_cpu()

  UI.draw_rect_card(cr, 0, 0, w, h, C.bg, C.border_outer)

  local pad, gap = 10, 8
  local cw = w - pad * 2
  local n_cores = #st.cpu_cores

  -- 1. Top summary card
  local y1 = pad
  local h1 = UI.draw_popup_header(
    cr, pad, y1, cw, UI.ICONS.cpu, "CPU Usage",
    string.format("%d Cores · Load %s", n_cores, st.cpu_load or "0.00 0.00 0.00"),
    string.format("%.0f%%", st.cpu_total or 0), C.yellow
  )

  -- 2. Per-core graph card
  local y2, h2 = y1 + h1 + gap, 170
  UI.draw_pct_plot(cr, pad, y2, cw, h2, function(px, py, pw, ph)
    for i = 1, n_cores do
      local col = UI.CORE_COLORS[((i - 1) % #UI.CORE_COLORS) + 1]
      UI.draw_series(cr, st.cpu_hist[i] or {}, S.MAX_HIST, px, py, pw, ph, col, 1.6, 0)
    end
  end)

  -- 3. Per-core legend grid
  local y3 = y2 + h2 + gap
  local h3 = h - y3 - pad
  UI.draw_rect_card(cr, pad, y3, cw, h3, C.card_bg, C.border_inner)

  if n_cores > 0 then
    local cols = 4
    local cell_w = (cw - 24) / cols
    local row_step = 30

    for i = 1, n_cores do
      local col_i = (i - 1) % cols
      local row_i = math.floor((i - 1) / cols)
      local cx = pad + 12 + col_i * cell_w
      local cy = y3 + 10 + row_i * row_step
      local col = UI.CORE_COLORS[((i - 1) % #UI.CORE_COLORS) + 1]
      local val = st.cpu_cores[i] or 0

      UI.set_col(cr, col)
      cr:rectangle(cx, cy + 2, 8, 8)
      cr:fill()

      UI.draw_text(cr, string.format("CPU %d", i - 1), cx + 13, cy, "Tamzen 10", C.fg, "left")
      UI.draw_text(cr, string.format("%3.0f%%", val), cx + cell_w - 10, cy, "Tamzen 10", col, "right")
      UI.draw_progress_bar(cr, cx, cy + 17, cell_w - 10, 4, val, col, 1)
    end
  end
end

return draw
