--!strict
-- A glance at a picture or a video without opening it (Space, as Quick
-- Look): Fitocromo's simple form, drawn as Fitocromo draws them (a
-- g.picture or a g.player shown by g.video), in a popup of its own over
-- everything, so it may be larger than the window. It grows from the entry
-- stood on and goes back to it. The keyboard stays with the window: the
-- arrows walk the folder and the glance follows what is stood on; Space or
-- Escape put it away, Enter opens the file, Fitocromo when it is the
-- default. Only pictures and videos open it; the preview pane is the
-- button's (Akusen, 2026-12-21). It floats, so it casts the floating
-- shadow (tokens.css --shadow-float), drawn in its own surface around it;
-- the hand moves it anywhere on the screen by dragging it, until it closes.
local g = require("@genoma")
local thumbnails = require("@genoma/thumbnails")
local browser = require("core/browser")
local icons = require("core/icons")
local look = require("ui/look")
local ui = require("ui/controls")

local M = {}

M.open = g.signal(false)

local can_play = (g :: any).player ~= nil
local can_picture = (g :: any).picture ~= nil and (g :: any).video ~= nil

-- What a glance shows of an entry: "picture", "video", or nil.
function M.kind(e: any): string?
    if e == nil or e.dir or e.broken or e.deleted or e.many or e.size == 0 then return nil end
    if can_play and string.sub(e.mime, 1, 6) == "video/" then return "video" end
    if can_picture and string.sub(e.mime, 1, 6) == "image/" then return "picture" end
    return nil
end

-- The room it may take, as shares of the window's, and the least it is.
local ACROSS, DOWN = 0.82, 0.82
local LEAST_W, LEAST_H = 320, 220
-- The controls come with the pointer and go this long after it is still.
local REST = 2
-- The floating shadow (tokens.css --shadow-float: 0 24px 52px), and the
-- room around the glass its surface keeps for it.
local SHADOW_Y, SHADOW_BLUR = 24, 52
local SIDE, TOP, BOTTOM = SHADOW_BLUR, SHADOW_BLUR - SHADOW_Y, SHADOW_BLUR + SHADOW_Y
-- What is shown lies this far inside the glass's outline, so the outline is
-- seen all round (bleeding content stays inside the rim).
local INSET = 2

-- The entry looked at: the one stood on, a moment after it is stood on, so
-- that walking with the arrows does not open every file on the way.
local SETTLE = 0.12
local seen = g.signal(nil :: any)
do
    local waiting: any = nil
    g.effect(function()
        local e = if M.open.value then browser.selected() else nil
        g.untracked(function()
            if waiting then waiting:stop() end
            waiting = nil
            if e == nil or seen.value == nil or seen.value.path == e.path then
                seen.value = e
                return
            end
            waiting = g.after(SETTLE, function()
                waiting = nil
                seen.value = e
            end)
        end)
    end)
end

-- The size of what is shown, its own pixels: kept from one file to the
-- next until the next one's is read, so the glance changes shape once
-- (the first time, from a large 3:2 one, not from a speck).
local own = g.signal({ w = 1500, h = 1000 })

