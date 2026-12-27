local lgi = require("lgi")
local Json = lgi.Json
local Pango = lgi.Pango
local PangoCairo = lgi.PangoCairo
local Rsvg = lgi.Rsvg

local M = {}

local function hex_rgb(hex)
  local r = math.floor(hex / 0x10000) % 0x100
  local g = math.floor(hex / 0x100) % 0x100
  local b = hex % 0x100
  return { r / 255, g / 255, b / 255 }
end

-- Gruvbox-dark-hard palette
M.C = {
  bg           = hex_rgb(0x1d2021),
  card_bg      = hex_rgb(0x282828),
  plot_bg      = hex_rgb(0x1d2021),
  border_outer = hex_rgb(0x504945),
  border_inner = hex_rgb(0x3c3836),
  grid         = hex_rgb(0x3c3836),
  fg           = hex_rgb(0xebdbb2),
  fg_dim       = hex_rgb(0xd5c4a1),
  gray         = hex_rgb(0xa89984),
  muted        = hex_rgb(0x928374),
  red          = hex_rgb(0xfb4934),
  red_dim      = hex_rgb(0xcc241d),
  orange       = hex_rgb(0xfe8019),
  yellow       = hex_rgb(0xfabd2f),
  yellow_dim   = hex_rgb(0xd79921),
  green        = hex_rgb(0xb8bb26),
  aqua         = hex_rgb(0x8ec07c),
  blue         = hex_rgb(0x83a598),
  blue_dim     = hex_rgb(0x458588),
  purple       = hex_rgb(0xd3869b),
  purple_dim   = hex_rgb(0xb16286),
}

-- 8 distinct bright gruvbox colors for per-core CPU lines (cycles if >8 cores)
M.CORE_COLORS = {
  M.C.red,
  M.C.orange,
  M.C.yellow,
  M.C.green,
  M.C.aqua,
  M.C.blue,
  M.C.purple,
  M.C.fg,
}

