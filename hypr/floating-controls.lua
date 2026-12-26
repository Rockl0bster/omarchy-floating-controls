-- Omarchy Floating Controls: mouse controls to Omarchy's floating titlebars.
local titlebars = "/usr/lib/omarchy-hyprland-titlebars/titlebars.so"
local mode = "both"
local settings = io.open(os.getenv("HOME") .. "/.local/share/omarchy-floating-controls/settings.json", "r")
if settings then
  local saved = settings:read(1024) or ""
  settings:close()
  local value = saved:match('"mode"%s*:%s*"([a-z]+)"')
  if value == "workspace" or value == "halves" or value == "none" then mode = value end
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
local old_load = hl.plugin.load
hl.plugin.load = function(path, ...)
  local result = old_load(path, ...)
  if mode ~= "none" and path == titlebars and hl.plugin.hyprbars and not hl.plugin.hyprbars.__floating_controls then
    local bars = hl.plugin.hyprbars
    local add = bars.add_button
    bars.add_button = function(button)
      -- Native shapes in Omarchy 4.6 RC3 draw larger than text glyphs.
      local icon_size = button.shape and math.floor(button.size * 1.35 + 0.5) or button.size
      if button.icon == "□" and mode ~= "workspace" then
        local helper = os.getenv("HOME") .. "/.local/share/omarchy-floating-controls/bin/floating-controls-half"
        add({ bg_color = button.bg_color, fg_color = button.fg_color, size = icon_size, icon = "◧", action = "'" .. helper .. "' %WINDOW% right" })
        add(button)
        return add({ bg_color = button.bg_color, fg_color = button.fg_color, size = icon_size, icon = "◨", action = "'" .. helper .. "' %WINDOW% left" })
      end
      if button.icon == "−" and mode ~= "halves" then
        local helper = os.getenv("HOME") .. "/.local/share/omarchy-floating-controls/bin/floating-controls-workspace"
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
