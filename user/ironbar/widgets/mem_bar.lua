local cfg = (os.getenv("XDG_CONFIG_HOME") or ((os.getenv("HOME") or "") .. "/.config")) .. "/ironbar/lib/?.lua"
if not package.path:find(cfg, 1, true) then package.path = cfg .. ";" .. package.path end

local UI = require("ui")
local S = require("sysmon")
local C = UI.C

local function draw(cr, w, h)
  w = w or 104
  h = h or 28
  local st = S.sample_mem()

  UI.draw_mini_graph(cr, w, h, UI.ICONS.mem, st.mem_pct, function(x, y, gw, gh)
    UI.draw_series(cr, st.ram_hist or {}, 30, x, y, gw, gh, C.blue, 1.2, 0.2)
    UI.draw_series(cr, st.swap_hist or {}, 30, x, y, gw, gh, C.purple, 1.2, 0.15)
  end)
end

return draw
