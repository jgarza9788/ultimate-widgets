--!nonstrict
local K = require("./lib/kit.luau").sized()
local D = require("./lib/desk.luau")

local BADGE, PAD, GAP = 22, 5, 5
local LOW = 32 -- lowest and highest map of one workspace
local HIGH, MAP = 84, 0 -- MAP: width of the map next to the workspace number
local preset = K.fixed

-- The host centers a widget in a box that was resized by hand and does not tell the script its
-- size. Look it up, so the map can fill the box from the top. Copies with the same size setting
-- cannot be told apart; when their boxes differ, the host's centering stays.
local function findBox()
    local found
    for _, section in ipairs({ "desktop_widgets", "lockscreen_widgets" }) do
        for _, o in pairs(noctalia.getSetting(section .. ".widget") or {}) do
            if type(o) == "table" and o.type == K.ID .. ":window-map" and o.enabled ~= false then
                local set = type(o.settings) == "table" and o.settings or {}
                if (set.size or "large") == K.size then
                    local pad = set.background == false and 0 or tonumber(set.background_padding) or 10
                    local w, h = tonumber(o.box_width) or 0, tonumber(o.box_height) or 0
                    -- K.fixed counts the usual 10 px of padding.
                    local box = { w - pad * 2 + 20, h - pad * 2 + 20 }
                    if w <= 0 or h <= 0 then
                        box = { 0, 0 }
                    end
                    if found and (found[1] ~= box[1] or found[2] ~= box[2]) then
                        return nil
                    end
                    found = box
                end
            end
        end
    end
    -- In a very small box the content is scaled down instead.
    return found and found[1] >= 200 and found[2] >= 110 and found or nil
end

-- Returns true when the size changed.
local function measure()
    local old = K.fixed
    K.fixed = findBox() or preset
    K.iw = K.fixed and K.fixed[1] - 28 or 308
    K.ih = K.fixed and K.fixed[2] - 28 or nil
    K.W, K.short = K.iw, K.fixed ~= nil and K.fixed[2] < 200
    MAP = K.iw - BADGE - PAD * 2 - 6
    HIGH = K.iw > 500 and 120 or 84
    return (old and old[1]) ~= (K.fixed and K.fixed[1]) or (old and old[2]) ~= (K.fixed and K.fixed[2])
end

local function windowBox(r)
    local x, focused = r.win, r.win.focused and r.current -- each workspace remembers a focused window
    local icon = math.floor(math.min(r.w - 4, r.h - 4, 26))
    return ui.column({
        key = "w" .. tostring(x.id),
        width = r.w,
        height = r.h,
        radius = K.r(math.min(6, r.w / 4, r.h / 4)),
        align = "center",
        justify = "center",
        clip = true,
        fill = x.urgent and "error/0.2" or focused and K.alpha(K.accent, 0.3) or "on_surface/0.1",
        border = x.urgent and "error" or focused and K.accent or "on_surface/0.18",
        borderWidth = 1,
        onClick = function()
            D.focus(x)
        end,
    }, { icon >= 8 and D.icon(x.app or "", icon) or ui.spacer({}) })
end

local function gap(key, w, h)
    return ui.box({ key = key, width = w, height = h, fill = "surface/0" })
end

