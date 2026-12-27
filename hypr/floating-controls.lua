-- Omarchy Floating Controls: mouse controls and snapping hooks for Omarchy's floating titlebars.
local titlebars = "/usr/lib/omarchy-hyprland-titlebars/titlebars.so"
local runtime_dir = os.getenv("HOME") .. "/.local/share/omarchy-floating-controls"
local mode = "both"
local tile_button = "tile"
local drag_snap = false
local magnetic_snap = false
local settings = io.open(runtime_dir .. "/settings.json", "r")
if settings then
  local saved = settings:read(4096) or ""
  settings:close()
  local value = saved:match('"mode"%s*:%s*"([a-z]+)"')
  if value == "workspace" or value == "halves" or value == "none" then mode = value end
  local tile_val = saved:match('"tile_button"%s*:%s*"([a-z]+)"')
  if tile_val == "picker" or tile_val == "hide" then tile_button = tile_val end
  drag_snap = saved:match('"drag_snap"%s*:%s*true%s*[,}]') ~= nil
  magnetic_snap = saved:match('"magnetic_snap"%s*:%s*true%s*[,}]') ~= nil
  -- Omarchy reads these exclusions when it initializes floating-workspace titlebars
  -- (both o.self_framed_apps for no_bar=true and o.chromium_browsers for no_bar="csd").
  local function allow_chrome_titlebars(pattern)
    if type(pattern) ~= "string" then return pattern end
    local updated = pattern:gsub("%(google%-%)%?%[cC%]hrom%(e|ium%)|", "", 1)
    if updated == pattern then
      updated = pattern:gsub("|%(google%-%)%?%[cC%]hrom%(e|ium%)", "", 1)
    end
    if updated == pattern then
      updated = pattern:gsub("%(google%-%)%?%[cC%]hrom%(e|ium%)", "^$", 1)
    end
    return updated
  end
  if saved:match('"chrome_titlebar"%s*:%s*true%s*[,}]') and type(o) == "table" then
    o.self_framed_apps = allow_chrome_titlebars(o.self_framed_apps)
    o.chromium_browsers = allow_chrome_titlebars(o.chromium_browsers)
  end
end

if magnetic_snap and type(hl) == "table" and type(hl.config) == "function" then
  hl.config({ general = { snap = { enabled = true, monitor_gap = 24, window_gap = 16, respect_gaps = true } } })
end

local old_load = hl.plugin.load
hl.plugin.load = function(path, ...)
  local result = old_load(path, ...)
  if (mode ~= "none" or tile_button ~= "tile") and path == titlebars and hl.plugin.hyprbars and not hl.plugin.hyprbars.__floating_controls then
    local bars = hl.plugin.hyprbars
    local add = bars.add_button
    bars.add_button = function(button)
      -- Native shapes in Omarchy 4.6 RC3 draw larger than text glyphs.
      local icon_size = button.shape and math.floor(button.size * 1.35 + 0.5) or button.size
      if button.icon == "◫" or button.shape == "tile" then
        if tile_button == "hide" then
          return nil
        end
        if tile_button == "picker" then
          local copy = {}
          for k, v in pairs(button) do copy[k] = v end
          copy.action = "omarchy-shell floating-controls picker %WINDOW%"
          return add(copy)
        end
        return add(button)
      end
      if button.icon == "□" and mode ~= "none" and mode ~= "workspace" then
        local helper = runtime_dir .. "/bin/floating-controls-half"
        add({ bg_color = button.bg_color, fg_color = button.fg_color, size = icon_size, icon = "◧", action = "'" .. helper .. "' %WINDOW% right" })
        add(button)
        return add({ bg_color = button.bg_color, fg_color = button.fg_color, size = icon_size, icon = "◨", action = "'" .. helper .. "' %WINDOW% left" })
      end
      if button.icon == "−" and mode ~= "none" and mode ~= "halves" then
        local helper = runtime_dir .. "/bin/floating-controls-workspace"
        add(button)
        add({ bg_color = button.bg_color, fg_color = button.fg_color, size = icon_size, icon = "▶", action = "'" .. helper .. "' %WINDOW% next" })
        return add({ bg_color = button.bg_color, fg_color = button.fg_color, size = icon_size, icon = "◀", action = "'" .. helper .. "' %WINDOW% prev" })
      end
      return add(button)
    end
    bars.__floating_controls = true
  end
  return result
end

-- Load the compiled drag helper if present. If Hyprland updated and ABI changed,
-- pcall fails silently and Service.qml automatically rebuilds and loads it.
if drag_snap then
  local path_file = io.open(runtime_dir .. "/drag-active.path", "r")
  local drag_so = path_file and (path_file:read("*l") or "") or ""
  if path_file then path_file:close() end
  drag_so = drag_so:match("^%s*(.-)%s*$") or ""
  if drag_so ~= "" then
    local f = io.open(drag_so, "r")
    if f then
      f:close()
      pcall(old_load, drag_so)
    end
  end
end
