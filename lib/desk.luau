--!nonstrict
-- Workspaces and windows from Umbriel, niri or Hyprland, in one shape.
local K = require("./kit.luau")
local M = { workspaces = {}, windows = {}, outputs = {}, name = noctalia.compositor.name() }

local function num(v)
    return tonumber(v) or v
end

-- Monitor position and size in logical pixels, by name.
local function hyprOutputs(list)
    M.outputs = {}
    for _, o in ipairs(list) do
        local w, h = o.width / o.scale, o.height / o.scale
        if (o.transform or 0) % 2 == 1 then
            w, h = h, w
        end
        M.outputs[o.name] = { x = o.x, y = o.y, w = w, h = h, id = o.id }
    end
end

local function hypr(done)
    K.run(
        "hyprctl -j workspaces; echo ---; hyprctl -j clients; echo ---; hyprctl -j activeworkspace; echo ---; hyprctl -j activewindow; echo ---; hyprctl -j monitors",
        function(out)
            local p = string.split(out, "---\n")
            if #p < 4 then
                return
            end
            local ws, cl, aw, win =
                noctalia.json.decode(p[1]) or {},
                noctalia.json.decode(p[2]) or {},
                noctalia.json.decode(p[3]) or {},
                noctalia.json.decode(p[4]) or {}
            hyprOutputs(p[5] and noctalia.json.decode(p[5]) or {})
            local names = {}
            for name, o in pairs(M.outputs) do
                names[o.id] = name
            end
            M.workspaces, M.windows = {}, {}
            for _, w in ipairs(ws) do
                table.insert(
                    M.workspaces,
                    {
                        id = w.id,
                        index = w.id,
                        name = w.name,
                        output = w.monitor,
                        focused = w.id == aw.id,
                        active = w.id == aw.id,
                        count = w.windows,
                    }
                )
            end
            for _, c in ipairs(cl) do
                table.insert(
                    M.windows,
                    {
                        id = c.address,
                        title = c.title,
                        app = c.class,
                        workspace = c.workspace.id,
                        focused = c.address == win.address,
                        x = c.at and c.at[1],
                        y = c.at and c.at[2],
                        w = c.size and c.size[1],
                        h = c.size and c.size[2],
                        output = names[c.monitor],
                        floating = c.floating,
                        hidden = c.hidden or c.mapped == false or string.sub(c.workspace.name or "", 1, 7) == "special",
                    }
                )
            end
            done()
        end
    )
end

-- niri numbers the columns but does not say where they are, so lay them side by side.
local function niriPlace()
    local spaces = {}
    for _, x in ipairs(M.windows) do
        local l = x.layout
        local size, pos = l and l.tile_size, l and l.pos_in_scrolling_layout
        x.x = nil
        if size then
            x.w, x.h = size[1], size[2]
            if pos and x.workspace then
                local s = spaces[x.workspace] or {}
                spaces[x.workspace] = s
                local c = s[pos[1]] or { w = 0, rows = {} }
                s[pos[1]] = c
                c.w = math.max(c.w, x.w)
                table.insert(c.rows, { pos[2], x })
            elseif l.tile_pos_in_workspace_view then
                x.x, x.y = l.tile_pos_in_workspace_view[1], l.tile_pos_in_workspace_view[2]
            end
        end
    end
    for _, s in pairs(spaces) do
        local order, left = {}, 0
        for i in pairs(s) do
            table.insert(order, i)
        end
        table.sort(order)
        for _, i in ipairs(order) do
            local top = 0
            table.sort(s[i].rows, function(a, b)
                return a[1] < b[1]
            end)
            for _, r in ipairs(s[i].rows) do
                r[2].x, r[2].y = left, top
                top += r[2].h
            end
            left += s[i].w
        end
    end
end

-- Loads M.outputs. Hyprland loads them together with the windows.
function M.loadOutputs(done)
    if M.name == "umbriel" then
        K.run({ "umbriel", "outputs", "--json" }, function(out, ok)
            local list = ok and noctalia.json.decode(out)
            if not list then
                return
            end
            M.outputs = {}
            for _, o in ipairs(list) do
                if o.enabled and o.logical_size then
                    local p = o.position or { x = 0, y = 0 }
                    M.outputs[o.name] = { x = p.x, y = p.y, w = o.logical_size.width, h = o.logical_size.height }
                end
            end
            done()
        end)
    elseif M.name == "niri" then
        K.run({ "niri", "msg", "--json", "outputs" }, function(out, ok)
            local list = ok and noctalia.json.decode(out)
            if not list then
                return
            end
            M.outputs = {}
            for name, o in pairs(list) do
                local l = o.logical
                if type(l) == "table" then
                    -- Window positions are already relative to the monitor.
                    M.outputs[name] = { x = 0, y = 0, w = l.width, h = l.height }
                end
            end
            done()
        end)
    elseif M.name == "hyprland" then
        hypr(done)
    end
end