function M.core_color(i)
  return M.CORE_COLORS[((i - 1) % #M.CORE_COLORS) + 1]
end

local ICON_DIR = "/usr/share/icons/Gruvbox-Plus-Dark/devices/16"
M.ICONS = {
  cpu  = ICON_DIR .. "/cpu.svg",
  mem  = ICON_DIR .. "/memory.svg",
  disk = ICON_DIR .. "/drive-harddisk.svg",
}

local font_cache = {}
local svg_cache = {}

local function json_node_to_lua(node)
  if not node then return nil end
  local t = node:get_node_type()
  if t == "OBJECT" then
    local obj = {}
    local o = node:get_object()
    for _, k in ipairs(o:get_members()) do
      obj[k] = json_node_to_lua(o:get_member(k))
    end
    return obj
  elseif t == "ARRAY" then
    local arr = {}
    local a = node:get_array()
    for i = 0, a:get_length() - 1 do
      arr[i + 1] = json_node_to_lua(a:get_element(i))
    end
    return arr
  elseif t == "VALUE" then
    return node:get_value().value
  end
  return nil
end

function M.decode_json_file(path)
  local parser = Json.Parser.new()
  local ok = pcall(parser.load_from_file, parser, path)
  if not ok then return nil end
  return json_node_to_lua(parser:get_root())
end

function M.set_col(cr, c, a)
  cr:set_source_rgba(c[1], c[2], c[3], a or 1.0)
end

function M.get_font(desc_str)
  local f = font_cache[desc_str]
  if not f then
    f = Pango.FontDescription.from_string(desc_str)
    font_cache[desc_str] = f
  end
  return f
end

function M.draw_rect_card(cr, x, y, w, h, fill, border)
  M.set_col(cr, fill)
  cr:rectangle(x, y, w, h)
  cr:fill()
  if border then
    M.set_col(cr, border)
    cr:set_line_width(1)
    cr:rectangle(x + 0.5, y + 0.5, w - 1, h - 1)
    cr:stroke()
  end
end

function M.draw_text(cr, text, x, y, font_str, color, align, max_w)
  local layout = PangoCairo.create_layout(cr)
  layout:set_font_description(M.get_font(font_str))
  layout:set_text(tostring(text or ""), -1)
  if max_w then
    layout:set_width(max_w * Pango.SCALE)
    layout:set_ellipsize(Pango.EllipsizeMode.END)
  end
  local _, logical = layout:get_pixel_extents()
  local dx = x
  if align == "center" then
    dx = x - logical.width / 2
  elseif align == "right" then
    dx = x - logical.width
  end
  M.set_col(cr, color)
  cr:move_to(math.floor(dx + 0.5), math.floor(y + 0.5))
  PangoCairo.show_layout(cr, layout)
  return logical.width, logical.height
end

function M.draw_svg(cr, path, x, y, size)
  if not path then return end
  local handle = svg_cache[path]
  if handle == nil then
    local ok, h = pcall(Rsvg.Handle.new_from_file, path)
    handle = (ok and h) or false
    svg_cache[path] = handle
  end
  if not handle then return end
  cr:save()
  local rect = Rsvg.Rectangle({ x = x, y = y, width = size, height = size })
  pcall(function() handle:render_document(cr, rect) end)
  cr:restore()
end

function M.draw_progress_bar(cr, x, y, w, h, pct, col, min_w)
  M.set_col(cr, M.C.plot_bg)
  cr:rectangle(x, y, w, h)
  cr:fill()
  local clamped = math.max(0, math.min(100, pct or 0))
  local fw = math.floor(w * clamped / 100 + 0.5)
  if min_w then
    fw = math.max(min_w, fw)
  end
  if fw > 0 then
    M.set_col(cr, col)
    cr:rectangle(x, y, fw, h)
    cr:fill()
  end
end

-- Draw a polyline for a history array right-aligned to the plot box
function M.draw_series(cr, hist, max_pts, x, y, w, h, color, line_w, fill_alpha)
  local n = #hist
  if n == 0 then return end
  local count = math.min(n, max_pts)
  local start_i = n - count + 1
  local step = (max_pts > 1) and (w / (max_pts - 1)) or w

  local pts = {}
  for j = 0, count - 1 do
    local v = math.max(0, math.min(100, hist[start_i + j] or 0))
    local px = x + w - (count - 1 - j) * step
    local py = y + h - (v / 100) * h
    pts[#pts + 1] = { px, py }
  end

  if fill_alpha and fill_alpha > 0 and #pts >= 2 then
    cr:move_to(pts[1][1], y + h)
    for i = 1, #pts do
      cr:line_to(pts[i][1], pts[i][2])
    end
    cr:line_to(pts[#pts][1], y + h)
    cr:close_path()
    M.set_col(cr, color, fill_alpha)
    cr:fill()
  end

  M.set_col(cr, color)
  cr:set_line_width(line_w or 1.4)
  if #pts == 1 then
    cr:move_to(x, pts[1][2])
    cr:line_to(x + w, pts[1][2])
    cr:stroke()
  else
    cr:move_to(pts[1][1], pts[1][2])
    for i = 2, #pts do
      cr:line_to(pts[i][1], pts[i][2])
    end
    cr:stroke()
  end
end

-- Shared bar mini-graph widget (icon + % + clipped 30s sparkline box)
function M.draw_mini_graph(cr, w, h, icon_path, pct, render_series)
  M.draw_svg(cr, icon_path, 4, math.floor((h - 14) / 2), 14)

  local pct_str = string.format("%d%%", math.floor((pct or 0) + 0.5))
  local tw = M.draw_text(cr, pct_str, 21, math.floor((h - 14) / 2), "Tamzen 10", M.C.fg, "left")

  local gx = 21 + tw + 3
  local gy = 4
  local gw = math.max(16, (w - 4) - gx)
  local gh = h - 8
  M.draw_rect_card(cr, gx, gy, gw, gh, M.C.card_bg, M.C.border_inner)

  cr:save()
  cr:rectangle(gx + 1, gy + 1, gw - 2, gh - 2)
  cr:clip()
  render_series(gx + 1, gy + 1, gw - 2, gh - 2)
  cr:restore()
end

-- Shared popup header card (icon, title, subtitle, right-aligned big percentage)
function M.draw_popup_header(cr, pad, y, cw, icon_path, title, subtitle, value_str, value_col)
  local h = 62
  M.draw_rect_card(cr, pad, y, cw, h, M.C.card_bg, M.C.border_inner)
  M.draw_svg(cr, icon_path, pad + 14, y + 14, 18)
  M.draw_text(cr, title, pad + 38, y + 11, "Tamzen Bold 15", M.C.fg, "left")
  M.draw_text(cr, subtitle, pad + 14, y + 38, "Tamzen 10", M.C.muted, "left")
  M.draw_text(cr, value_str, pad + cw - 14, y + 18, "Tamzen Bold 16", value_col, "right")
  return h
end

-- Shared 0-100% time-series plot card with 60s axis
function M.draw_pct_plot(cr, pad, y, cw, card_h, render_series)
  M.draw_rect_card(cr, pad, y, cw, card_h, M.C.card_bg, M.C.border_inner)

  local px = pad + 40
  local py = y + 12
  local pw = cw - 52
  local ph = card_h - 38

  M.draw_rect_card(cr, px, py, pw, ph, M.C.plot_bg, M.C.border_inner)

  for _, pct in ipairs({ 0, 25, 50, 75, 100 }) do
    local gy = py + ph - (pct / 100) * ph
    if pct > 0 and pct < 100 then
      M.set_col(cr, M.C.grid, 0.7)
      cr:set_line_width(1)
      cr:move_to(px + 1, math.floor(gy) + 0.5)
      cr:line_to(px + pw - 1, math.floor(gy) + 0.5)
      cr:stroke()
    end
    M.draw_text(cr, string.format("%d%%", pct), px - 6, gy - 6, "Tamzen 9", M.C.muted, "right")
  end

  M.draw_text(cr, "-60s", px, py + ph + 5, "Tamzen 9", M.C.muted, "left")
  M.draw_text(cr, "-30s", px + pw / 2, py + ph + 5, "Tamzen 9", M.C.muted, "center")
  M.draw_text(cr, "now", px + pw, py + ph + 5, "Tamzen 9", M.C.muted, "right")

  cr:save()
  cr:rectangle(px + 1, py + 1, pw - 2, ph - 2)
  cr:clip()
  render_series(px + 1, py + 1, pw - 2, ph - 2)
  cr:restore()
end

-- Auto-hide .popup-launcher dropdown when neither the launcher nor popup is hovered.
local function setup_launcher_autohide()
  if _G.__ironbar_launcher_autohide then return end
  _G.__ironbar_launcher_autohide = true

  pcall(function()
    local ffi = require("ffi")
    local bit = require("bit")
    local GLib = lgi.GLib
    ffi.cdef([[
      typedef unsigned long GType;
      void *gtk_window_get_toplevels(void);
      unsigned int g_list_model_get_n_items(void *list);
      void *g_list_model_get_item(void *list, unsigned int position);
      void g_object_unref(void *obj);
      void *gtk_widget_get_first_child(void *widget);
      void *gtk_widget_get_next_sibling(void *widget);
      int gtk_widget_get_visible(void *widget);
      int gtk_widget_has_css_class(void *widget, const char *css_class);
      unsigned int gtk_widget_get_state_flags(void *widget);
      void gtk_popover_popdown(void *popover);
      GType gtk_popover_get_type(void);
      int g_type_check_instance_is_a(void *instance, GType iface_type);
    ]])
    local gtk = ffi.load("libgtk-4.so.1")
    local gobj = ffi.load("libgobject-2.0.so.0")
    local gio = ffi.load("libgio-2.0.so.0")
    local popover_type = gtk.gtk_popover_get_type()
    local STATE_PRELIGHT = 2
    local unhovered_ticks = {}

    local function find_visible_popover(w)
      local child = gtk.gtk_widget_get_first_child(w)
      while child ~= nil do
        if gobj.g_type_check_instance_is_a(child, popover_type) ~= 0 then
          if gtk.gtk_widget_get_visible(child) ~= 0 then return child end
        else
          local found = find_visible_popover(child)
          if found ~= nil then return found end
        end
        child = gtk.gtk_widget_get_next_sibling(child)
      end
      return nil
    end

    local function find_by_class(w, cls)
      if gtk.gtk_widget_has_css_class(w, cls) ~= 0 then return w end
      local child = gtk.gtk_widget_get_first_child(w)
      while child ~= nil do
        local found = find_by_class(child, cls)
        if found ~= nil then return found end
        child = gtk.gtk_widget_get_next_sibling(child)
      end
      return nil
    end

    local function is_hovered(w)
      return w ~= nil and bit.band(gtk.gtk_widget_get_state_flags(w), STATE_PRELIGHT) ~= 0
    end

    GLib.timeout_add(GLib.PRIORITY_DEFAULT, 100, function()
      local list = gtk.gtk_window_get_toplevels()
      if list == nil then return true end
      local active_keys = {}
      for i = 0, gio.g_list_model_get_n_items(list) - 1 do
        local win = gio.g_list_model_get_item(list, i)
        if win ~= nil then
          local key = tostring(win)
          active_keys[key] = true
          local pop = find_visible_popover(win)
          if pop ~= nil and find_by_class(pop, "popup-launcher") ~= nil then
            local launcher = find_by_class(win, "launcher")
            if is_hovered(pop) or is_hovered(launcher) then
              unhovered_ticks[key] = 0
            else
              unhovered_ticks[key] = (unhovered_ticks[key] or 0) + 1
              if unhovered_ticks[key] >= 2 then
                gtk.gtk_popover_popdown(pop)
                unhovered_ticks[key] = 0
              end
            end
          else
            unhovered_ticks[key] = nil
          end
          gobj.g_object_unref(win)
        end
      end
      for k in pairs(unhovered_ticks) do
        if not active_keys[k] then unhovered_ticks[k] = nil end
      end
      return true
    end)
  end)
end

setup_launcher_autohide()

return M
