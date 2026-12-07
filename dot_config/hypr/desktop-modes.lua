local paths = require("default.hypr.paths")
local primary, secondary = "DP-1", "HDMI-A-1"
local series = "name:series"
local script = "bash " .. o.shell_quote(paths.config_home .. "/hypr/desktop-modes.sh")
local state_dir = paths.state_home .. "/omarchy"
local layouts = {
  ["tile-tile"] = { "dwindle", "dwindle" },
  ["tile-scroll"] = { "dwindle", "scrolling" },
  ["scroll-tile"] = { "scrolling", "dwindle" },
  ["scroll-scroll"] = { "scrolling", "scrolling" },
  ["tile-float"] = { "dwindle", "floating" },
}

local function read_line(path)
  local file = io.open(path, "r")
  if not file then return nil end
  local line = file:read("*l")
  file:close()
  return line
end

local workspace_mode, layout_mode = (read_line(state_dir .. "/desktop-modes") or ""):match("^(%S+) (%S+)$")
local M = { workspace = workspace_mode or "original" }
local legacy_series = read_line(state_dir .. "/toggles/hypr/series-workspaces.lua") ~= nil
local mode = M.workspace
if mode == "original" then mode = legacy_series and "series" or "split" end
local paired = mode == "linked" or mode == "independent"
local layout = layouts[layout_mode]
local previous_secondary = tonumber(read_line(state_dir .. "/toggles/hypr/series-previous-secondary"))
local changing_views = false
local floated_tag = "elias-display-mode-floated"

local function both_connected()
  return hl.get_monitor(primary) ~= nil and hl.get_monitor(secondary) ~= nil
end

local function monitor_for(id)
  if mode == "global" or not id or id < 1 or id > 10 then return nil end
  return (mode == "series" or id % 2 == 1) and primary or secondary
end

local function show(monitor_name, selector)
  local monitor = hl.get_monitor(monitor_name)
  if not monitor then return end
  local workspace = hl.get_workspace(selector)
  if workspace and workspace.monitor and workspace.monitor.name ~= monitor_name then
    hl.dispatch(hl.dsp.workspace.move({ workspace = selector, monitor = monitor_name }))
    workspace = hl.get_workspace(selector)
  end
  if workspace then
    if monitor.active_workspace ~= workspace then monitor:set_workspace(workspace) end
  else
    if not monitor.focused then hl.dispatch(hl.dsp.focus({ monitor = monitor_name })) end
    hl.dispatch(hl.dsp.focus({ workspace = selector }))
  end
end

local function restore_focus(monitor_name)
  local monitor = monitor_name and hl.get_monitor(monitor_name)
  if monitor and not monitor.focused then hl.dispatch(hl.dsp.focus({ monitor = monitor_name })) end
end

local function linked_slot(slot, origin)
  if changing_views then return end
  changing_views = true
  show(primary, tostring(slot * 2 - 1))
  show(secondary, tostring(slot * 2))
  restore_focus(origin)
  changing_views = false
end

local function layout_on(monitor)
  if not layout or not monitor then return nil end
  if monitor.name == primary then return layout[1] end
  if monitor.name == secondary then return layout[2] end
end