function M.watch(changed)
    local function done()
        table.sort(M.workspaces, function(a, b)
            if a.output ~= b.output then
                return tostring(a.output) < tostring(b.output)
            end
            return (num(a.index) or 0) < (num(b.index) or 0)
        end)
        changed()
    end
    local id = noctalia.compositor.subscribe({ events = { "workspaces", "windows" } }, function(event, d)
        if event == "workspaces" then -- Umbriel
            M.workspaces = {}
            for _, w in ipairs(d or {}) do
                table.insert(
                    M.workspaces,
                    {
                        id = w.id,
                        index = w.index,
                        name = w.named and w.name or tostring(w.index),
                        output = w.output,
                        focused = w.focused,
                        active = w.active,
                        count = w.window_count,
                        urgent = w.urgent,
                    }
                )
            end
        elseif event == "windows" then
            M.windows = {}
            for _, w in ipairs(d or {}) do
                table.insert(
                    M.windows,
                    {
                        id = w.id,
                        title = w.title,
                        app = w.app_id,
                        workspace = w.workspace,
                        focused = w.focused,
                        urgent = w.urgent,
                        x = w.x,
                        y = w.y,
                        w = w.w,
                        h = w.h,
                        output = w.output,
                        floating = w.floating,
                        hidden = w.minimized or w.tab_hidden or (w.scratchpad or "") ~= "",
                    }
                )
            end
        elseif event == "WorkspacesChanged" then -- niri
            M.workspaces = {}
            for _, w in ipairs(d.workspaces) do
                table.insert(
                    M.workspaces,
                    {
                        id = w.id,
                        index = w.idx,
                        name = w.name or tostring(w.idx),
                        output = w.output,
                        focused = w.is_focused,
                        active = w.is_active,
                        urgent = w.is_urgent,
                    }
                )
            end
        elseif event == "WorkspaceActivated" then
            local out
            for _, w in ipairs(M.workspaces) do
                if w.id == d.id then
                    out = w.output
                end
            end
            for _, w in ipairs(M.workspaces) do
                if w.output == out then
                    w.active = w.id == d.id
                end
                if d.focused then
                    w.focused = w.id == d.id
                end
            end
        elseif event == "WindowsChanged" or event == "WindowOpenedOrChanged" then
            if d.windows then
                M.windows = {}
            end
            for _, w in ipairs(d.windows or { d.window }) do
                local e = {
                    id = w.id,
                    title = w.title,
                    app = w.app_id,
                    workspace = w.workspace_id,
                    focused = w.is_focused,
                    urgent = w.is_urgent,
                    floating = w.is_floating,
                    layout = w.layout,
                }
                local found
                for i, x in ipairs(M.windows) do
                    if x.id == w.id then
                        M.windows[i] = e
                        found = true
                    elseif w.is_focused then
                        x.focused = false
                    end
                end
                if not found then
                    table.insert(M.windows, e)
                end
            end
        elseif event == "WindowLayoutsChanged" then
            for _, c in ipairs(d.changes) do
                for _, x in ipairs(M.windows) do
                    if x.id == c[1] then
                        x.layout = c[2]
                    end
                end
            end
        elseif event == "WindowClosed" then
            for i, x in ipairs(M.windows) do
                if x.id == d.id then
                    table.remove(M.windows, i)
                    break
                end
            end
        elseif event == "WindowFocusChanged" then
            for _, x in ipairs(M.windows) do
                x.focused = x.id == d.id
            end
        elseif event == "reset" then
            M.workspaces, M.windows = {}, {}
        elseif M.name == "hyprland" then
            return hypr(done)
        else
            return
        end
        if M.name == "niri" then
            niriPlace()
            local n = {}
            for _, x in ipairs(M.windows) do
                if x.workspace then
                    n[x.workspace] = (n[x.workspace] or 0) + 1
                end
            end
            for _, w in ipairs(M.workspaces) do
                w.count = n[w.id] or 0
            end
        end
        done()
    end)
    if M.name == "hyprland" then
        hypr(done)
    end
    return id ~= nil
end

function M.go(w)
    if M.name == "umbriel" then
        noctalia.umbriel.action({ action = "workspace-switch", workspace = w.index, output = w.output })
    elseif M.name == "niri" then
        K.run({ "niri", "msg", "action", "focus-workspace", tostring(w.index) })
    else
        K.run({ "hyprctl", "dispatch", "workspace", tostring(w.id) })
    end
end

function M.focus(w)
    if M.name == "umbriel" then
        K.run({ "umbriel", "msg", "window-focus", tostring(w.id) })
    elseif M.name == "niri" then
        K.run({ "niri", "msg", "action", "focus-window", "--id", tostring(w.id) })
    else
        K.run({ "hyprctl", "dispatch", "focuswindow", "address:" .. w.id })
    end
end

function M.close(w)
    if M.name == "umbriel" then
        K.run({ "umbriel", "msg", "window-close", tostring(w.id) })
    elseif M.name == "niri" then
        K.run({ "niri", "msg", "action", "close-window", "--id", tostring(w.id) })
    else
        K.run({ "hyprctl", "dispatch", "closewindow", "address:" .. w.id })
    end
end

local icons = {}
function M.icon(app, size)
    if icons[app] == nil then
        icons[app] = noctalia.appIconPath(app, size * 2) or false
    end
    return icons[app] and ui.image({ path = icons[app], width = size, height = size, fit = "contain" })
        or K.glyph("app-window", size - 4, K.muted)
end

return M