-- `t`: area() (the window's size), origin() (where the entry stood on is
-- drawn, { x, y, w, h }, window units, or nil), on_open() (the file opened
-- as Enter opens it). Gives the anchor to lay in the window and the popup.
function M.new(t: { [string]: any }): (any, any)
    -- The box it fits the file in, and the box it takes.
    local function room(): (number, number)
        local a = t.area()
        return math.max(LEAST_W, math.floor(a.w * ACROSS)), math.max(LEAST_H, math.floor(a.h * DOWN))
    end
    local function box(): { w: number, h: number }
        local mw, mh = room()
        local o = own.value
        local s = math.min(mw / o.w, mh / o.h, 1)
        -- A small picture is shown at its own size, in at least this much.
        return { w = math.max(LEAST_W, math.floor(o.w * s)) + INSET * 2, h = math.max(LEAST_H, math.floor(o.h * s)) + INSET * 2 }
    end
    -- What is shown: the glass's box inside its outline.
    local function inside(): { w: number, h: number }
        local b = box()
        return { w = b.w - INSET * 2, h = b.h - INSET * 2 }
    end

    -- Open, grown, and going: the popup stays while its shape goes back.
    local there = g.signal(false)
    local grown = g.signal(false)
    local closing = g.signal(false)
    local from = g.signal(nil :: any)
    local putting_away: any = nil
    g.watch(function() return M.open.value end, function(on: boolean)
        if putting_away then putting_away:stop() end
        putting_away = nil
        closing.value = not on
        from.value = g.untracked(t.origin)
        if on then
            there.value = true
            g.after(0, function() grown.value = g.untracked(function() return M.open.value end) end)
        else
            grown.value = false
            putting_away = g.after(look.CLOSE, function()
                putting_away = nil
                there.value = false
                closing.value = false
            end)
        end
    end)
    -- Another folder, and what was looked at is not there.
    g.watch(function() return browser.here.value end, function() M.open.value = false end)

    -- Centred on the window: the anchor is a line across it, the popup
    -- opening under it, as far down as puts the glass's middle at the
    -- window's.
    local function anchor_y(): number
        local a = t.area()
        return math.max(0, math.floor((a.h - box().h) / 2) - TOP - 1)
    end
    local anchor = g.box {
        id = "glance_anchor",
        overlay = true,
        attach = "corner",
        present = function() return there.value end,
        offset_y = anchor_y,
        width = function() return t.area().w end,
        height = 1,
    }

    -- Where the entry is, from the popup's corner; nothing to grow from,
    -- from its middle.
    local function at(k: string): number
        local b = g.untracked(box)
        local o = from.value
        if o == nil then
            return if k == "x" then SIDE + b.w / 2 elseif k == "y" then TOP + b.h / 2 else 1
        end
        -- The glass's corner in the window, as the popup was placed.
        local a = g.untracked(t.area)
        local ox, oy = (a.w - b.w) / 2, g.untracked(anchor_y) + 1 + TOP
        if k == "x" then return SIDE + math.clamp(o.x - ox, 0, b.w - 1) end
        if k == "y" then return TOP + math.clamp(o.y - oy, 0, b.h - 1) end
        if k == "w" then return math.clamp(o.w, 1, b.w) end
        return math.clamp(o.h, 1, b.h)
    end
    local function timing(): string
        return if grown.value then "cell_open" elseif closing.value then "cell_close" else "placed"
    end

    -- The controls, with the pointer.
    local awake = g.signal(false)
    local sleeping: any = nil
    local function stir()
        if sleeping then sleeping:stop() end
        if not g.untracked(function() return awake.value end) then awake.value = true end
        sleeping = g.after(REST, function()
            sleeping = nil
            awake.value = false
        end)
    end

    local radius = look.round(look.radius_panel)
    local inner = look.within(INSET)
    -- The video playing, while one is: the foot pauses it.
    local playing = g.signal(nil :: any)

    -- A picture: its thumbnail until the picture itself is on the GPU.
    local function picture_of(e: any): any
        local p = (g :: any).picture {}
        p:open(e.path)
        g.effect(function()
            if p.state == "ready" and p.width > 0 and p.height > 0 then
                local w, h = p.width, p.height
                g.untracked(function() own.value = { w = w, h = h } end)
            end
        end)
        local thumb = g.computed(function(): string?
            return thumbnails:of(e.path, { size = "x-large", modified = e.modified, mime = e.mime })
        end)
        return g.box {
            overlay = true,
            attach = "corner",
            width = function() return inside().w end,
            height = function() return inside().h end,
            g.image {
                overlay = true,
                attach = "corner",
                present = function() return p.state ~= "ready" and thumb.value ~= nil end,
                width = function() return inside().w end,
                height = function() return inside().h end,
                radius = inner,
                fit = "contain",
                src = function() return thumb.value or "" end,
            },
            (g :: any).video {
                overlay = true,
                attach = "corner",
                present = function() return p.state == "ready" end,
                player = p,
                width = function() return inside().w end,
                height = function() return inside().h end,
                radius = inner,
                fit = "contain",
            },
            g.box {
                overlay = true,
                present = function() return p.state == "error" end,
                width = function() return inside().w end,
                height = function() return inside().h end,
                align = "center",
                justify = "center",
                g.icon { width = 96, height = 96, icon = icons.of(e, 96) },
            },
        }
    end

    -- A video, playing with its sound, round and round: its thumbnail
    -- until its first frame; the line at its foot is where it is, and a
    -- press or a drag along it goes there.
    local function video_of(e: any): any
        local player = (g :: any).player { src = e.path, playing = true, loop = true }
        -- Its pause is the foot's button: a press on the picture moves the
        -- glance.
        playing.value = player
        g.cleanup(function()
            if g.untracked(function() return playing.value end) == player then playing.value = nil end
        end)
        g.effect(function()
            local w, h = player.width, player.height
            if w > 0 and h > 0 then g.untracked(function() own.value = { w = w, h = h } end) end
        end)
        local thumb = g.computed(function(): string?
            return thumbnails:of(e.path, { size = "x-large", modified = e.modified, mime = e.mime })
        end)
        local function along(): number
            local d = player.duration
            return if d and d > 0 then math.clamp(player.position / d, 0, 1) else 0
        end
        local dragged = 0
        local function go(x: number)
            local d = g.untracked(function() return player.duration end)
            local w = g.untracked(inside).w
            if d and d > 0 then player:seek(math.clamp(x / w, 0, 1) * d, { exact = true }) end
        end
        return g.box {
            overlay = true,
            attach = "corner",
            width = function() return inside().w end,
            height = function() return inside().h end,
            g.image {
                overlay = true,
                attach = "corner",
                present = function() return player.frame == nil and thumb.value ~= nil end,
                width = function() return inside().w end,
                height = function() return inside().h end,
                radius = inner,
                fit = "contain",
                src = function() return thumb.value or "" end,
            },
            (g :: any).video {
                overlay = true,
                attach = "corner",
                player = player,
                width = function() return inside().w end,
                height = function() return inside().h end,
                radius = inner,
                fit = "contain",
            },
            g.box {
                id = "glance_line",
                overlay = true,
                attach = "corner",
                offset_y = function() return inside().h - 16 end,
                width = function() return inside().w end,
                height = 16,
                opacity = function() return if awake.value then 1 else 0 end,
                transition = { opacity = "ui_change" },
                on_press = function(button: number, x: number)
                    if button ~= 272 then return end
                    dragged = x
                    go(x)
                end,
                on_drag = function(dx: number)
                    dragged += dx
                    go(dragged)
                end,
                g.capsule {
                    overlay = true,
                    left = 16,
                    bottom = 6,
                    width = function() return inside().w - 32 end,
                    height = 2,
                    radius = look.round(1),
                    fill = look.line,
                },
                g.capsule {
                    overlay = true,
                    left = 16,
                    bottom = 6,
                    height = 2,
                    radius = look.round(1),
                    width = function() return math.max(2, (inside().w - 32) * along()) end,
                    fill = look.primary,
                },
            },
        }
    end

    local function other_of(e: any): any
        return g.box {
            overlay = true,
            attach = "corner",
            width = function() return inside().w end,
            height = function() return inside().h end,
            align = "center",
            justify = "center",
            g.icon { width = 128, height = 128, icon = icons.of(e, 128) },
        }
    end

    local function shown(e: any): any
        local kind = M.kind(e)
        if kind == "picture" then return picture_of(e) end
        if kind == "video" then return video_of(e) end
        return other_of(e)
    end

    -- Its name and what opens it, at its foot, with the pointer.
    local function foot(): any
        return g.box {
            overlay = true,
            attach = "corner",
            offset_x = 12,
            offset_y = function() return box().h - 12 - 22 - look.cell_height end,
            width = function() return box().w - 24 end,
            height = look.cell_height,
            direction = "row",
            align = "center",
            gap = 10,
            opacity = function() return if awake.value then 1 else 0 end,
            transition = { opacity = "ui_change" },
            g.capsule {
                height = look.cell_height,
                padding_x = 14,
                radius = look.round(look.cell_height / 2),
                align = "center",
                fill = look.glass_over,
                rim_top = look.rim,
                rim_bottom = look.line,
                g.text {
                    text = function() return if seen.value then seen.value.name else "" end,
                    max_width = function() return box().w - 24 - (look.cell_height + 10) * 2 - 28 end,
                    ellipsize = "middle",
                    color = look.text,
                    font = look.expressive,
                    size = look.font_text,
                },
            },
            g.box { grow = 1 },
            -- A video's pause, and its play again.
            g.capsule {
                id = "glance_play",
                role = "button",
                name = "Play or pause",
                present = function() return playing.value ~= nil end,
                width = look.cell_height,
                height = look.cell_height,
                radius = look.round(look.cell_height / 2),
                align = "center",
                justify = "center",
                fill = look.glass_over,
                rim_top = look.rim,
                rim_bottom = look.line,
                on_press = function() end,
                on_click = function(button: number)
                    local p = g.untracked(function() return playing.value end)
                    if button == 272 and p then p.playing = not g.untracked(function() return p.playing end) end
                end,
                g.box {
                    present = function() return playing.value ~= nil and playing.value.playing end,
                    ui.glyph("pause", 18),
                },
                g.box {
                    present = function() return playing.value ~= nil and not playing.value.playing end,
                    ui.glyph("play", 18),
                },
            },
            g.capsule {
                id = "glance_open",
                role = "button",
                name = "Open",
                width = look.cell_height,
                height = look.cell_height,
                radius = look.round(look.cell_height / 2),
                align = "center",
                justify = "center",
                fill = look.glass_over,
                rim_top = look.rim,
                rim_bottom = look.line,
                on_press = function() end,
                on_click = function(button: number)
                    if button == 272 then t.on_open() end
                end,
                -- Into the whole viewer: the app's own icon was a dark disc
                -- on the dark glass at this size.
                ui.glyph("expand", 18),
            },
        }
    end

    local popup = g.popup {
        anchor = "glance_anchor",
        side = "bottom",
        align = "center",
        gap = 0,
        grab = false,
        present = function() return there.value end,
        on_dismiss = function() M.open.value = false end,
        g.box {
            width = function() return box().w + SIDE * 2 end,
            height = function() return box().h + TOP + BOTTOM end,
            -- Dragged, it goes where the hand takes it.
            move_window = true,
            on_move = function() stir() end,
            on_hover = function(over: boolean) if over then stir() end end,
            g.capsule {
                id = "glance",
                name = "Glance",
                overlay = true,
                attach = "corner",
                offset_x = function() return if grown.value then SIDE else at("x") end,
                offset_y = function() return if grown.value then TOP else at("y") end,
                width = function() return if grown.value then box().w else at("w") end,
                height = function() return if grown.value then box().h else at("h") end,
                radius = radius,
                clip = true,
                opacity = function() return if grown.value then 1 else 0 end,
                fill = look.glass_over,
                rim_top = look.rim,
                rim_bottom = look.line,
                backdrop_blur = look.glass_blur,
                shadow = function() return if look.is_dark() then "#00000099" else "#0000004d" end,
                shadow_y = SHADOW_Y,
                shadow_blur = SHADOW_BLUR,
                transition = { offset_x = timing, offset_y = timing, width = timing, height = timing, opacity = timing },
                g.box {
                    overlay = true,
                    attach = "corner",
                    width = function() return box().w end,
                    height = function() return box().h end,
                    opacity = function() return if grown.value then 1 else 0 end,
                    transition = { opacity = function() return if grown.value then "content_in" else "content_out" end },
                    g.each {
                        overlay = true,
                        attach = "corner",
                        offset_x = INSET,
                        offset_y = INSET,
                        width = function() return inside().w end,
                        height = function() return inside().h end,
                        items = function(): { any } return if there.value and seen.value then { seen.value } else {} end,
                        key = function(e: any) return `{e.path}:{e.modified}` end,
                        row = function(e: () -> any) return shown(g.untracked(e)) end,
                    },
                    foot(),
                },
            },
        },
    }
    return anchor, popup
end

return M