local function arrange_layouts()
  if layout then
    for _, workspace in ipairs(hl.get_workspaces()) do
      if not workspace.special then
        local desired = layout_on(workspace.monitor)
        if desired == "floating" then desired = "dwindle" end
        if desired and workspace.tiled_layout ~= desired then
          local id = workspace.id
          local selector = id and id > 0 and tostring(id) or "name:" .. workspace.name
          hl.workspace_rule({ workspace = selector, layout = desired })
        end
      end
    end
  end

  local claimed = {}
  for _, window in ipairs(hl.get_windows({ tag = floated_tag })) do
    claimed[window.address] = true
  end
  local to_float = {}
  local windows = layout and hl.get_windows() or hl.get_windows({ tag = floated_tag })
  for _, window in ipairs(windows) do
    local workspace = window.workspace
    local floating = workspace and not workspace.special and layout_on(workspace.monitor) == "floating"
    if floating and not window.floating and (window.fullscreen or 0) == 0 then
      hl.dispatch(hl.dsp.window.tag({ window = window, tag = "+" .. floated_tag }))
      to_float[#to_float + 1] = window
    elseif not floating and claimed[window.address] and not window.pinned and (window.fullscreen or 0) == 0 then
      hl.dispatch(hl.dsp.window.tag({ window = window, tag = "-" .. floated_tag }))
      if window.floating then hl.dispatch(hl.dsp.window.float({ window = window, action = "off" })) end
    end
  end
  -- Mark every member before floating a group, which floats all members at once.
  for _, window in ipairs(to_float) do
    hl.dispatch(hl.dsp.window.float({ window = window, action = "on" }))
  end
end

local layout_pending = false
local function schedule_layouts()
  if layout_pending then return end
  layout_pending = true
  hl.timer(function()
    layout_pending = false
    arrange_layouts()
  end, { type = "oneshot", timeout = 1 })
end

function M.reconcile()
  if both_connected() and mode ~= "global" then
    local focused = hl.get_active_monitor()
    local main = hl.get_monitor(primary).active_workspace
    local side = hl.get_monitor(secondary).active_workspace
    local main_id = main and main.id
    local side_id = side and side.id
    local keep_main = monitor_for(main_id) == primary and main_id or 1
    local keep_side = monitor_for(side_id) == secondary and side_id
      or (monitor_for(previous_secondary or 0) == secondary and previous_secondary or 2)

    changing_views = true
    -- Put the secondary on an appropriate workspace before moving numbered workspaces.
    if mode == "series" then show(secondary, series) end
    for _, workspace in ipairs(hl.get_workspaces()) do
      local target = monitor_for(workspace.id)
      if target and workspace.monitor and workspace.monitor.name ~= target then
        hl.dispatch(hl.dsp.workspace.move({ workspace = tostring(workspace.id), monitor = target }))
      end
    end
    if mode == "linked" then
      local id = focused and focused.name == secondary and monitor_for(side_id) == secondary and side_id
        or (main_id and main_id >= 1 and main_id <= 10 and main_id or keep_main)
      local slot = math.ceil(id / 2)
      keep_main, keep_side = slot * 2 - 1, slot * 2
    end
    show(primary, tostring(keep_main))
    if mode ~= "series" then show(secondary, tostring(keep_side)) end
    restore_focus(focused and focused.name)
    changing_views = false
  end
  schedule_layouts()
  return "ok"
end

function M.focus(slot, monitor_name)
  local monitor = monitor_name and hl.get_monitor(monitor_name) or hl.get_active_monitor()
  local origin = monitor and monitor.name
  if paired and both_connected() then
    if slot > 5 then return end
    if mode == "linked" then
      linked_slot(slot, origin)
    else
      show(origin or primary, tostring(slot * 2 - (origin == secondary and 0 or 1)))
      restore_focus(origin)
    end
  else
    if monitor_name and mode == "global" and monitor and not monitor.focused then
      hl.dispatch(hl.dsp.focus({ monitor = monitor_name }))
    end
    hl.dispatch(hl.dsp.focus({ workspace = tostring(slot) }))
  end
end

local function move_window(slot, follow)
  local monitor, window = hl.get_active_monitor(), hl.get_active_window()
  if not monitor or not window then return end
  local id = slot
  if paired and both_connected() then
    if slot > 5 then return end
    id = slot * 2 - (monitor.name == secondary and 0 or 1)
  end
  hl.dispatch(hl.dsp.window.move({ workspace = tostring(id), window = window, follow = follow and mode ~= "linked" }))
  if follow and mode == "linked" then M.focus(slot, monitor.name) end
end

local function step(delta)
  local monitor = mode == "series" and hl.get_monitor(primary) or hl.get_active_monitor()
  if not monitor then return end
  local workspace = monitor.active_workspace
  local id = workspace and workspace.id or 0
  local count = paired and both_connected() and 5 or 10
  local slot = count == 5 and math.ceil(id / 2) or id
  if slot < 1 or slot > count then slot = delta > 0 and 0 or 1 end
  M.focus((slot - 1 + delta) % count + 1, monitor.name)
end

function M.load_toggles()
  if M.workspace == "original" then
    require("default.hypr.toggles")
    return
  end
  -- The stock loader discovers the legacy Series state by filename. Keep that
  -- state on disk for Restore, but bypass its rules while a trial is selected.
  local saved_loader = package.preload["series-workspaces"]
  package.preload["series-workspaces"] = function() return true end
  local ok, err = pcall(require, "default.hypr.toggles")
  package.preload["series-workspaces"] = saved_loader
  package.loaded["series-workspaces"] = nil
  if not ok then error(err) end
end

function M.setup()
  if M.workspace ~= "original" then
    for id = 1, 10 do
      local monitor = monitor_for(id)
      if monitor then hl.workspace_rule({ workspace = tostring(id), monitor = monitor }) end
    end
    hl.workspace_rule({ workspace = series, monitor = secondary, default = mode == "series", persistent = mode == "series" })
    o.rebind("SUPER + SHIFT + S", "Toggle Series / Odd–even", script .. " toggle")
    hl.on("hyprland.start", M.reconcile)
    hl.on("monitor.added", function()
      hl.timer(M.reconcile, { type = "oneshot", timeout = 1 })
    end)
  end

  if paired or (M.workspace == "series") then
    for slot = 1, 10 do
      local key = "code:" .. tostring(slot + 9)
      o.rebind("SUPER + " .. key, "Switch to workspace " .. slot, function() M.focus(slot) end)
      o.rebind("SUPER + SHIFT + " .. key, "Move window to workspace " .. slot, function() move_window(slot, true) end)
      o.rebind("SUPER + SHIFT + ALT + " .. key, "Move window silently to workspace " .. slot, function() move_window(slot, false) end)
    end
    o.rebind("SUPER + TAB", "Next desktop workspace", function() step(1) end)
    o.rebind("SUPER + SHIFT + TAB", "Previous desktop workspace", function() step(-1) end)
    o.rebind("SUPER + mouse_down", "Next desktop workspace", function() step(1) end)
    o.rebind("SUPER + mouse_up", "Previous desktop workspace", function() step(-1) end)
  end

  if mode == "linked" then
    -- Also catch workspace changes made by other Hyprland controls.
    hl.on("workspace.active", function(workspace)
      if changing_views or not both_connected() or not workspace or not monitor_for(workspace.id) then return end
      local id = workspace.id
      hl.timer(function()
        local focused = hl.get_active_monitor()
        linked_slot(math.ceil(id / 2), focused and focused.name)
      end, { type = "oneshot", timeout = 1 })
    end)
  end

  if layout then
    for key, direction in pairs({ LEFT = "l", RIGHT = "r" }) do
      o.rebind("SUPER + " .. key, "Focus window or scrolling column", function()
        local monitor = hl.get_active_monitor()
        if layout_on(monitor) == "scrolling" and not monitor.active_special_workspace then
          hl.dispatch(hl.dsp.layout("focus " .. direction))
        else
          hl.dispatch(hl.dsp.focus({ direction = direction }))
        end
      end)
      if layout[2] == "scrolling" then
        o.rebind("SUPER + ALT + " .. key, "Scroll secondary monitor", function()
          local origin, side = hl.get_active_monitor(), hl.get_monitor(secondary)
          if not side or side.active_special_workspace then return end
          if not side.focused then hl.dispatch(hl.dsp.focus({ monitor = secondary })) end
          hl.dispatch(hl.dsp.layout("focus " .. direction))
          if origin and origin.name ~= secondary then hl.dispatch(hl.dsp.focus({ monitor = origin.name })) end
        end)
      end
    end
  end

  for _, event in ipairs({ "config.reloaded", "hyprland.start", "workspace.created", "workspace.move_to_monitor",
    "window.open", "window.move_to_workspace", "window.fullscreen" }) do
    hl.on(event, function()
      if layout or #hl.get_windows({ tag = floated_tag }) > 0 then schedule_layouts() end
    end)
  end
end

elias_desktop_modes = M
return M
