--!strict
-- The places: a panel beside the folder where there is room, a cell that
-- grows from its button where there is not.
local g = require("@genoma")
local browser = require("core/browser")
local panes = require("core/panes")
local paths = require("core/paths")
local drives = require("core/drives")
local network = require("core/network")
local places = require("core/places")
local exchange = require("core/exchange")
local actions = require("ui/actions")
local look = require("ui/look")
local ui = require("ui/controls")
local scroll_mark = require("ui/scroll_mark")

local M = {}

M.WIDTH = 240
local PAD, BUTTON, ROW, ICON = 6, look.cell_height, 40, 22

-- A row's, concentric with the panel it is in.
local pinned = function(): boolean return true end
local function row_radius(): number
    return if pinned() then look.in_corner(look.margin_edge + PAD)() else look.within(PAD)()
end

-- The bookmark whose name is being written.
M.naming = g.signal(nil :: string?)
M.typed = g.signal("")
local function name_it(place: any)
    M.typed.value = place.name
    M.naming.value = place.path
end
function M.named()
    local path = g.untracked(function() return M.naming.value end)
    M.naming.value = nil
    if path then places.rename(path, g.untracked(function() return M.typed.value end)) end
end

-- Elsewhere gone, or something chosen: what was written is meant.
g.watch(function() return browser.here.value .. "\0" .. (browser.cursor.value or "") end, function()
    if g.untracked(function() return M.naming.value end) ~= nil then M.named() end
end)

-- A bookmark being dragged along the others, and the one it would go beside.
local moving = g.signal(nil :: { path: string, beside: string, after: boolean }?)

