--!strict
-- "Network drive": a cell that grows from what asked for it, as Windows maps
-- a drive: where it is, what to call it, who one is there. CONNECT mounts it,
-- goes to it and keeps it in the places; it stays open, saying why, while it
-- cannot. Escape or a press beside it puts it away.
local g = require("@genoma")
local network = require("core/network")
local look = require("ui/look")
local ui = require("ui/controls")

local M = {}

local WIDTH, PAD, FIELD = 460, 22, 34

-- `was`: the one being changed, or asked the password of.
type Shown = { key: number, was: string? }
local shown = g.signal(nil :: Shown?)
local grown = g.signal(false)
local from = g.signal({ x = 0, y = 0, w = 40, h = 40 })
local values: { [string]: any } = { address = g.signal(""), name = g.signal(""), user = g.signal(""), password = g.signal("") }
local ORDER = { "address", "name", "user", "password" }
local remember = g.signal(true)
local auto = g.signal(true)
local typing = g.signal("address")
-- The address being connected to, or that could not be.
local attempt = g.signal(nil :: string?)
local going: any = nil
local count = 0

local function now<T>(f: () -> T): T return g.untracked(f) end
local function trimmed(key: string): string return string.match(values[key].value, "^%s*(.-)%s*$") or "" end

function M.is_open(): boolean return shown.value ~= nil and grown.value end

-- Nothing typed is kept once it has gone, the password least of all.
local function put_away()
    if not now(function() return grown.value end) then return end
    grown.value = false
    if going then going:stop() end
    -- Lasting: asked from an effect that runs again, it would be stopped.
    going = g.lasting(function()
        return g.after(look.CLOSE, function()
            going = nil
            g.batch(function()
                shown.value = nil
                for _, v in values do v.value = "" end
            end)
        end)
    end)
end
function M.close()
    local at = now(function() return attempt.value end)
    if at then network.cancel(at) end
    attempt.value = nil
    put_away()
end

-- `t.share`: one there is, to change it or to say its password; `t.uri`: an
-- address typed elsewhere.
network.ask = function(t: { uri: string?, share: any })
    if going then going:stop() end
    going = nil
    count += 1
    local v = t.share
    local x, y = g.pressed_at()
    local at = if v then network.parse(v.device) elseif t.uri then network.parse(t.uri) else nil
    g.batch(function()
        from.value = { x = x - 20, y = y - 20, w = 40, h = 40 }
        grown.value = false
        values.address.value = if v then v.device else t.uri or ""
        values.name.value = if v and v.kept then v.name else ""
        values.user.value = if at then at.user or "" else ""
        values.password.value = ""
        remember.value = true
        auto.value = if v and v.kept then v.auto else true
        -- What it asked when it was pressed in the list is answered here.
        local waiting = v ~= nil and (v.question ~= nil or v.error ~= "")
        attempt.value = if waiting then v.device else nil
        typing.value = if at == nil then "address" elseif v and v.mount then "name" elseif at.user then "password" else "user"
        shown.value = { key = count, was = if v then v.device else nil }
    end)
    g.lasting(function() return g.after(0, function() grown.value = true end) end)
end

local function parsed(): (any, string?)
    if trimmed("address") == "" then return nil, nil end
    return network.parse(trimmed("address"))
end
local function state(): any
    local at = attempt.value
    return if at then network.at(at) else nil
end
local function busy(): boolean
    local s = state()
    return s ~= nil and s.busy ~= ""
end
local function asked(): string?
    local s = state()
    if s == nil or s.question == nil then return nil end
    local at = network.parse(attempt.value :: string)
    if at and at.kind == "sftp" then return `{at.host} is new to this computer. Connect only if you trust it.` end
    return s.question.message
end

function M.submit()
    if now(asked) then
        network.answer(now(function() return attempt.value end) :: string, 1)
        return
    end
    local at = now(parsed)
    if at == nil or now(busy) then return end
    g.batch(function()
        attempt.value = network.connect(at.uri, {
            user = now(function() return trimmed("user") end),
            password = now(function() return values.password.value end),
            remember = now(function() return remember.value end),
        })
    end)
end

-- Connected: kept, and gone to.
g.effect(function()
    local at = attempt.value
    if at == nil then return end
    local s = network.at(at)
    if s.path == nil or s.busy ~= "" then return end
    g.untracked(function()
        local panel = shown.value
        if panel == nil then return end
        local known = network.parse(at)
        local name = trimmed("name")
        attempt.value = nil
        network.keep(at, if name ~= "" then name elseif known then known.name else at, auto.value, panel.was)
        network.go(s.path)
        put_away()
    end)
end)