-- Windows that do not overlap become a plain row of columns, so each one only covers its own
-- area and gets its own clicks. Whatever overlaps them goes in a layer on top.
local function arrange(rects, w, h)
    local columns, over, right = {}, {}, 0
    for _, r in ipairs(rects) do
        local c = columns[#columns]
        if r.win.floating then
            table.insert(over, r)
        elseif c and math.abs(c.x - r.x) < 1.5 and math.abs(c.w - r.w) < 1.5 and r.y >= c.bottom - 1 then
            table.insert(c, r)
            c.bottom = r.y + r.h
        elseif r.x >= right - 1 then
            table.insert(columns, { r, x = r.x, w = r.w, bottom = r.y + r.h })
            right = r.x + r.w
        else
            table.insert(over, r)
        end
    end
    local cells, x = {}, 0
    for i, c in ipairs(columns) do
        if c.x > x then
            table.insert(cells, gap("x" .. i, c.x - x, 1))
        end
        local stack, y = {}, 0
        for j, r in ipairs(c) do
            if r.y > y then
                table.insert(stack, gap("y" .. j, 1, r.y - y))
            end
            table.insert(stack, windowBox(r))
            y = math.max(y, r.y) + r.h
        end
        table.insert(cells, ui.column({ key = "c" .. i, width = c.w, height = h, gap = 0, align = "start" }, stack))
        x = math.max(x, c.x) + c.w
    end
    local layers = { ui.row({ key = "tiled", width = w, height = h, gap = 0, align = "start" }, cells) }
    table.sort(over, function(a, b)
        return not a.win.focused and b.win.focused or false
    end)
    for _, r in ipairs(over) do
        local node = windowBox(r)
        table.insert(
            layers,
            ui.column({
                key = "over" .. tostring(r.win.id),
                width = r.w,
                height = r.h,
                radius = K.r(math.min(6, r.w / 4, r.h / 4)),
                fill = "surface_variant", -- hides the window below
                translateX = r.x + r.w / 2 - w / 2,
                translateY = r.y + r.h / 2 - h / 2,
            }, { node })
        )
    end
    return layers
end

-- Workspaces to draw, with their windows in monitor coordinates, grouped by monitor.
local function collect()
    local rows, groups, total = {}, {}, 0
    for _, w in ipairs(D.workspaces) do
        local out = D.outputs[w.output or ""]
        if out then
            local wins = {}
            for _, x in ipairs(D.windows) do
                if x.workspace == w.id and not x.hidden and x.x and x.y and x.w and x.h then
                    table.insert(wins, { win = x, x = x.x - out.x, y = x.y - out.y, w = x.w, h = x.h })
                end
            end
            if #wins > 0 or w.active then
                local g = groups[w.output]
                if not g then
                    g = { name = w.output, out = out, lo = 0, hi = out.w }
                    groups[w.output] = g
                    groups[#groups + 1] = g
                end
                table.sort(wins, function(a, b)
                    return a.x < b.x or a.x == b.x and a.y < b.y
                end)
                for _, r in ipairs(wins) do
                    g.lo, g.hi = math.min(g.lo, r.x), math.max(g.hi, r.x + r.w)
                end
                total += #wins
                table.insert(rows, { space = w, wins = wins, group = g })
            end
        end
    end
    return rows, groups, total
end

-- The rows that fit, moved down just enough to include the current workspace.
local function visible(rows, fit)
    if #rows <= fit then
        return rows
    end
    local at = 1
    for i, r in ipairs(rows) do
        if r.space.focused then
            at = i
        end
    end
    local first = math.max(1, at - fit + 1)
    return table.move(rows, first, first + fit - 1, 1, {})
end

local function drawRow(row, height)
    local w, g = row.space, row.group
    local lo, hi = g.lo, g.hi
    -- Very long workspaces keep a readable size and are cut off on both sides instead.
    local scale = math.max(math.min(height / g.out.h, MAP / (hi - lo)), math.min(LOW / g.out.h, MAP / g.out.w))
    local room = MAP / scale
    if hi - lo > room then
        lo = math.clamp((g.out.w - room) / 2, lo, hi - room)
        hi = lo + room
    end
    local width, tall = (hi - lo) * scale, g.out.h * scale
    local rects = {}
    for _, r in ipairs(row.wins) do
        local x1, x2 = math.max(r.x, lo), math.min(r.x + r.w, hi)
        local y1, y2 = math.max(r.y, 0), math.min(r.y + r.h, g.out.h)
        local pw, ph = (x2 - x1) * scale - 1, (y2 - y1) * scale - 1
        if pw >= 3 and ph >= 3 then
            table.insert(rects, {
                win = r.win,
                current = w.focused,
                x = (x1 - lo) * scale + 0.5,
                y = y1 * scale + 0.5,
                w = pw,
                h = ph,
            })
        end
    end
    local layers = {}
    if D.name ~= "niri" then
        table.insert(
            layers,
            ui.box({
                key = "screen",
                width = g.out.w * scale,
                height = tall,
                radius = K.r(6),
                fill = "on_surface/0.04",
                border = w.focused and K.alpha(K.accent, 0.6) or "on_surface/0.22",
                borderWidth = 1,
                translateX = (g.out.w / 2 - (lo + hi) / 2) * scale,
            })
        )
    end
    for _, n in ipairs(arrange(rects, width, tall)) do
        table.insert(layers, n)
    end
    return ui.row({
        key = "space" .. tostring(w.id),
        width = K.iw,
        height = height + PAD * 2,
        padding = PAD,
        gap = 6,
        align = "center",
        radius = K.r(10),
        fill = w.focused and K.alpha(K.accent, 0.12) or K.soft,
    }, {
        ui.column({
            key = "go",
            width = BADGE,
            height = BADGE,
            radius = K.r(8),
            align = "center",
            justify = "center",
            fill = w.urgent and "error" or w.focused and K.accent or "on_surface/0.1",
            onClick = function()
                D.go(w)
            end,
        }, {
            K.line(
                w.name or w.index,
                BADGE - 4,
                11,
                w.urgent and "on_error" or w.focused and K.on(K.accent) or "on_surface",
                "bold"
            ),
        }),
        ui.column(
            { key = "map", width = MAP, height = height, align = "center", justify = "center" },
            { K.stack(width, tall, layers, { clip = true }) }
        ),
    })
end

-- After an edit the widget starts just before its new box is saved, and the host keeps scaling by the
-- largest content it has seen. So nothing is drawn until the size is known.
local ready = false

local function render()
    if not ready then
        return
    end
    local rows, groups, total = collect()
    if #rows == 0 then
        return K.show("map-2", "Window Map", { K.empty("map-2", "Works on Umbriel, niri and Hyprland.") })
    end
    local shown, height, rest = rows, 64, 0
    if K.fixed then
        local names = #groups > 1 and #groups * (14 + GAP) or 0
        local room = K.ih - 24 - GAP - names
        local fit = K.fit(room, LOW + PAD * 2, GAP)
        shown = visible(rows, fit)
        rest = #rows - #shown
        height = math.clamp(math.floor((room + GAP) / #shown) - GAP - PAD * 2, LOW, HIGH)
    end
    local out, last = {}, nil
    for _, r in ipairs(shown) do
        if #groups > 1 and r.group ~= last then
            last = r.group
            table.insert(out, K.note(last.name, 10, { key = "out" .. last.name }))
        end
        table.insert(out, drawRow(r, height))
    end
    local right = { K.badge(total .. " open") }
    if rest > 0 then
        table.insert(right, 1, K.note("+" .. rest .. " more", 10))
    end
    K.show("map-2", "Window Map", out, { gap = GAP, right = right })
end

D.watch(render)
local runs, sizing = 0, nil
sizing = K.every(0.5, function()
    runs += 1
    local changed = measure()
    if runs == 2 then
        ready = true
        sizing.set(2)
        render()
    elseif changed then
        render()
    end
end)
-- Monitors can change, and Hyprland sends no event when a window is moved or resized.
K.every(D.name == "hyprland" and 3 or 60, function()
    D.loadOutputs(render)
end)

function update()
    K.tick()
end