local function row(place: () -> any): any
    local over = g.signal(false)
    local bookmark = g.untracked(place).group == "bookmark"
    local function welcome(): boolean return exchange.welcome("place", place().path) end
    local function here(): boolean
        -- Another machine's folder is not this computer's.
        if paths.root(browser.here.value) then return false end
        local p = places.of(browser.here.value)
        return p ~= nil and p.path == place().path
    end
    local function naming(): boolean return M.naming.value == place().path end
    local function beside(after: boolean): boolean
        local m = moving.value
        return m ~= nil and m.beside == place().path and m.after == after and m.path ~= place().path
    end
    local held, far = nil :: number?, false
    local node: { [any]: any } = {
        role = "button",
        height = ROW,
        padding_x = 12,
        gap = 12,
        direction = "row",
        align = "center",
        justify = "start",
        radius = row_radius,
        opacity = function() return if moving.value and moving.value.path == place().path then 0.5 else 1 end,
        fill = function()
            if here() or welcome() then return look.chosen() end
            return if over.value then look.hovered() else look.CLEAR
        end,
        rim_top = function() return if welcome() then look.primary() else look.CLEAR end,
        rim_bottom = function() return if welcome() then look.primary() else look.CLEAR end,
        transition = { fill = "ui_change" },
        on_hover = function(on: boolean) over.value = on end,
        on_press = function(button: number, _: number, y: number)
            held, far = if bookmark and button == 272 then y else nil, false
        end,
        on_click = function(button: number)
            if far then return end
            local p = g.untracked(place)
            if button == 274 then panes.new_tab(p.path, true)
            elseif button == 272 then M.chose(p.path)
            elseif button == 273 then
                actions.on_place(p.path, function() M.chose(p.path) end, if bookmark then function() name_it(p) end else nil)
            end
        end,
        ui.glyph(g.untracked(place).glyph, ICON, here, look.text),
        g.text {
            present = function() return not naming() end,
            -- A menu's words, so the technical voice (Akusen, 2026-11-25); the
            -- names keep the case they were given.
            text = function() return place().name end,
            max_width = M.WIDTH - PAD * 2 - 24 - 12 - ICON,
            ellipsize = "end",
            color = look.text,
            font = look.technical,
            size = look.font_menu,
            weight = function() return if here() then 700 else 500 end,
            tracking = 0.02,
        },
    }
    if bookmark then
        -- Dragged up or down, it goes between two others.
        node.on_drag = function(_: number, y: number)
            if held == nil then return end
            if not far and math.abs(y - held) < 6 then return end
            far = true
            local list: { any } = {}
            for _, p in g.untracked(function() return places.list.value end) do
                if p.group == "bookmark" then table.insert(list, p) end
            end
            local me = g.untracked(place).path
            local at = 0
            for i, p in list do if p.path == me then at = i end end
            local over_at = math.clamp(at + math.floor(y / (ROW + 2)), 1, #list)
            local within = (y / (ROW + 2)) % 1
            moving.value = { path = me, beside = list[over_at].path, after = within > 0.5 }
        end
        node.on_release = function()
            local m = g.untracked(function() return moving.value end)
            held, moving.value = nil, nil
            if m and m.path ~= m.beside then places.move(m.path, m.beside, m.after) end
        end
        table.insert(node, g.field {
            present = naming,
            width = M.WIDTH - PAD * 2 - 24 - 12 - ICON,
            size = look.font_menu,
            font = look.technical,
            color = look.text,
            caret_color = look.primary,
            selection_color = look.chosen,
            placeholder = function() return paths.name(place().path) end,
            select = "all",
            focused = naming,
            text = function() return M.typed.value end,
            on_change = function(text: string) M.typed.value = text end,
            on_submit = M.named,
        })
        for _, after in { false, true } do
            table.insert(node, g.capsule {
                overlay = true,
                attach = "corner",
                present = function() return beside(after) end,
                offset_x = 8,
                offset_y = if after then ROW else -2,
                width = M.WIDTH - PAD * 2 - 16,
                height = 2,
                radius = 1,
                fill = look.primary,
                rim_top = look.CLEAR,
                rim_bottom = look.CLEAR,
            })
        end
    end
    return g.capsule(exchange.target(node, "place", function() return place().path end, function(path: string)
        if path ~= paths.TRASH then browser.go(path) end
    end))
end

-- A disk: how full it is, a pie at the panel's right edge and the figure
-- under its name; not mounted, it stands back. A stick is ejected from here.
local PIE, EJECT = 16, 28
-- The slice as a fan of a fixed number of points (icons/drive-used.svg
-- holds it empty, with as many), so that one fill turns into another point
-- by point; its radius leaves a gap inside the thread.
local SLICE_STEPS, SLICE_R = 48, 5
local function slice(used: number): string
    local turn = math.clamp(used, 0, 1) * math.pi * 2
    local out = { "M8 8" }
    for i = 0, SLICE_STEPS do
        local a = turn * i / SLICE_STEPS
        table.insert(out, string.format("L%.3f %.3f", 8 + SLICE_R * math.sin(a), 8 - SLICE_R * math.cos(a)))
    end
    table.insert(out, "Z")
    return table.concat(out, " ")
end
local function drive(v: () -> any): any
    -- Another machine's folder answers to core/network.
    local far = g.untracked(v).network == true
    local does: any = if far then network else drives
    local over, over_eject = g.signal(false), g.signal(false)
    local function mounted(): boolean return v().mount ~= nil end
    local function here(): boolean
        local m = v().mount
        return m ~= nil and paths.inside(browser.here.value, m)
    end
    local function welcome(): boolean
        local m = v().mount
        return m ~= nil and exchange.welcome("place", m)
    end
    local function ink(): string return if here() then look.primary() elseif mounted() then look.text() else look.text_faint() end
    local function known(): boolean return v().used ~= nil end
    -- Nearly full, it is said in the alert's colour.
    local function full(): boolean return (v().used or 0) >= 0.95 end
    local function ejects(): boolean return mounted() and not v().fixed and v().busy == "" end
    local function said(): string
        local it = v()
        if far and it.question then return "waits for an answer" end
        if it.busy ~= "" then return it.busy end
        if it.writing then return "writing" end
        if far and it.mount == nil then return if it.why ~= "" then it.why else "not connected" end
        return if it.used then `{math.round(it.used * 100)}% used` else ""
    end
    -- What is left of the row once the icon, the pie and the eject are in.
    local function room(): number
        return M.WIDTH - PAD * 2 - 24 - ICON - 12 - (if known() then 12 + PIE else 0) - (if ejects() then 12 + EJECT else 0)
    end
    return g.capsule(exchange.target({
        role = "button",
        name = "Drive",
        height = ROW,
        padding_x = 12,
        gap = 12,
        direction = "row",
        align = "center",
        justify = "start",
        radius = row_radius,
        fill = function()
            if here() or welcome() then return look.chosen() end
            return if over.value then look.hovered() else look.CLEAR
        end,
        rim_top = function() return if welcome() then look.primary() else look.CLEAR end,
        rim_bottom = function() return if welcome() then look.primary() else look.CLEAR end,
        transition = { fill = "ui_change" },
        on_hover = function(on: boolean) over.value = on end,
        on_press = function() end,
        on_click = function(button: number)
            local it = g.untracked(v)
            if button == 274 then does.open(it.device, true)
            elseif button == 272 then does.open(it.device)
            elseif button == 273 then actions.on_drive(it)
            end
        end,
        g.icon {
            width = ICON,
            height = ICON,
            icon = if far then "icons/network" elseif g.untracked(v).fixed then "icons/computer" else "icons/drive",
            color = ink,
            opacity = function() return if mounted() then 1 else 0.7 end,
        },
        g.box {
            direction = "column",
            align = "start",
            justify = "center",
            width = room,
            g.text {
                text = function() return v().name end,
                max_width = room,
                ellipsize = "end",
                color = function() return if mounted() then look.text() else look.text_muted() end,
                font = look.technical,
                size = look.font_menu,
                weight = function() return if here() then 700 else 500 end,
                tracking = 0.02,
            },
            -- What is being done to it (until it is over it is not to be
            -- pulled), else how full it is.
            g.text {
                present = function() return said() ~= "" end,
                text = said,
                max_width = room,
                ellipsize = "end",
                color = function()
                    local it = v()
                    if it.busy ~= "" or it.writing then return look.primary() end
                    return if full() then look.alert() else look.text_faint()
                end,
                font = look.technical,
                size = look.font_meta - 1,
                tabular = true,
            },
        },
        g.box {
            id = "eject",
            role = "button",
            name = if far then "Disconnect" else "Eject",
            present = ejects,
            width = EJECT,
            height = EJECT,
            align = "center",
            justify = "center",
            on_hover = function(on: boolean) over_eject.value = on end,
            on_press = function() end,
            on_click = function(button: number) if button == 272 then does.eject(g.untracked(v).id) end end,
            ui.glyph("eject", 16, function() return false end, function() return if over_eject.value then look.text() else look.text_faint() end),
        },
        -- The pie: a thread round it, and the part used filled from the top,
        -- clockwise.
        g.svg {
            present = known,
            width = PIE,
            height = PIE,
            src = g.dir .. "/icons/drive-used.svg",
            color = function() return if full() then look.alert() else ink() end,
            parts = { slice = { d = function() return slice(v().used or 0) end, transition = { d = "ui_change" } } },
        },
    }, "place", function() return v().mount end, function(path: string) browser.go(path) end))
end

-- What adds another machine's folder.
local function adding(): any
    local over = g.signal(false)
    local function ink(): string return if over.value then look.text() else look.text_faint() end
    return g.capsule {
        id = "add-network",
        role = "button",
        name = "Add a network drive",
        present = network.can,
        height = ROW,
        padding_x = 12,
        gap = 12,
        direction = "row",
        align = "center",
        justify = "start",
        radius = row_radius,
        fill = function() return if over.value then look.hovered() else look.CLEAR end,
        rim_top = look.CLEAR,
        rim_bottom = look.CLEAR,
        transition = { fill = "ui_change" },
        on_hover = function(on: boolean) over.value = on end,
        on_press = function() end,
        on_click = function(button: number) if button == 272 then network.ask {} end end,
        g.box { width = ICON, direction = "row", justify = "center", ui.glyph("plus", 16, function() return false end, ink) },
        g.text {
            text = "Network drive",
            color = ink,
            font = look.technical,
            size = look.font_menu,
            weight = 500,
            tracking = 0.02,
        },
    }
end

-- A rule between two groups.
local function rule(): any
    return g.capsule {
        height = 1,
        crisp = true,
        radius = 0,
        fill = function() return g.colour.alpha(look.line(), 0.6) end,
        rim_top = look.CLEAR,
        rim_bottom = look.CLEAR,
    }
end

local function group(name: string): any
    local items = g.computed(function(): { any }
        local out = {}
        for _, p in places.list.value do
            if p.group == name then table.insert(out, p) end
        end
        return out
    end)
    return g.box {
        present = function() return #items.value > 0 end,
        direction = "column",
        align = "stretch",
        gap = 8,
        g.box { present = name ~= "own", direction = "column", align = "stretch", rule() },
        g.each {
            direction = "column",
            align = "stretch",
            gap = 2,
            items = function() return items.value end,
            key = function(p) return p.glyph .. p.path end,
            row = row,
        },
    }
end

-- Going there puts a floating one away; set by the shell.
M.chose = function(_: string) end

-- `t`: pinned(), open(), top(), height() (the window's).
function M.new(t: { [string]: any }): any
    pinned = t.pinned
    local function shown(): boolean return t.pinned() or t.open() end
    local content = g.signal(400)
    local E = look.margin_edge
    local function full(): number
        local room = t.height() - (if t.pinned() then E else t.top()) - E
        return if t.pinned() then room else math.min(room, content.value + PAD * 2)
    end
    -- There while it is shown and until it has closed: what cannot be seen
    -- would still take the presses.
    local there = g.signal(g.untracked(shown))
    -- Pinned or floating as it was drawn: unpinning closes it, and its
    -- glass, blur and outline stay the pinned ones while it goes.
    local docked = g.signal(g.untracked(t.pinned))
    g.watch(t.pinned, function(on: boolean)
        if on or g.untracked(t.open) then docked.value = on end
    end)
    local putting_away: any = nil
    g.watch(shown, function(on: boolean)
        if putting_away then putting_away:stop() end
        putting_away = nil
        if on then
            docked.value = g.untracked(t.pinned)
            there.value = true
        else
            putting_away = g.after(look.CLOSE, function()
                putting_away = nil
                there.value = false
            end)
        end
    end)
    -- Opened, it grows from the button: the first frame is still the button.
    local grown = g.signal(g.untracked(shown))
    g.watch(function() return there.value and shown() end, function(on: boolean)
        if on then g.after(0, function() grown.value = g.untracked(shown) end) else grown.value = false end
    end)
    local scroller = scroll_mark.new { height = function() return full() - PAD * 2 end, x = function() return M.WIDTH - PAD - 2 end, room = function() return math.max(0, content.value - (full() - PAD * 2)) end }
    local function timing(): string return if grown.value then "cell_open" else "cell_close" end

    return g.capsule {
        id = "places",
        name = "Places",
        overlay = true,
        attach = "corner",
        present = function() return there.value end,
        offset_x = E,
        offset_y = function() return if grown.value and not t.pinned() then t.top() else E end,
        width = function() return if grown.value then M.WIDTH else BUTTON end,
        height = function() return if grown.value then full() else BUTTON end,
        -- Pinned it stands in the window's corner; floating it is a cell.
        radius = function() return if t.pinned() then look.in_corner(E)() else look.shaped(look.radius_panel) end,
        clip = true,
        opacity = function() return if grown.value then 1 else 0 end,
        fill = function() return if docked.value then look.glass() else look.glass_over() end,
        -- Pinned, no outline: beside the window's own lit edge it was one
        -- more of several close lines; floating over the names it is a cell.
        rim_top = function() return if docked.value then look.CLEAR else look.rim() end,
        rim_bottom = function() return if docked.value then look.CLEAR else look.line() end,
        backdrop_blur = function() return if docked.value then 0 else look.glass_blur end,
        transition = { offset_y = timing, width = timing, opacity = timing },
        on_press = function() end,
        on_click = function() end,
        g.box {
            overlay = true,
            attach = "corner",
            offset_x = PAD,
            offset_y = PAD,
            width = M.WIDTH - PAD * 2,
            height = function() return full() - PAD * 2 end,
            radius = row_radius,
            scroll = "y",
            clip = true,
            fade_bottom = scroller.fade,
            on_scroll = function(_: number, y: number)
                scroller.follow(y, 0)
            end,
            direction = "column",
            align = "stretch",
            opacity = function() return if grown.value then 1 else 0 end,
            transition = { opacity = function() return if grown.value then "content_in" else "content_out" end },
            g.box {
                direction = "column",
                align = "stretch",
                gap = 8,
                width = M.WIDTH - PAD * 2,
                on_size = function(_: number, h: number) content.value = h end,
                group("own"),
                group("bookmark"),
                group("computer"),
                g.box {
                    present = function() return network.can or #drives.list.value > 0 end,
                    direction = "column",
                    align = "stretch",
                    gap = 8,
                    rule(),
                    g.each {
                        direction = "column",
                        align = "stretch",
                        gap = 2,
                        items = function(): { any }
                            local out: { any } = {}
                            for _, v in drives.list.value do table.insert(out, v) end
                            for _, v in network.list.value do table.insert(out, v) end
                            return out
                        end,
                        key = function(v) return v.device end,
                        row = drive,
                    },
                    adding(),
                },
            },
        },
    }
end

return M