-- The keys while it is open: Return connects, Escape puts it away, Tab goes
-- from a field to the next, with shift to the one before.
function M.key(name: string)
    if name == "Escape" then
        M.close()
    elseif name == "Return" or name == "KP_Enter" then
        M.submit()
    elseif name == "Tab" or name == "ISO_Left_Tab" then
        local i = table.find(ORDER, now(function() return typing.value end)) or 1
        typing.value = ORDER[(i - 1 + (if name == "Tab" then 1 else -1)) % #ORDER + 1]
    end
end

local LABEL_W = 92
-- How wide it is, the window allowing; set by M.new.
local wide = function(): number return WIDTH end

local function field(which: string, label: string, placeholder: () -> string, secret: boolean?): any
    local function on(): boolean return typing.value == which end
    local function edge(): string return if on() then look.primary() else look.node() end
    local function take() typing.value = which end
    return g.box {
        direction = "row",
        align = "center",
        gap = 12,
        height = FIELD,
        g.box { width = LABEL_W, ui.label(label) },
        g.capsule {
            grow = 1,
            height = FIELD,
            direction = "row",
            align = "center",
            padding_x = 14,
            radius = look.round(FIELD / 2),
            fill = look.glass,
            rim_top = edge,
            rim_bottom = edge,
            transition = { rim_top = "ui_change", rim_bottom = "ui_change" },
            on_press = take,
            on_click = function() end,
            g.field {
                id = "network-" .. which,
                grow = 1,
                size = look.font_label,
                font = look.expressive,
                color = look.text,
                caret_color = look.primary,
                selection_color = look.chosen,
                placeholder = placeholder,
                secret = secret,
                focused = function() return M.is_open() and on() end,
                on_press = take,
                text = function() return values[which].value end,
                on_change = function(text: string) values[which].value = text end,
                on_submit = M.submit,
            },
        },
    }
end

local function toggle(name: string, id: string, value: any): any
    return g.box {
        direction = "row",
        align = "center",
        height = 26,
        g.text { text = name, color = look.text_muted, font = look.expressive, size = look.font_secondary },
        g.box { grow = 1 },
        ui.switch { id = id, name = name, on = function() return value.value end, on_toggle = function(on: boolean) value.value = on end },
    }
end

-- How it goes, why it did not, else why what is typed is no address.
local function said(): (string, boolean)
    local question = asked()
    if question then return question, false end
    local s = state()
    if s and s.busy ~= "" then
        local at = network.parse(attempt.value :: string)
        return `Connecting to {if at then at.host else "it"}`, false
    end
    if s and s.error ~= "" then return s.message .. ".", true end
    local _, why = parsed()
    return why or "", false
end

local function page(s: Shown): any
    return g.box {
        direction = "column",
        align = "stretch",
        gap = look.gap,
        padding = PAD,
        width = function() return wide() end,
        ui.label("Network drive"),
        field("address", "Address", function() return "\\\\server\\folder or sftp://server" end),
        field("name", "Name", function()
            local at = parsed()
            return if at then at.name else "What to call it"
        end),
        field("user", "User", function() return "None, if it is open to all" end),
        field("password", "Password", function() return if s.was then "The one kept, if there is one" else "" end, true),
        toggle("Remember the password", "network-remember", remember),
        toggle("Connect when Rizoma starts", "network-auto", auto),
        g.text {
            present = function() return (said()) ~= "" end,
            text = function() return (said()) end,
            max_width = function() return wide() - PAD * 2 end,
            wrap = true,
            color = function()
                local _, wrong = said()
                return if wrong then look.alert() else look.text_muted()
            end,
            font = look.expressive,
            size = look.font_secondary,
        },
        g.box {
            direction = "row",
            justify = "end",
            gap = 8,
            ui.action { id = "network-cancel", label = "Cancel", on_click = M.close },
            ui.action {
                id = "network-connect",
                name = "Connect",
                label = function() return if asked() then "Trust and connect" else "Connect" end,
                kind = "filled",
                disabled = function() return asked() == nil and (busy() or (parsed()) == nil) end,
                on_click = M.submit,
            },
        },
    }
end

-- `area()`: the window's { w, h }.
function M.new(area: () -> { w: number, h: number }): any
    local E = look.margin_edge
    local content_h = g.signal(300)
    local function width(): number return math.min(WIDTH, area().w - E * 2) end
    wide = width
    local function tall(): number return math.min(content_h.value, area().h - E * 2) end
    local function timing(): string return if grown.value then "cell_open" else "cell_close" end
    return g.box {
        overlay = true,
        attach = "corner",
        present = function() return shown.value ~= nil end,
        width = function() return area().w end,
        height = function() return area().h end,
        g.box {
            overlay = true,
            attach = "corner",
            width = function() return area().w end,
            height = function() return area().h end,
            on_press = function() M.close() end,
            on_click = function() end,
        },
        g.capsule {
            id = "network",
            name = "Network drive",
            overlay = true,
            attach = "corner",
            offset_x = function() return if grown.value then (area().w - width()) / 2 else from.value.x end,
            offset_y = function() return if grown.value then (area().h - tall()) / 2 else from.value.y end,
            width = function() return if grown.value then width() else from.value.w end,
            height = function() return if grown.value then tall() else from.value.h end,
            radius = look.round(look.radius_panel),
            opacity = function() return if grown.value then 1 else 0 end,
            clip = true,
            fill = look.glass_over,
            rim_top = look.rim,
            rim_bottom = look.line,
            backdrop_blur = look.glass_blur,
            transition = { offset_x = timing, offset_y = timing, width = timing, height = timing, opacity = timing },
            on_press = function() end,
            on_click = function() end,
            g.box {
                overlay = true,
                attach = "corner",
                width = width,
                opacity = function() return if grown.value then 1 else 0 end,
                transition = { opacity = function() return if grown.value then "content_in" else "content_out" end },
                on_size = function(_: number, h: number) if h > 40 then content_h.value = h end end,
                g.each {
                    direction = "column",
                    align = "stretch",
                    items = function(): { Shown } return if shown.value then { shown.value } else {} end,
                    key = function(s: Shown) return s.key end,
                    row = function(s, _) return page(g.untracked(s)) end,
                },
            },
        },
    }
end

return M
