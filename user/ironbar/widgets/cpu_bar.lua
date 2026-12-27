local cfg = (os.getenv("HOME") or "") .. "/.config/ironbar/lib/?.lua"
if not package.path:find(cfg, 1, true) then
  package.path = cfg .. ";" .. package.path
end

local UI = require("ui")
local S = require("sysmon")

local function draw(cr, w, h)
  w = w or 104
  h = h or 28
  local st = S.sample_cpu()

  UI.draw_mini_graph(cr, w, h, UI.ICONS.cpu, st.cpu_total, function(x, y, gw, gh)
    for i = 1, #st.cpu_cores do
      local col = UI.CORE_COLORS[((i - 1) % #UI.CORE_COLORS) + 1]
      UI.draw_series(cr, st.cpu_hist[i] or {}, 30, x, y, gw, gh, col, 1.0, 0)
    end
  end)
end

return draw
