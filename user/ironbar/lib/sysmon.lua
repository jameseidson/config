local lgi = require("lgi")
local GLib = lgi.GLib
local Gio = lgi.Gio

local M = {}

local MAX_HIST = 60
M.MAX_HIST = MAX_HIST

function M.fmt_bytes(bytes)
  bytes = bytes or 0
  local gib = 1024 * 1024 * 1024
  local mib = 1024 * 1024
  local tib = gib * 1024
  if bytes >= tib then
    return string.format("%.2f TiB", bytes / tib)
  elseif bytes >= gib then
    return string.format("%.1f GiB", bytes / gib)
  elseif bytes >= mib then
    return string.format("%.0f MiB", bytes / mib)
  else
    return string.format("%.0f KiB", bytes / 1024)
  end
end

-- ===========================================================================
-- Shared live state & rolling history (60 samples, 1 sample/sec)
-- ===========================================================================
local state = {
  last_cpu_us = 0,
  last_mem_us = 0,
  last_disk_us = 0,
  prev_cpu = {},
  cpu_total = 0,
  cpu_cores = {},       -- latest % per core (1-indexed)
  cpu_hist = {},        -- cpu_hist[core_idx] = { v1, v2, ... }
  cpu_load = "0.00 0.00 0.00",
  mem_total = 0,
  mem_used = 0,
  mem_free = 0,
  mem_pct = 0,
  swap_total = 0,
  swap_used = 0,
  swap_free = 0,
  swap_pct = 0,
  ram_hist = {},
  swap_hist = {},
  disk_total = 0,
  disk_used = 0,
  disk_free = 0,
  disk_pct = 0,
}

local root_file = Gio.File.new_for_path("/")

local function push_hist(tbl, val)
  tbl[#tbl + 1] = val
  if #tbl > MAX_HIST then
    table.remove(tbl, 1)
  end
end

local function now_us()
  return GLib.get_monotonic_time()
end

function M.sample_cpu()
  local t = now_us()
  if state.last_cpu_us > 0 and (t - state.last_cpu_us) < 850000 then
    return state
  end
  state.last_cpu_us = t

  local f = io.open("/proc/stat", "r")
  if f then
    for line in f:lines() do
      local key, u, n, s, idle, iow, irq, sirq, steal =
        line:match("^(cpu%d*)%s+(%d+)%s+(%d+)%s+(%d+)%s+(%d+)%s+(%d+)%s+(%d+)%s+(%d+)%s+(%d+)")
      if key then
        local idle_all = tonumber(idle) + tonumber(iow)
        local total = tonumber(u) + tonumber(n) + tonumber(s) + idle_all
          + tonumber(irq) + tonumber(sirq) + tonumber(steal)
        local prev = state.prev_cpu[key]
        local pct = 0
        if prev then
          local dt = total - prev.total
          local di = idle_all - prev.idle
          if dt > 0 then
            pct = math.max(0, math.min(100, ((dt - di) / dt) * 100))
          end
        end
        state.prev_cpu[key] = { total = total, idle = idle_all }

        if key == "cpu" then
          state.cpu_total = pct
        else
          local idx = tonumber(key:sub(4)) + 1
          state.cpu_cores[idx] = pct
          state.cpu_hist[idx] = state.cpu_hist[idx] or {}
          push_hist(state.cpu_hist[idx], pct)
        end
      elseif not line:match("^cpu") then
        break
      end
    end
    f:close()
  end

  local lf = io.open("/proc/loadavg", "r")
  if lf then
    local l1, l5, l15 = (lf:read("*l") or ""):match("^(%S+)%s+(%S+)%s+(%S+)")
    if l1 then
      state.cpu_load = l1 .. " " .. l5 .. " " .. l15
    end
    lf:close()
  end

  return state
end

function M.sample_mem()
  local t = now_us()
  if state.last_mem_us > 0 and (t - state.last_mem_us) < 850000 then
    return state
  end
  state.last_mem_us = t

  local vals = {}
  local found = 0
  local wanted = { MemTotal = true, MemAvailable = true, MemFree = true, SwapTotal = true, SwapFree = true }
  local f = io.open("/proc/meminfo", "r")
  if f then
    for line in f:lines() do
      local k, v = line:match("^([^:]+):%s+(%d+)")
      if k and wanted[k] then
        vals[k] = tonumber(v) * 1024
        found = found + 1
        if found >= 5 then break end
      end
    end
    f:close()
  end

  local mt = vals["MemTotal"] or 0
  local ma = vals["MemAvailable"] or vals["MemFree"] or 0
  local mu = math.max(0, mt - ma)
  local mp = (mt > 0) and (mu / mt * 100) or 0

  local st = vals["SwapTotal"] or 0
  local sf = vals["SwapFree"] or 0
  local su = math.max(0, st - sf)
  local sp = (st > 0) and (su / st * 100) or 0

  state.mem_total = mt
  state.mem_used = mu
  state.mem_free = ma
  state.mem_pct = mp
  state.swap_total = st
  state.swap_used = su
  state.swap_free = sf
  state.swap_pct = sp

  push_hist(state.ram_hist, mp)
  push_hist(state.swap_hist, sp)

  return state
end

function M.sample_disk()
  local t = now_us()
  if state.last_disk_us > 0 and (t - state.last_disk_us) < 4500000 then
    return state
  end
  state.last_disk_us = t

  local ok, info = pcall(
    root_file.query_filesystem_info,
    root_file,
    "filesystem::size,filesystem::free,filesystem::used"
  )
  if ok and info then
    local total = info:get_attribute_uint64("filesystem::size") or 0
    local used = info:get_attribute_uint64("filesystem::used") or 0
    local avail = info:get_attribute_uint64("filesystem::free") or 0
    local denom = used + avail
    if denom <= 0 then denom = total end
    state.disk_total = total
    state.disk_used = used
    state.disk_free = avail
    state.disk_pct = (denom > 0) and (used / denom * 100) or 0
  end

  return state
end

return M
