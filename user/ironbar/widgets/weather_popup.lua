local cfg = (os.getenv("HOME") or "") .. "/.config/ironbar/lib/?.lua"
if not package.path:find(cfg, 1, true) then
  package.path = cfg .. ";" .. package.path
end

local lgi = require("lgi")
local cairo = lgi.cairo
local Gio = lgi.Gio

local UI = require("ui")
local C = UI.C

-- Minimal JSON decoder for LuaJIT (no external rock dependencies)
local json = {}
do
  local function skip_ws(s, i)
    local _, j = s:find("^[ \t\r\n]*", i)
    return (j or i - 1) + 1
  end

  local parse_val

  local function parse_str(s, i)
    i = i + 1
    local out = {}
    while i <= #s do
      local c = s:sub(i, i)
      if c == '"' then
        return table.concat(out), i + 1
      elseif c == "\\" then
        local n = s:sub(i + 1, i + 1)
        if n == '"' or n == "\\" or n == "/" then
          out[#out + 1] = n; i = i + 2
        elseif n == "n" then out[#out + 1] = "\n"; i = i + 2
        elseif n == "r" then out[#out + 1] = "\r"; i = i + 2
        elseif n == "t" then out[#out + 1] = "\t"; i = i + 2
        elseif n == "u" then
          local cp = tonumber(s:sub(i + 2, i + 5), 16) or 0x3f
          if cp < 0x80 then
            out[#out + 1] = string.char(cp)
          elseif cp < 0x800 then
            out[#out + 1] = string.char(0xc0 + math.floor(cp / 64), 0x80 + (cp % 64))
          else
            out[#out + 1] = string.char(
              0xe0 + math.floor(cp / 4096),
              0x80 + (math.floor(cp / 64) % 64),
              0x80 + (cp % 64)
            )
          end
          i = i + 6
        else
          out[#out + 1] = n; i = i + 2
        end
      else
        out[#out + 1] = c; i = i + 1
      end
    end
    return table.concat(out), i
  end

  local function parse_num(s, i)
    local _, j = s:find("^-?%d+%.?%d*[eE]?[+-]?%d*", i)
    return tonumber(s:sub(i, j)), j + 1
  end

  local function parse_arr(s, i)
    i = skip_ws(s, i + 1)
    local arr = {}
    if s:sub(i, i) == "]" then return arr, i + 1 end
    while i <= #s do
      local v
      v, i = parse_val(s, i)
      arr[#arr + 1] = v
      i = skip_ws(s, i)
      if s:sub(i, i) == "]" then return arr, i + 1 end
      i = skip_ws(s, i + 1)
    end
    return arr, i
  end

  local function parse_obj(s, i)
    i = skip_ws(s, i + 1)
    local obj = {}
    if s:sub(i, i) == "}" then return obj, i + 1 end
    while i <= #s do
      local k, v
      k, i = parse_str(s, i)
      i = skip_ws(s, i)
      i = skip_ws(s, i + 1) -- skip ':'
      v, i = parse_val(s, i)
      obj[k] = v
      i = skip_ws(s, i)
      if s:sub(i, i) == "}" then return obj, i + 1 end
      i = skip_ws(s, i + 1)
    end
    return obj, i
  end

  parse_val = function(s, i)
    i = skip_ws(s, i)
    local c = s:sub(i, i)
    if c == '"' then return parse_str(s, i)
    elseif c == "{" then return parse_obj(s, i)
    elseif c == "[" then return parse_arr(s, i)
    elseif s:sub(i, i + 3) == "true" then return true, i + 4
    elseif s:sub(i, i + 4) == "false" then return false, i + 5
    elseif s:sub(i, i + 3) == "null" then return nil, i + 4
    else return parse_num(s, i)
    end
  end

  function json.decode(s)
    if not s or #s == 0 then return nil end
    local ok, res = pcall(parse_val, s, 1)
    return ok and res or nil
  end
end

-- Cache weather.json in memory and only re-parse when its mtime changes
local cache_path = (os.getenv("XDG_CACHE_HOME") or (os.getenv("HOME") .. "/.cache")) .. "/ironbar/weather.json"
local cache_file = Gio.File.new_for_path(cache_path)
local cached_data = nil
local cached_mtime = nil

local function load_data()
  local ok, info = pcall(cache_file.query_info, cache_file, "time::modified", Gio.FileQueryInfoFlags.NONE)
  local mtime = (ok and info) and info:get_attribute_uint64("time::modified") or nil
  if cached_data and mtime and mtime == cached_mtime then
    return cached_data
  end
  local f = io.open(cache_path, "r")
  if not f then return cached_data end
  local raw = f:read("*a")
  f:close()
  local parsed = json.decode(raw)
  if parsed then
    cached_data = parsed
    cached_mtime = mtime
  end
  return cached_data
end

-- Crisp geometric micro-icons for top summary stats
local function draw_thermometer(cr, x, y, color)
  UI.set_col(cr, color)
  cr:set_line_width(1.4)
  cr:rectangle(x + 4, y + 1, 4, 8)
  cr:stroke()
  cr:arc(x + 6, y + 11, 2.8, 0, 2 * math.pi)
  cr:fill()
  cr:move_to(x + 6, y + 4)
  cr:line_to(x + 6, y + 10)
  cr:stroke()
end

local function draw_wind_arrow(cr, x, y, deg, color)
  cr:save()
  cr:translate(x + 6, y + 6)
  cr:rotate(math.rad((deg or 0) + 180))
  UI.set_col(cr, color)
  cr:set_line_width(1.5)
  cr:move_to(0, 4.5)
  cr:line_to(0, -4.5)
  cr:stroke()
  cr:move_to(-3, -1.5)
  cr:line_to(0, -4.8)
  cr:line_to(3, -1.5)
  cr:stroke()
  cr:restore()
end

local function draw_droplet(cr, x, y, color)
  UI.set_col(cr, color)
  cr:set_line_width(1.3)
  cr:move_to(x + 6, y + 1.5)
  cr:line_to(x + 9.5, y + 8)
  cr:arc(x + 6, y + 8.5, 3.5, 0, math.pi)
  cr:close_path()
  cr:stroke()
end

local function draw_sun_horizon(cr, x, y, up, color)
  UI.set_col(cr, color)
  cr:set_line_width(1.3)
  cr:move_to(x + 1, y + 10.5)
  cr:line_to(x + 11, y + 10.5)
  cr:stroke()
  cr:arc(x + 6, y + 10.5, 3.5, math.pi, 2 * math.pi)
  cr:stroke()
  cr:move_to(x + 6, y + 1.5)
  cr:line_to(x + 6, y + 5.5)
  cr:stroke()
  if up then
    cr:move_to(x + 4, y + 3.5)
    cr:line_to(x + 6, y + 1.3)
    cr:line_to(x + 8, y + 3.5)
  else
    cr:move_to(x + 4, y + 3.5)
    cr:line_to(x + 6, y + 5.7)
    cr:line_to(x + 8, y + 3.5)
  end
  cr:stroke()
end

local function lerp_color(c1, c2, t)
  return {
    c1[1] + (c2[1] - c1[1]) * t,
    c1[2] + (c2[2] - c1[2]) * t,
    c1[3] + (c2[3] - c1[3]) * t,
  }
end

local function draw(cr, w, h)
  w = w or 500
  h = h or 516

  UI.draw_rect_card(cr, 0, 0, w, h, C.bg, C.border_outer)

  local data = load_data()
  if not data or not data.current then
    UI.draw_text(cr, "Loading weather data...", w / 2, h / 2 - 8, "Tamzen 12", C.gray, "center")
    return
  end

  local pad, gap = 10, 8
  local cw = w - pad * 2
  local cur = data.current
  local hourly = data.hourly or {}
  local daily = data.daily or {}

  -- 1. Top summary card
  local y1, h1 = pad, 88
  UI.draw_rect_card(cr, pad, y1, cw, h1, C.card_bg, C.border_inner)

  UI.draw_text(cr, cur.condition, pad + 14, y1 + 10, "Tamzen Bold 15", C.fg, "left")
  draw_thermometer(cr, pad + 14, y1 + 38, C.fg_dim)
  UI.draw_text(cr, string.format("Feels %d°", cur.feels_like or cur.temp), pad + 32, y1 + 38, "Tamzen 11", C.fg_dim, "left")
  UI.draw_text(cr, cur.tagline or "", pad + 14, y1 + 62, "Tamzen 10", C.muted, "left")

  local col1, col2 = w - 188, w - 96

  draw_thermometer(cr, col1, y1 + 13, C.blue)
  UI.draw_text(cr, string.format("%d°", cur.low or 0), col1 + 18, y1 + 12, "Tamzen Bold 12", C.blue, "left")
  draw_thermometer(cr, col2, y1 + 13, C.yellow)
  UI.draw_text(cr, string.format("%d°", cur.high or 0), col2 + 18, y1 + 12, "Tamzen Bold 12", C.yellow, "left")

  draw_wind_arrow(cr, col1, y1 + 39, cur.wind_deg, C.green)
  UI.draw_text(cr, string.format("%d mph", cur.wind_speed or 0), col1 + 18, y1 + 39, "Tamzen 10", C.green, "left")
  draw_droplet(cr, col2, y1 + 39, C.gray)
  UI.draw_text(cr, string.format("%d%%", cur.humidity or 0), col2 + 18, y1 + 39, "Tamzen 10", C.gray, "left")

  draw_sun_horizon(cr, col1, y1 + 61, true, C.yellow_dim)
  UI.draw_text(cr, cur.sunrise or "--:--", col1 + 18, y1 + 61, "Tamzen 10", C.gray, "left")
  draw_sun_horizon(cr, col2, y1 + 61, false, C.red_dim)
  UI.draw_text(cr, cur.sunset or "--:--", col2 + 18, y1 + 61, "Tamzen 10", C.gray, "left")

  -- 2. Hourly precipitation bar chart card
  local y2, h2 = y1 + h1 + gap, 110
  UI.draw_rect_card(cr, pad, y2, cw, h2, C.card_bg, C.border_inner)
  UI.draw_text(cr, data.precip_summary or "", pad + 12, y2 + 8, "Tamzen 10", C.gray, "left")

  local n_hours = math.min(#hourly, 8)
  if n_hours > 0 then
    local inner_x = pad + 14
    local step = (cw - 28) / n_hours
    local bar_w, bar_max_h, bar_base_y = 22, 30, y2 + 69

    for i = 1, n_hours do
      local hr = hourly[i]
      local cx = inner_x + (i - 0.5) * step
      local prob = hr.precip_prob or 0
      local bh = math.max(2, math.floor((prob / 100) * bar_max_h + 0.5))
      local by = bar_base_y - bh

      UI.draw_text(cr, string.format("%d%%", prob), cx, by - 16, "Tamzen 10", C.fg, "center")
      UI.set_col(cr, prob >= 20 and C.blue or C.blue_dim)
      cr:rectangle(math.floor(cx - bar_w / 2 + 0.5), by, bar_w, bh)
      cr:fill()

      UI.draw_text(cr, hr.time or "", cx, bar_base_y + 4, "Tamzen 10", C.gray, "center")
      UI.draw_text(cr, string.format('%.2f"', hr.precip or 0), cx, bar_base_y + 20, "Tamzen 10", C.muted, "center")
    end
  end

  -- 3. Hourly temperature curve card
  local y3, h3 = y2 + h2 + gap, 152
  UI.draw_rect_card(cr, pad, y3, cw, h3, C.card_bg, C.border_inner)
  UI.draw_text(cr, data.temp_summary or "", pad + 12, y3 + 8, "Tamzen 10", C.gray, "left")

  if n_hours > 0 then
    local inner_x = pad + 14
    local step = (cw - 28) / n_hours
    local min_t, max_t = math.huge, -math.huge
    for i = 1, n_hours do
      local t = hourly[i].temp or 0
      if t < min_t then min_t = t end
      if t > max_t then max_t = t end
    end
    local span = math.max(max_t - min_t, 4)

    local chart_top, chart_bot, fill_bot = y3 + 48, y3 + 86, y3 + 96
    local pts = {}
    for i = 1, n_hours do
      local hr = hourly[i]
      local cx = inner_x + (i - 0.5) * step
      local norm = ((hr.temp or min_t) - min_t) / span
      pts[i] = {
        x = cx,
        y = chart_bot - norm * (chart_bot - chart_top),
        temp = hr.temp or 0,
        icon_path = hr.icon_path,
        time = hr.time,
      }
    end

    if n_hours >= 2 then
      cr:move_to(pts[1].x, fill_bot)
      for i = 1, n_hours do cr:line_to(pts[i].x, pts[i].y) end
      cr:line_to(pts[n_hours].x, fill_bot)
      cr:close_path()
      UI.set_col(cr, C.blue, 0.14)
      cr:fill()

      local pat = cairo.Pattern.create_linear(pts[1].x, 0, pts[n_hours].x, 0)
      pat:add_color_stop_rgb(0.0, C.yellow[1], C.yellow[2], C.yellow[3])
      pat:add_color_stop_rgb(0.45, C.green[1], C.green[2], C.green[3])
      pat:add_color_stop_rgb(1.0, C.aqua[1], C.aqua[2], C.aqua[3])
      cr:set_source(pat)
      cr:set_line_width(2.4)
      cr:move_to(pts[1].x, pts[1].y)
      for i = 2, n_hours do cr:line_to(pts[i].x, pts[i].y) end
      cr:stroke()
    end

    for i = 1, n_hours do
      local p = pts[i]
      local t_ratio = (n_hours > 1) and ((i - 1) / (n_hours - 1)) or 0
      local dot_col = (t_ratio < 0.5)
        and lerp_color(C.yellow, C.green, t_ratio * 2)
        or lerp_color(C.green, C.aqua, (t_ratio - 0.5) * 2)

      UI.draw_text(cr, string.format("%d°", p.temp), p.x, p.y - 18, "Tamzen 10", C.fg, "center")

      UI.set_col(cr, C.bg)
      cr:arc(p.x, p.y, 4.5, 0, 2 * math.pi)
      cr:fill()
      UI.set_col(cr, dot_col)
      cr:arc(p.x, p.y, 3.0, 0, 2 * math.pi)
      cr:fill()

      UI.draw_svg(cr, p.icon_path, p.x - 10, y3 + 102, 20)
      UI.draw_text(cr, p.time or "", p.x, y3 + 128, "Tamzen 10", C.gray, "center")
    end
  end

  -- 4. 4-day forecast cards row
  local y4, h4 = y3 + h3 + gap, 122
  local n_days = math.min(#daily, 4)
  if n_days > 0 then
    local card_w = math.floor((cw - gap * (n_days - 1)) / n_days)
    for i = 1, n_days do
      local d = daily[i]
      local dx = pad + (i - 1) * (card_w + gap)
      local cx = dx + card_w / 2

      UI.draw_rect_card(cr, dx, y4, card_w, h4, C.card_bg, C.border_inner)
      UI.draw_text(cr, d.day or "", cx, y4 + 8, "Tamzen Bold 11", C.gray, "center")

      UI.draw_svg(cr, d.icon_path, dx + 14, y4 + 28, 28)
      UI.draw_text(cr, string.format("%d", d.high or 0), dx + card_w - 14, y4 + 26, "Tamzen Bold 14", C.green, "right")
      UI.draw_text(cr, string.format("%d°", d.low or 0), dx + card_w - 14, y4 + 46, "Tamzen 10", C.blue, "right")

      UI.draw_text(cr, d.condition or "", cx, y4 + 68, "Tamzen 10", C.fg, "center", card_w - 10)
      UI.draw_text(cr, string.format("%d%%", d.precip_prob or 0), cx, y4 + 86, "Tamzen 10", C.blue, "center")
      UI.draw_text(cr, d.bottom_text or "", cx, y4 + 102, "Tamzen 10", C.muted, "center", card_w - 8)
    end
  end
end

return draw
