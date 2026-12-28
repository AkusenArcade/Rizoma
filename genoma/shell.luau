--!strict
-- Rizoma, a file manager (docs/plan.md). What changes a file is asked of
-- core/operations, and nowhere else.
--
--   genoma Rizoma/genoma                   (RIZOMA_FOLDER: where it opens)
--   genoma ipc rizoma open <folder>        (GENOMA_IPC names the socket)
local g = require("@genoma")
-- The app's own drawings, by name (ui/controls.luau's glyph: "icons/…").
g.icon_dir(g.dir)
local bin = require("core/bin")
local browser = require("core/browser")
local colours = require("core/colours")
local config = require("core/config")
local desktop = require("core/desktop")
local exchange = require("core/exchange")
local operations = require("core/operations")
local panes = require("core/panes")
local format = require("core/format")
local paths = require("core/paths")
local selection = require("core/selection")
local files = require("@genoma/files")
local mime = require("@genoma/mime")
local look = require("ui/look")
local ui = require("ui/controls")
local path_bar = require("ui/path_bar")
local sidebar = require("ui/sidebar")
local grid = require("ui/grid")
local list = require("ui/list")
local actions = require("ui/actions")
local drag_picture = require("ui/drag_picture")
local foot_field = require("ui/foot_field")
local jobs_cell = require("ui/jobs_cell")
local menu = require("ui/menu")
local rename = require("ui/rename")
local swatches = require("ui/swatches")
local tabs = require("ui/tabs")
local places = require("core/places")
local preview = require("ui/preview")
local glance = require("ui/glance")
local properties = require("ui/properties")
local compress_cell = require("ui/compress_cell")
local network = require("core/network")
local network_cell = require("ui/network_cell")
local archives = require("core/archives")
local view_cell = require("ui/view_cell")
local picker = require("core/picker")
require("core/portal")
-- Another program's Open dialog (core/portal): the window is shown only
-- while it is somebody's.
local dialog = desktop.mode == "portal" or desktop.mode == "pick"

local E, GAP, H = look.margin_edge, look.gap, look.cell_height
-- Narrower than this, the places float over the folder.
local WIDE = 800

local area = g.signal({ w = 1100, h = 700 })
local floating = g.signal(false)

local function pinned(): boolean return config.get("places") and area.value.w >= WIDE end
local function left(): number return if pinned() then E + sidebar.WIDTH + GAP else E end
-- What the folder and its preview share; with less than this, the preview
-- floats over the folder.
local SHARED = 660
-- Two panes side by side want this; with less, the one that has the keys is
-- alone.
local BESIDE, SEAM = 560, 25
local function across_all(): number return area.value.w - left() - E end
local peeking = g.signal(false)
local function roomy(): boolean return across_all() >= SHARED + (if panes.two() then 300 else 0) end
local function preview_pinned(): boolean return config.get("preview") and roomy() end
local function width(): number
    return math.max(120, across_all() - (if preview_pinned() then preview.WIDTH + GAP else 0))
end
-- The bar of the ways and the path, then the tabs where there are any, then
-- the panes.
local TABS = E + H + GAP - 2
local function top(): number return E + H + GAP + (if tabs.any() then tabs.HEIGHT + GAP - 2 else 0) end
-- The folder ends above what floats at the foot: nothing is read through it.
local function height(): number return math.max(80, area.value.h - top() - E - H - 8) end
local function beside(): boolean return panes.two() and width() >= BESIDE end
-- Where a pane is and how wide: nil while it is not seen.
local function pane_w(): number return if beside() then math.floor((width() - SEAM) / 2) else width() end
local function pane_x(p: any): number
    return left() + (if beside() and panes.shown()[2] == p then pane_w() + SEAM else 0)
end

g.watch(pinned, function(on: boolean) if on then floating.value = false end end)
g.watch(preview_pinned, function(on: boolean) if on then peeking.value = false end end)

sidebar.chose = function(path: string)
    floating.value = false
    browser.go(path)
end

-- ---- Filter -------------------------------------------------------------------------

-- Whether the keys are the field's: until one of what was found is chosen, and
-- again as soon as something is typed.
local function filter(text: string)
    browser.filter.value = text
    browser.typing.value = true
    if text ~= "" then browser.filtering.value = true end
end
local function stop_filtering()
    browser.filtering.value = false
    g.batch(function()
        browser.filter.value = ""
        browser.only.value = ""
    end)
end
g.watch(function() return browser.filtering.value end, function(on: boolean) if on then browser.typing.value = true end end)
-- The best guess stands ready for Return, until one is chosen instead: as more
-- is found it stays the first.
g.watch(function() return browser.filter.value .. "\0" .. browser.dir.count end, function()
    if g.untracked(function() return browser.filter.value end) == "" then return end
    local at = g.untracked(function() return browser.cursor.value end)
    local shown = g.untracked(function() return browser.index.value end)
    if shown == nil or at == browser.guessed then
        local first = g.untracked(function() return browser.dir:at(1) end)
        g.untracked(panes.active).guessed = if first then first.path else nil
        browser.stand(1)
    end
end)
g.watch(function() return browser.cursor.value end, function(at: string?)
    if at ~= nil and at ~= browser.guessed then browser.typing.value = false end
end)

-- ---- A new folder -------------------------------------------------------------------

local naming = g.signal(false)
local new_name = g.signal("")
local function new_folder()
    if g.untracked(browser.in_trash) then return end
    stop_filtering()
    new_name.value = operations.free_name("New folder")
    naming.value = true
end
actions.new_folder = new_folder
local function make_folder()
    local name = g.untracked(function() return new_name.value end)
    if files:check_name(name) then return end
    operations.make_folder(name, function() naming.value = false end)
end
g.watch(function() return browser.here.value end, function() naming.value = false end)
g.watch(function() return browser.filtering.value end, function(on: boolean) if on then naming.value = false end end)

-- ---- Keys ---------------------------------------------------------------------------

local function open_chosen()
    -- Another program's dialog: several files chosen are its answer.
    if g.untracked(picker.on) and g.untracked(selection.count) > 1 then
        local chosen: { string } = {}
        local folders = g.untracked(picker.directory)
        for _, e in g.untracked(function() return selection.entries() end) do
            if (e.dir == true) == folders then table.insert(chosen, e.path) end
        end
        picker.choose(chosen)
        return
    end
    if g.untracked(browser.in_trash) then
        operations.restore(selection.list())
        return
    end
    if g.untracked(selection.count) > 1 then
        browser.open_all(g.untracked(function() return selection.entries() end))
        return
    end
    local e = g.untracked(browser.selected)
    if e then browser.open(e) end
end

-- Return: what is asked is answered yes; else what is chosen opens.
local function enter()
    local notice = g.untracked(function() return browser.notice.value end)
    if notice and notice.act and not notice.passing then notice.act() else open_chosen() end
end

local function across(): number
    return if g.untracked(function() return config.get("view") end) == "grid"
        then g.untracked(function() return browser.view.columns.value end) else 1
end
local function page(): number
    if g.untracked(function() return config.get("view") end) == "grid" then
        return g.untracked(function() return browser.view.columns.value * browser.view.rows.value end)
    end
    return math.max(1, math.floor((g.untracked(height) - list.head) / list.row_height) - 1)
end

-- The keys that walk: with shift the selection reaches to where they come,
-- with ctrl it stays as it is.
local function moved(name: string, mods: any, aside: boolean): boolean
    local how: browser.How = if mods.shift then "extend" elseif mods.ctrl then "keep" else "only"
    if name == "Down" then browser.move(across(), how)
    elseif name == "Up" then browser.move(-across(), how)
    elseif name == "Next" then browser.move(page(), how)
    elseif name == "Prior" then browser.move(-page(), how)
    elseif not aside then return false
    elseif name == "Left" then browser.move(-1, how)
    elseif name == "Right" then browser.move(1, how)
    elseif name == "Home" then browser.stand(1, how)
    elseif name == "End" then browser.stand(g.untracked(function() return browser.dir.count end), how)
    else return false end
    return true
end

local function toggle(key: string)
    config.set(key, not g.untracked(function() return config.get(key) end))
end

local function toggle_places()
    if g.untracked(function() return area.value.w end) >= WIDE then
        toggle("places")
    else
        floating.value = not g.untracked(function() return floating.value end)
    end
end

local function toggle_panes()
    if g.untracked(panes.two) then panes.join() else panes.split() end
end

-- The window goes with its last tab; what is being done to files would stop
-- half way, so it is asked.
local function quit()
    if #g.untracked(function() return files.jobs end) == 0 then
        g.quit()
        return
    end
    browser.say {
        text = "Something is still being done to files. Stop it and close?",
        label = "Close",
        act = function()
            for _, j in g.untracked(function() return files.jobs end) do files:cancel(j.id) end
            g.after(0.4, g.quit)
        end,
    }
end
local function close_tab()
    if not panes.close() then quit() end
end

local function toggle_preview()
    if g.untracked(roomy) then
        toggle("preview")
    else
        peeking.value = not g.untracked(function() return peeking.value end)
    end
end

-- Space: a glance at the picture or the video stood on, or away with it.
local function toggle_glance()
    if g.untracked(function() return glance.open.value end) then
        glance.open.value = false
    elseif glance.kind(g.untracked(browser.selected)) ~= nil then
        glance.open.value = true
    end
end

local function escape()
    if g.untracked(function() return glance.open.value end) then
        glance.open.value = false
    elseif g.untracked(function() return naming.value end) then
        naming.value = false
    elseif g.untracked(function() return jobs_cell.open.value end) and g.untracked(jobs_cell.quiet) then
        jobs_cell.open.value = false
    elseif g.untracked(function() return view_cell.open.value end) then
        view_cell.open.value = false
    elseif g.untracked(function() return peeking.value end) then
        peeking.value = false
    elseif g.untracked(function() return floating.value end) then
        floating.value = false
    elseif g.untracked(function() return browser.notice.value end) ~= nil then
        browser.say(nil)
    elseif g.untracked(function() return browser.filtering.value or browser.looking() end) then
        stop_filtering()
    elseif g.untracked(picker.on) then
        picker.cancel()
    else
        browser.leave()
    end
end

-- The folder read again: another machine tells nobody when one changes.
local function refresh()
    browser.dir:reload()
    network.look_again(g.untracked(function() return browser.here.value end))
end
actions.refresh = refresh

-- Set below, where what is stood on is known.
local properties_asked = function() end

-- Every key the window is given; while a field has them, those it leaves
-- (Escape, the arrows up and down, the commands).
local function key(name: string, text: string?, mods: any)
    if mods.logo then return end
    if g.untracked(menu.is_open) then
        menu.key(name)
        return
    end
    if g.untracked(properties.is_open) then
        if name == "Escape" or name == "Return" or name == "space" then properties.close() end
        return
    end
    if g.untracked(compress_cell.is_open) then
        compress_cell.key(name)
        return
    end
    if g.untracked(network_cell.is_open) then
        network_cell.key(name)
        return
    end
    -- A locked archive's password is being typed: its field has the keys.
    if g.untracked(jobs_cell.typing) then return end
    if g.untracked(function() return sidebar.naming.value end) ~= nil then
        if name == "Escape" then sidebar.naming.value = nil end
        return
    end
    if g.untracked(function() return operations.renaming.value end) ~= nil then
        if name == "Escape" then operations.stop_renaming() end
        return
    end
    if g.untracked(function() return path_bar.editing.value end) then
        path_bar.key(name)
        return
    end
    if g.untracked(function() return naming.value end) and name ~= "Escape" then return end
    if mods.ctrl then
        local letter = string.lower(name)
        if letter == "h" then toggle("hidden")
        elseif letter == "l" then path_bar.editing.value = true
        elseif letter == "t" then panes.new_tab()
        elseif letter == "w" then close_tab()
        elseif name == "Tab" then panes.step(1)
        elseif name == "ISO_Left_Tab" then panes.step(-1)
        elseif name == "Next" or name == "Prior" then
            local by = if name == "Next" then 1 else -1
            if mods.shift then
                local at = table.find(g.untracked(function() return panes.tabs.value end), g.untracked(function() return panes.tab.value end)) or 1
                panes.move(g.untracked(function() return panes.tab.value end), at + by)
            else
                panes.step(by)
            end
        elseif letter == "f" then
            browser.filtering.value = true
            browser.typing.value = true
        elseif letter == "r" then refresh()
        elseif name == "1" then config.set("view", "grid")
        elseif name == "2" then config.set("view", "list")
        elseif letter == "a" then selection.all()
        elseif letter == "i" and mods.shift then selection.invert()
        elseif letter == "c" then exchange.copy()
        elseif letter == "x" then exchange.cut()
        elseif letter == "d" then
            local e = if g.untracked(selection.count) == 1 then g.untracked(browser.selected) else nil
            places.add(if e and e.dir and not e.deleted then e.path else g.untracked(function() return browser.here.value end))
        elseif letter == "v" then operations.paste()
        elseif letter == "z" then operations.undo_last()
        elseif letter == "n" and mods.shift then new_folder()
        elseif name == "space" then
            local at = g.untracked(function() return browser.cursor.value end)
            if at then selection.toggle(at) end
        else moved(name, mods, true)
        end
        return
    end
    if mods.alt then
        if name == "Left" then browser.back()
        elseif name == "Right" then browser.forward()
        elseif name == "Up" then browser.up()
        elseif name == "Down" then open_chosen()
        elseif name == "Home" then browser.go("~")
        elseif name == "Return" or name == "KP_Enter" then properties_asked()
        elseif string.match(name, "^[0-9]$") then
            -- Alt and a figure: that colour; 0, none.
            local c = colours.list[tonumber(name) :: number]
            if c or name == "0" then operations.colour(selection.list(), if c then c.key else nil) end
        end
        return
    end
    if moved(name, mods, true) then return end
    if name == "Tab" or name == "ISO_Left_Tab" then
        panes.swap()
        return
    end
    if name == "Return" or name == "KP_Enter" then
        glance.open.value = false
        enter()
    elseif name == "BackSpace" then
        local typed = g.untracked(function() return browser.filter.value end)
        if typed ~= "" then
            -- Back to what was typed, one letter shorter.
            local last = utf8.offset(typed, -1) or #typed
            filter(string.sub(typed, 1, last - 1))
        elseif g.untracked(function() return browser.filtering.value end) then stop_filtering()
        else browser.up() end
    elseif name == "Escape" then escape()
    elseif name == "F2" then
        local e = g.untracked(browser.selected)
        if e and g.untracked(selection.count) < 2 then operations.rename(e) end
    elseif name == "Delete" or name == "KP_Delete" then
        local list = selection.list()
        if mods.shift or g.untracked(browser.in_trash) then operations.delete(list) else operations.throw(list) end
    elseif name == "F4" then
        browser.terminal(g.untracked(function() return browser.here.value end))
    elseif name == "Menu" or (name == "F10" and mods.shift) then
        local e = g.untracked(browser.selected)
        if e then actions.on_entry(e, true) else actions.on_ground(true) end
    elseif name == "F5" then refresh()
    elseif name == "F3" then toggle_panes()
    elseif name == "F6" then operations.across(if mods.shift then "copy" else "move")
    elseif name == "F9" then toggle_places()
    elseif name == "space" then toggle_glance()
    elseif name == "XF86Back" then browser.back()
    elseif name == "XF86Forward" then browser.forward()
    elseif text and #text > 0 and string.match(text, "^[^%c ]") then
        -- Typed over the folder, a name is looked for in it.
        filter(g.untracked(function() return browser.filter.value end) .. text)
    end
end

-- ---- The folder ---------------------------------------------------------------------

-- Each folder is another one: it starts from its top, and comes in.
local function folder(pane: any): any
    local in_now = g.signal(false)
    g.after(0, function() in_now.value = true end)
    local view = g.untracked(function() return config.get("view") end)
    return g.box {
        width = pane_w,
        height = height,
        opacity = function() return if in_now.value then 1 else 0 end,
        offset_y = function() return if in_now.value then 0 else 4 end,
        transition = { opacity = "folder_in", offset_y = "folder_in" },
        if view == "grid" then grid.new(pane, pane_w, height) else list.new(pane, pane_w, height),
    }
end

-- Why there is nothing to see, when there is nothing.
local WORDS = { ["not found"] = "This folder is not there", ["permission denied"] = "This folder is not yours to read", ["not a folder"] = "This is not a folder" }
local function empty_text(pane: any): string
    local why = pane.dir.error
    if why then return (WORDS :: any)[why] or `This folder cannot be read: {why}` end
    if pane.dir.count > 0 or pane.dir.loading then return "" end
    if pane.in_trash() and pane.filter.value == "" then return "The trash is empty" end
    if pane.looking() then
        if pane.dir.searching then return "Looking in the folders below" end
        return if pane.only.value ~= "" then "Nothing of that colour" else "Nothing by that name"
    end
    if pane.dir.total > 0 then return "Only hidden files" end
    return "Nothing here"
end

-- A pane: its folder, and the ground it stands on.
-- Dragged from here, it is here already.
local function own_ground(pane: any): boolean
    local o = exchange.over.value
    if o == nil or not o.own then return false end
    for _, p in g.untracked(exchange.carried) do
        if paths.parent(p) ~= pane.here.value then return false end
    end
    return true
end
local function pane_node(item: () -> any, _: any): any
    local pane = g.untracked(item)
    local function seen(): boolean
        if table.find(panes.shown(), pane) == nil then return false end
        return beside() or panes.active() == pane
    end
    local function aside(): boolean return beside() and panes.active() ~= pane end
    return g.box(exchange.target({
        present = seen,
        overlay = true,
        attach = "corner",
        offset_x = function() return pane_x(pane) end,
        offset_y = top,
        width = pane_w,
        height = height,
        -- The one the keys are not in stands back.
        opacity = function() return if aside() then 0.6 else 1 end,
        transition = { offset_x = "cell_open", offset_y = "cell_open", opacity = "ui_change" },
        -- A press beside the entries stands on none.
        on_press = function() panes.focus(pane) end,
        on_click = function(button: number)
            if button == 272 then pane.leave()
            elseif button == 273 then
                pane.leave()
                actions.on_ground()
            elseif button == 275 then pane.back()
            elseif button == 276 then pane.forward()
            end
        end,
        g.each {
            direction = "column",
            items = function(): { string }
                local view = config.get("view")
                return { `{view}:{if view == "grid" then config.get("icon") else 0}:{pane.dir.path}` }
            end,
            key = function(k: string) return k end,
            row = function(_) return folder(pane) end,
        },
        g.box {
            present = function() return empty_text(pane) ~= "" end,
            overlay = true,
            attach = "center",
            g.text {
                text = function() return empty_text(pane) end,
                color = look.text_faint,
                font = look.expressive,
                size = look.font_label,
                italic = true,
            },
        },
        -- What is let go here goes into this folder.
        g.capsule {
            overlay = true,
            attach = "corner",
            present = function() return exchange.welcome(`pane:{pane.id}`, pane.here.value) and not own_ground(pane) end,
            width = pane_w,
            height = height,
            radius = look.round(14),
            fill = function() return g.colour.alpha(look.primary(), 0.06) end,
            rim_top = look.primary,
            rim_bottom = look.primary,
        },
    }, `pane:{pane.id}`, function() return pane.here.value end))
end

-- Those of every tab, so one gone back to is as it was left.
local content = g.each {
    overlay = true,
    attach = "corner",
    items = function(): { any }
        local out: { any } = {}
        for _, t in panes.tabs.value do
            for _, p in t.panes.value do table.insert(out, p) end
        end
        return out
    end,
    key = function(p: any) return p.id end,
    row = pane_node,
}

-- Between two.
local seam = g.capsule {
    overlay = true,
    attach = "corner",
    present = beside,
    offset_x = function() return left() + pane_w() + SEAM / 2 end,
    offset_y = top,
    width = 1,
    height = height,
    crisp = true,
    radius = 0,
    fill = function() return g.colour.alpha(look.line(), 0.8) end,
    rim_top = look.CLEAR,
    rim_bottom = look.CLEAR,
    transition = { offset_y = "cell_open" },
}

local tab_row = g.box {
    overlay = true,
    attach = "corner",
    offset_x = left,
    offset_y = TABS,
    transition = { offset_x = "cell_open" },
    tabs.new(function() return area.value.w - left() - E end),
}

-- ---- Above it -----------------------------------------------------------------------

local function places_button_shown(): boolean return not pinned() end
local function bar_x(): number return left() + (if places_button_shown() then H + 8 else 0) end
local NAV = look.action_height
local nav_w = NAV * 3 + 6 * 2
local function path_x(): number return bar_x() + nav_w + GAP end
-- At the window's corner, after the path.
local function path_w(): number return math.max(120, area.value.w - path_x() - E - NAV - GAP) end

local header = g.box {
    overlay = true,
    attach = "corner",
    offset_x = left,
    offset_y = E,
    height = H,
    direction = "row",
    align = "center",
    gap = GAP,
    transition = { offset_x = "cell_open" },
    ui.round {
        id = "places-button",
        name = "Places",
        glyph = "places",
        present = places_button_shown,
        lit = function() return floating.value end,
        on_click = toggle_places,
    },
    g.box {
        direction = "row",
        align = "center",
        gap = 6,
        ui.action { id = "back", name = "Back", glyph = "chevron-left", disabled = function() return not browser.can_back() end, on_click = browser.back },
        ui.action { id = "forward", name = "Forward", glyph = "chevron-right", disabled = function() return not browser.can_forward() end, on_click = browser.forward },
        ui.action { id = "up", name = "Up", glyph = "chevron-up", disabled = function() return not browser.can_up() end, on_click = browser.up },
    },
    path_bar.new(path_w),
}
local refresh_button = g.box {
    overlay = true,
    attach = "corner",
    offset_x = function() return area.value.w - E - NAV end,
    offset_y = E,
    height = H,
    align = "center",
    direction = "row",
    ui.action {
        id = "refresh",
        name = "Refresh",
        glyph = "refresh",
        -- Lit while it is being read: over a network that takes its time.
        lit = function() return network.can and browser.dir.refreshing == true end,
        on_click = refresh,
    },
}

-- ---- Below it: what is stood on, what has to be said, the filter --------------------

-- The foot: on the left what does something, then what there is to say; on
-- the right the cell that says how folders are shown.
local FIELD = 240
-- Beside the field, the colours: one pressed shows only what is marked so.
local COLOURS = swatches.width(#colours.list) + 24
local colours_least: () -> number
local function colours_shown(): boolean
    return browser.filtering.value and not browser.in_trash() and width() > colours_least()
end
-- What the cells on the right take.
local function right_w(): number return if jobs_cell.there.value then H * 2 + 8 else H end
-- A question needs the room its answers take.
local function asking(): boolean return browser.notice.value ~= nil and browser.notice.value.act ~= nil and not browser.notice.value.passing end
-- Another program's dialog: what it adds at the right: the filter, the
-- choices, the name, CANCEL and the accept button.
-- What is saved is called, in the dialog's bar.
local NAME_W = 220
-- A button of the bar, and the gap before it.
local function chip_w(label: string): number return math.ceil(foot_field.word(label)) + 28 + 8 end
-- CANCEL and the accept button: never left out.
local function answers_w(): number return chip_w("Cancel") + chip_w(picker.accept_label()) - 8 end
-- The filter's button with its whole name; 0 where there is nothing to pick.
local function kind_w(): number
    local filters = picker.filters()
    if #filters < 2 then return 0 end
    local f = filters[picker.filter.value or 0]
    return chip_w(if f then f.name else "")
end
-- The bar with all of it, room or not.
local function picker_whole(): number
    if not picker.on() or asking() then return 0 end
    return answers_w() + kind_w() + (if #picker.choices() > 0 then chip_w("Options") else 0) + (if picker.saving() then NAME_W + 8 else 0)
end
local function wordless(): boolean
    return width() < (if asking() then 1000 else 700) + (if browser.filtering.value then COLOURS + 60 else 0) + math.max(0, picker_whole() - 200)
end
-- The ones that make something new lose their words first.
local function brief(): boolean
    return width() < (if asking() then 1300 else 1000) + (if browser.filtering.value then COLOURS + 60 else 0) + math.max(0, picker_whole() - 200)
end
local function button_w(label: string, new: boolean?): number return foot_field.width(label, if new then brief() else wordless()) end
-- In a dialog the answers come before the colours.
function colours_least(): number
    if not picker.on() then return 520 end
    return math.max(520, right_w() + GAP * 2 + answers_w() + (look.action_height + 8) * 2 + FIELD + 8 + COLOURS)
end
local function field_w(): number
    local answers = if picker.on() and not asking() then answers_w() else 0
    return math.min(FIELD, math.max(120, width() - right_w() - GAP * 2 - answers - (look.action_height + 8) * (if picker.on() then 2 else 4)))
end
-- What the buttons on the left take, one of them a field perhaps.
local function left_w(): number
    return (if browser.filtering.value then field_w() else button_w("Filter")) + 8 + (if colours_shown() then COLOURS + 8 else 0) + button_w("Preview") + 8
        + (if picker.on() then 0 else button_w("Two panes") + 8)
        + (if browser.in_trash() then button_w("Put back") + 8 + button_w("Empty")
            elseif naming.value then field_w() else button_w("New folder", true))
        + (if tabs.any() or picker.on() then 0 else 8 + button_w("New tab", true))
end
-- What of the dialog's bar there is room for beside them: a field opened on
-- the left takes its room from the filter's button, which is cut short, then
-- goes with the rest until the field closes.
local LEAST, NAME_LEAST = 96, 96
type Bar = { sum: number, name: number, options: boolean, kind: number }
-- A field that closes keeps its room until it is a button again.
local field_there = g.signal(false)
local field_gone: any = nil
g.watch(function() return browser.filtering.value or naming.value end, function(on: boolean)
    if field_gone then field_gone:stop() end
    field_gone = nil
    if on then
        field_there.value = true
    else
        field_gone = g.after(look.CLOSE, function() field_there.value = false end)
    end
end)
local picker_bar_fits = g.computed(function(): Bar
    if not picker.on() or asking() then return { sum = 0, name = 0, options = false, kind = 0 } end
    local field = browser.filtering.value or naming.value or field_there.value
    local left_now = left_w()
    if field and not (browser.filtering.value or naming.value) then
        left_now += field_w() - look.action_height
    end
    local room = width() - right_w() - GAP * 2 - left_now
    local sum = answers_w()
    local function fits(w: number): boolean
        if w == 0 or (field and sum + w > room) then return false end
        sum += w
        return true
    end
    local kind = kind_w()
    local option_w = if #picker.choices() > 0 then chip_w("Options") else 0
    -- The name saved gives way first, down to its least.
    local name = 0
    if picker.saving() then
        name = math.clamp(room - sum - option_w - (if field then 0 else math.min(kind, LEAST)) - 8, NAME_LEAST, NAME_W)
        if not fits(name + 8) then name = 0 end
    end
    local options = sum + option_w <= room and fits(option_w)
    if kind > 0 then
        kind = math.min(kind, math.max(room - sum, 0))
        if kind < LEAST and kind < kind_w() then kind = 0 end
        sum += kind
    end
    return { sum = sum, name = name, options = options, kind = kind }
end)
local function picker_w(): number return picker_bar_fits.value.sum end
local function foot_room(): number
    local used = left_w() + GAP + (if picker_w() > 0 then picker_w() + GAP else 0)
    return math.max(120, width() - right_w() - GAP - used)
end

-- FILTER and NEW FOLDER, which become the fields they open.
local filter_button = foot_field.new {
    id = "filter",
    label = "Filter",
    glyph = "search",
    open = function() return browser.filtering.value end,
    on_open = function() browser.filtering.value = true end,
    bare = wordless,
    room = field_w,
    placeholder = "Here and below",
    stop = "Stop filtering",
    focused = function() return browser.typing.value and not path_bar.editing.value and operations.renaming.value == nil and sidebar.naming.value == nil and not properties.is_open() and not compress_cell.is_open() and not network_cell.is_open() and not jobs_cell.typing() and not menu.is_open() end,
    on_take = function() browser.typing.value = true end,
    text = function() return browser.filter.value end,
    on_change = function(text: string) browser.filter.value = text end,
    on_submit = enter,
    on_stop = stop_filtering,
}
local colour_filter = g.capsule {
    id = "colours",
    role = "group",
    name = "Colours",
    width = function() return if colours_shown() then COLOURS else 0 end,
    present = colours_shown,
    height = look.action_height,
    radius = look.round(look.action_height / 2),
    direction = "row",
    align = "center",
    justify = "center",
    fill = look.glass,
    rim_top = look.node,
    rim_bottom = look.node,
    on_press = function() end,
    on_click = function() end,
    swatches.new {
        id = "only",
        chosen = function() return browser.only.value end,
        on_pick = function(key: string?)
            local was = g.untracked(function() return browser.only.value end)
            browser.only.value = if key == nil or key == was then "" else key
        end,
    },
}
local naming_button = foot_field.new {
    id = "new-folder",
    label = "New folder",
    glyph = "new-folder",
    dashed = true,
    open = function() return naming.value end,
    on_open = new_folder,
    bare = brief,
    room = field_w,
    placeholder = "Its name",
    stop = "No new folder",
    select = "all",
    focused = function() return not path_bar.editing.value and operations.renaming.value == nil and sidebar.naming.value == nil and not properties.is_open() and not compress_cell.is_open() and not network_cell.is_open() and not jobs_cell.typing() and not menu.is_open() end,
    wrong = function() return files:check_name(new_name.value) ~= nil end,
    text = function() return new_name.value end,
    on_change = function(text: string) new_name.value = text end,
    on_submit = function() make_folder() end,
    on_stop = function() naming.value = false end,
}

local function said(): (string, string)
    local n = selection.count()
    if n < 2 and browser.looking() and (browser.dir.searching or browser.dir.capped) then
        local found = browser.dir.count
        return if browser.dir.searching then "Looking in the folders below" else "The first of many", if found > 0 then `{found} found` else ""
    end
    if n > 1 and not (preview_pinned() or peeking.value) then
        local sum = selection.sum.value
        return `{n} selected`, if sum.bytes and sum.files > 0 then format.size(sum.bytes) else ""
    end
    local e = browser.selected()
    -- The list says it in its columns, the preview in its own words.
    if e == nil or config.get("view") ~= "grid" or preview_pinned() or peeking.value then return "", "" end
    local kind = mime:description(e.mime)
    if e.dir then return e.name, format.moment(e.modified) end
    return e.name .. " — " .. kind, `{format.size(e.size)}   {format.moment(e.modified)}`
end

local function pill(present: () -> boolean, ...: any): any
    return g.capsule {
        present = present,
        height = H,
        radius = look.round(H / 2),
        padding_x = 18,
        direction = "row",
        align = "center",
        gap = 14,
        fill = look.glass_over,
        rim_top = look.rim,
        rim_bottom = look.line,
        backdrop_blur = look.glass_blur,
        on_press = function() end,
        on_click = function() end,
        ...,
    }
end

local function notice_button(kind: string, passing: boolean): any
    return ui.action {
        id = "notice-yes-" .. kind,
        name = "Do it",
        kind = kind,
        present = function()
            local n = browser.notice.value
            return n ~= nil and (n.passing == true) == passing
        end,
        label = function() return if browser.notice.value then browser.notice.value.label or "" else "" end,
        on_click = function()
            local n = g.untracked(function() return browser.notice.value end)
            if n and n.act then n.act() end
        end,
    }
end

local foot = g.box {
    overlay = true,
    attach = "corner",
    offset_x = left,
    offset_y = function() return area.value.h - E - H end,
    height = H,
    direction = "row",
    align = "center",
    gap = GAP,
    transition = { offset_x = "cell_open" },
    g.box {
        direction = "row",
        align = "center",
        gap = 8,
        filter_button,
        colour_filter,
        ui.action {
            id = "preview-button",
            label = "Preview",
            glyph = "preview",
            bare = wordless,
            lit = function() return preview_pinned() or peeking.value end,
            on_click = toggle_preview,
        },
        ui.action {
            id = "panes-button",
            label = "Two panes",
            glyph = "panes",
            bare = wordless,
            present = function() return not picker.on() end,
            lit = panes.two,
            on_click = toggle_panes,
        },
        g.box { present = function() return not browser.in_trash() end, naming_button },

        ui.action {
            id = "restore",
            label = "Put back",
            glyph = "restore",
            bare = wordless,
            present = browser.in_trash,
            disabled = function() return selection.count() == 0 end,
            on_click = function() operations.restore(selection.list()) end,
        },
        ui.action {
            id = "empty",
            label = "Empty",
            glyph = "trash",
            bare = wordless,
            present = browser.in_trash,
            disabled = function() return bin.count() == 0 end,
            on_click = operations.empty,
        },
        -- Where there are tabs, their row has it.
        ui.action {
            id = "first-tab",
            label = "New tab",
            glyph = "new-tab",
            kind = "dashed",
            bare = brief,
            present = function() return not tabs.any() and not picker.on() end,
            on_click = function() panes.new_tab() end,
        },
    },
    pill(
        function() return browser.notice.value ~= nil end,
        g.text {
            text = function() return if browser.notice.value then browser.notice.value.text else "" end,
            max_width = function() return math.max(60, foot_room() - (if asking() then 218 elseif browser.notice.value and browser.notice.value.act then 140 else 40)) end,
            ellipsize = "middle",
            color = look.text,
            font = look.expressive,
            size = look.font_label,
        },
        g.box {
            present = function() return browser.notice.value ~= nil and browser.notice.value.act ~= nil end,
            direction = "row",
            align = "center",
            gap = 8,
            ui.action {
                id = "notice-no",
                label = "Cancel",
                present = asking,
                on_click = function() browser.say(nil) end,
            },
            -- What is asked stands out, and Return is it; what is only offered
            -- does not.
            notice_button("filled", false),
            notice_button("outline", true),
        }
    ),
    pill(
        function()
            local name = said()
            return name ~= "" and browser.notice.value == nil and foot_room() > 180
        end,
        g.text {
            text = function() return (said()) end,
            max_width = function()
                local _, figures = said()
                local w = if foot_room() > 380 and figures ~= ""
                    then g.text_width { text = figures, font = look.technical(), size = look.font_meta } + 16 else 0
                return math.max(100, foot_room() - 40 - w)
            end,
            ellipsize = "middle",
            color = look.text,
            font = look.expressive,
            size = look.font_label,
        },
        g.text {
            present = function() return foot_room() > 380 end,
            text = function()
                local _, figures = said()
                return figures
            end,
            color = look.text_muted,
            font = look.technical,
            size = look.font_meta,
            tabular = true,
        }
    ),
}

-- Where what is stood on is drawn in the window, while it is in view.
local function named_at(): any
    local r = operations.renaming.value
    local i = if r then browser.dir:index(r.path) else nil
    if i == nil then return nil end
    local p = panes.active()
    local n = if config.get("view") == "grid" then grid.name_rect(p, i) else list.name_rect(p, i, pane_w())
    if n == nil then return nil end
    n.x += pane_x(p)
    n.y += top()
    return n
end

local function stood_at(): any
    local i = browser.index.value
    if i == nil then return nil end
    local p = panes.active()
    local r = if config.get("view") == "grid" then grid.rect(p, i) else list.rect(p, i, pane_w())
    if r.y + r.h < 0 or r.y > height() then return nil end
    return { x = pane_x(p) + r.x, y = top() + r.y, w = r.w, h = r.h }
end

-- The menu, asked for by key, at what is stood on.
actions.at = function(items: any)
    local at = g.untracked(stood_at)
    if at then
        menu.open(items, at.x + at.w / 2, at.y + at.h / 2)
    else
        menu.open(items, g.untracked(left) + 24, g.untracked(top) + 24)
    end
end

-- What there is to know of some paths: from the one stood on, when it is among
-- them.
actions.properties = function(list: { string })
    local e = if #list == 1 then g.untracked(function(): any
        local i = browser.dir:index(list[1])
        if i then return browser.dir:at(i) end
        -- A folder that is not listed: the one shown, a place.
        local path = list[1]
        return {
            name = paths.called(path),
            path = path,
            dir = true,
            link = false,
            broken = false,
            hidden = false,
            size = 0,
            modified = 0,
            mime = "inode/directory",
        }
    end) else nil
    local at = g.untracked(stood_at)
    local a = g.untracked(function() return area.value end)
    properties.open(list, e, if at and selection.has(list[1]) then at else { x = a.w / 2 - 40, y = a.h / 2 - 40, w = 80, h = 80 })
end
-- How some entries are compressed: from the one stood on, when it is among
-- them.
actions.compress = function(entries: { any })
    if #entries == 0 then return end
    local at = g.untracked(stood_at)
    local a = g.untracked(function() return area.value end)
    compress_cell.open(entries, if at and selection.has(entries[1].path) then at else { x = a.w / 2 - 40, y = a.h / 2 - 40, w = 80, h = 80 })
end
properties_asked = function()
    if g.untracked(browser.in_trash) then return end
    local list = selection.list()
    actions.properties(if #list > 0 then list else { g.untracked(function() return browser.here.value end) })
end

local glance_anchor, glance_popup = glance.new {
    area = function() return area.value end,
    origin = stood_at,
    on_open = function()
        glance.open.value = false
        open_chosen()
    end,
}

local preview_pane = preview.new {
    pinned = preview_pinned,
    open = function() return peeking.value end,
    width = function() return math.min(preview.WIDTH, area.value.w - E * 2) end,
    -- Floating, on the side the entry is not: what is stood on stays seen.
    x = function()
        local right = area.value.w - E - math.min(preview.WIDTH, area.value.w - E * 2)
        if preview_pinned() then return right end
        local o = stood_at()
        return if o and o.x + o.w / 2 > area.value.w / 2 then E else right
    end,
    y = top,
    height = height,
    origin = stood_at,
}

-- A press beside the floating places puts them away.
local outside = g.box {
    overlay = true,
    attach = "corner",
    present = function() return floating.value end,
    offset_y = E + H + GAP / 2,
    width = function() return area.value.w end,
    height = function() return area.value.h end,
    on_press = function() end,
    on_click = function() floating.value = false end,
}

-- What is asked to be shown: the folders, or what is in them chosen, each
-- folder a tab; the first one here.
local function show_here(mode: string, list: { string })
    local order: { string } = {}
    local by: { [string]: { string } } = {}
    for _, p in list do
        local at = if mode == "open" then p else (paths.parent(p) or "/")
        -- An archive given to open is extracted beside itself, its folder
        -- shown: what Rizoma does to one opened inside it.
        if mode == "open" and archives.is_path(p) then
            at = paths.parent(p) or "/"
            archives.extract({ p })
        end
        if by[at] == nil then
            by[at] = {}
            table.insert(order, at)
        end
        table.insert(by[at], p)
    end
    for i, at in order do
        if i > 1 then panes.new_tab(at) else browser.go(at) end
        if mode ~= "open" then operations.arrive(by[at]) end
    end
    if mode == "properties" then
        -- Once the folder is there to grow from.
        g.after(0.4, function() actions.properties(list) end)
    end
end
desktop.show = show_here
if #desktop.asked > 0 and (desktop.mode == "select" or desktop.mode == "properties") then
    g.after(0, function() show_here(desktop.mode, desktop.asked) end)
end

-- ---- From outside -------------------------------------------------------------------

g.ipc("rizoma", {
    open = function(...: string): string
        local path = table.concat({ ... }, " ")
        browser.go(if path == "" then "~" else path)
        return "ok"
    end,
    -- The folder around a path, standing on it.
    select = function(...: string): string
        local path = paths.expand(table.concat({ ... }, " "))
        browser.go(paths.parent(path) or "/", path)
        browser.cursor.value = path
        selection.only(path)
        return "ok"
    end,
    here = function(): string return g.untracked(function() return browser.here.value end) end,
    back = function(): string browser.back() return "ok" end,
    forward = function(): string browser.forward() return "ok" end,
    up = function(): string browser.up() return "ok" end,
    stand = function(place: string): string browser.stand(tonumber(place) or 1) return "ok" end,
    activate = function(): string open_chosen() return "ok" end,
    -- Space's glance at what is stood on.
    glance = function(): string toggle_glance() return "ok" end,
    -- Another program's dialog: its accept button, and its Cancel.
    accept = function(): string
        if not g.untracked(picker.on) then return "no dialog" end
        actions.accept()
        return "ok"
    end,
    cancel = function(): string picker.cancel() return "ok" end,
    -- The dialog's filter, by its place; one of its choices.
    kind = function(n: string): string
        local i = tonumber(n)
        if i == nil or g.untracked(picker.filters)[i] == nil then return "no such filter" end
        picker.filter.value = i
        return "ok"
    end,
    option = function(id: string, value: string): string
        picker.choose_option(id, value)
        return "ok"
    end,
    -- What is asked answered yes.
    yes = function(): string
        local n = g.untracked(function() return browser.notice.value end)
        if n == nil or n.act == nil then return "nothing asked" end
        n.act()
        return "ok"
    end,
    -- The names shown, in order.
    listed = function(): string
        return g.untracked(function()
            local out: { string } = {}
            for i = 1, browser.dir.count do
                local e = browser.dir:at(i)
                if e then table.insert(out, e.name) end
            end
            return table.concat(out, " ")
        end)
    end,
    set = function(name: string, value: string): string
        local v: any = value
        if value == "true" or value == "false" then v = value == "true" elseif tonumber(value) then v = tonumber(value) end
        config.set(name, v)
        return "ok"
    end,
    tab = function(...: string): string
        local path = table.concat({ ... }, " ")
        panes.new_tab(if path == "" then nil else paths.expand(path))
        return "ok"
    end,
    panes = function(path: string?): string
        if g.untracked(panes.two) then panes.join() else panes.split(path) end
        return "ok"
    end,
    tabs = function(): string
        return g.untracked(function(): string
            local out: { string } = {}
            for _, t in panes.tabs.value do
                local list: { string } = {}
                for i, p in t.panes.value do table.insert(list, (if t.at.value == i then "*" else "") .. paths.called(p.here.value)) end
                table.insert(out, (if panes.tab.value == t then "> " else "  ") .. table.concat(list, " | "))
            end
            return table.concat(out, "\n")
        end)
    end,
    find = function(...: string): string filter(table.concat({ ... }, " ")) return "ok" end,
    only = function(key: string?): string
        browser.filtering.value = true
        browser.only.value = key or ""
        return "ok"
    end,
    count = function(): string return tostring(g.untracked(function() return browser.dir.count end)) end,
    searching = function(): string return tostring(g.untracked(function() return browser.dir.searching end)) end,
    key = function(name: string, ctrl: string?): string
        key(name, if #name == 1 then name else nil, { ctrl = ctrl == "ctrl", alt = ctrl == "alt", shift = ctrl == "shift", logo = false })
        return "ok"
    end,
})

-- ---- Another program's dialog ----------------------------------------------------

local function inside(name: string): string
    local here = g.untracked(function() return browser.here.value end)
    return if here == "/" then "/" .. name else here .. "/" .. name
end

-- What its accept button chooses: the files selected (the folders, asked for
-- folders); with none, the folder stood on is entered, or, asked for a
-- folder, the one shown is chosen.
local function chosen_now(): { string }
    local folders = picker.directory()
    local list: { string } = {}
    for _, e in selection.entries() do
        if (e.dir == true) == folders then table.insert(list, e.path) end
    end
    return list
end

-- Asked before what is there is written over.
local function replacing(names: { string }, go: () -> ())
    local left = #names
    local there: { string } = {}
    if left == 0 then go() return end
    for _, name in names do
        files:facts(inside(name), function(facts: any)
            if facts then table.insert(there, name) end
            left -= 1
            if left > 0 then return end
            if #there == 0 then go() return end
            browser.say {
                text = if #there == 1 then `{there[1]} is already here. Replace it?` else `{#there} of the files are already here. Replace them?`,
                label = "Replace",
                act = function()
                    browser.say(nil)
                    go()
                end,
            }
        end)
    end
end

-- Saving: what the name says, here; a folder of that name is gone into.
local function save()
    local name = g.untracked(function() return picker.name.value end)
    name = string.match(name, "^%s*(.-)%s*$") or ""
    if name == "" or g.untracked(browser.in_trash) then return end
    local wrong = files:check_name(name)
    if wrong then
        browser.say { text = wrong }
        return
    end
    local path = inside(name)
    local e = g.untracked(function()
        local i = browser.dir:index(path)
        return if i then browser.dir:at(i) else nil
    end)
    if e and e.dir then
        picker.name.value = ""
        browser.go(path)
        return
    end
    replacing({ name }, function() picker.choose({ path }) end)
end

local function accept()
    -- What is asked first: Return in the name answers it.
    if g.untracked(asking) then
        local n = g.untracked(function() return browser.notice.value end)
        if n and n.act then n.act() end
        return
    end
    if g.untracked(browser.in_trash) then return end
    local kind = g.untracked(picker.kind)
    if kind == "save" then
        save()
        return
    end
    local list = g.untracked(chosen_now)
    if kind == "save_files" then
        local folder = list[1] or g.untracked(function() return browser.here.value end)
        local r = g.untracked(function() return picker.request.value end)
        if r == nil then return end
        if list[1] then browser.go(folder) end
        g.after(0, function()
            replacing(r.files, function() picker.choose({ folder }) end)
        end)
        return
    end
    if #list == 0 then
        if g.untracked(picker.directory) then
            list = { g.untracked(function() return browser.here.value end) }
        else
            local e = g.untracked(browser.selected)
            if e and e.dir then browser.go(e.path) end
            return
        end
    end
    picker.choose(list)
end
actions.accept = accept
local function can_accept(): boolean
    if browser.in_trash() then return false end
    if picker.saving() then return string.match(picker.name.value, "%S") ~= nil end
    if picker.directory() then return true end
    if #chosen_now() > 0 then return true end
    local e = browser.selected()
    return e ~= nil and e.dir == true
end

-- Saving, a file opened or stood on gives its name to what is saved.
picker.open_file = function(path: string)
    if g.untracked(picker.saving) then
        picker.name.value = paths.name(path)
        save()
    elseif not g.untracked(picker.directory) then
        picker.choose({ path })
    end
end
g.watch(function()
    local e = if picker.saving() then browser.selected() else nil
    return if e and not e.dir then e.path else ""
end, function(path: string)
    if path ~= "" then picker.name.value = paths.name(path) end
end)

-- A request: the window ready for it, on its folder, before it is shown.
picker.begin = function(r: picker.Request)
    g.batch(function()
        naming.value = false
        floating.value = false
        peeking.value = false
        browser.say(nil)
    end)
    stop_filtering()
    selection.clear()
    browser.cursor.value = nil
    browser.go(picker.folder_for(r))
end

-- The filter: its name, and the menu of the others.
local function filter_name(): string
    local f = picker.filters()[picker.filter.value or 0]
    return if f then f.name else ""
end
local function pick_filter()
    local x, y = g.pressed_at()
    local items: { any } = {}
    for i, f in g.untracked(picker.filters) do
        table.insert(items, {
            text = f.name,
            chosen = i == g.untracked(function() return picker.filter.value end),
            act = function() picker.filter.value = i end,
        })
    end
    menu.open(items, x, y)
end

-- The program's choices, in a menu: a yes or no marked when yes, a list
-- opening its options in place.
local function pick_options()
    local x, y = g.pressed_at()
    local now = g.untracked(function() return picker.chosen.value end)
    local items: { any } = {}
    for _, c in g.untracked(picker.choices) do
        if #c.options == 0 then
            local on = now[c.id] == "true"
            table.insert(items, { text = c.label, chosen = on, act = function() picker.choose_option(c.id, if on then "false" else "true") end })
        else
            local more: { any } = {}
            for _, o in c.options do
                table.insert(more, { text = o.label, chosen = o.id == now[c.id], act = function() picker.choose_option(c.id, o.id) end })
            end
            table.insert(items, { text = g.untracked(function() return picker.choice_label(c) end), more = more })
        end
    end
    menu.open(items, x, y)
end

-- What is saved is called: a field, the keys its while nothing else has them.
local name_field = g.capsule {
    id = "picker-name",
    present = function() return picker_bar_fits.value.name > 0 end,
    width = function() return picker_bar_fits.value.name end,
    height = H,
    radius = look.round(H / 2),
    padding_x = 16,
    direction = "row",
    align = "center",
    fill = look.glass,
    rim_top = look.primary,
    rim_bottom = look.primary,
    on_press = function() end,
    on_click = function() end,
    g.field {
        id = "picker-name-field",
        width = function() return math.max(0, picker_bar_fits.value.name - 32) end,
        size = look.font_label,
        font = look.expressive,
        color = look.text,
        caret_color = look.primary,
        selection_color = look.chosen,
        placeholder = "Its name",
        select = "stem",
        focused = function()
            return picker.saving() and not browser.filtering.value and not naming.value and not path_bar.editing.value
                and operations.renaming.value == nil and sidebar.naming.value == nil and not network_cell.is_open() and not menu.is_open()
        end,
        text = function() return picker.name.value end,
        on_change = function(text: string) picker.name.value = text end,
        on_submit = accept,
    },
}

local picker_bar = g.box {
    overlay = true,
    attach = "corner",
    -- A question asked has the foot, with its own answers.
    present = function() return picker.on() and not asking() end,
    -- Against its right end: what changes its width moves only what is left
    -- of it.
    width = function() return area.value.w - E - right_w() - GAP end,
    offset_y = function() return area.value.h - E - H end,
    height = H,
    direction = "row",
    align = "center",
    justify = "end",
    gap = 8,
    ui.action {
        id = "picker-filter",
        name = "Kind of file",
        present = function() return picker_bar_fits.value.kind > 0 end,
        width = function() return picker_bar_fits.value.kind - 8 end,
        label = filter_name,
        on_click = pick_filter,
    },
    ui.action {
        id = "picker-options",
        label = "Options",
        present = function() return picker_bar_fits.value.options end,
        on_click = pick_options,
    },
    name_field,
    ui.action { id = "picker-cancel", label = "Cancel", on_click = picker.cancel },
    ui.action {
        id = "picker-accept",
        name = "Accept",
        label = picker.accept_label,
        kind = "filled",
        disabled = function() return not can_accept() end,
        on_click = accept,
    },
}

local window = g.window {
    title = function()
        if dialog then return picker.title() end
        return paths.name(browser.here.value)
    end,
    app_id = "dev.akusen.rizoma",
    width = if dialog then 1040 else 1100,
    height = if dialog then 620 else 700,
    min = { 420, 320 },
    on_close = if dialog then picker.cancel else quit,
    present = function()
        if dialog then return picker.on() end
        return desktop.shown.value
    end,
    -- Over the program that asked, read each time it opens.
    parent = if dialog then function() return picker.parent() end else nil,
    dialog = dialog,
    modal = dialog,
    g.capsule {
        grow = 1,
        radius = 0,
        blur = true,
        -- Opaque: how much of the desktop shows through a window is the
        -- compositor's to say, as for any other.
        fill = look.background,
        rim_top = look.CLEAR,
        rim_bottom = look.CLEAR,
        catch = true,
        on_key = key,
        on_size = function(w: number, h: number) area.value = { w = w, h = h } end,
        content,
        seam,
        tab_row,
        preview_pane,
        foot,
        picker_bar,
        header,
        refresh_button,
        outside,
        sidebar.new {
            pinned = pinned,
            open = function() return floating.value end,
            top = function() return E + H + GAP end,
            height = function() return area.value.h end,
        },
        rename.new {
            at = named_at,
            area = function() return area.value end,
            left = left,
        },
        jobs_cell.new(function() return area.value end),
        view_cell.new(function() return area.value end),
        properties.new(function() return area.value end),
        compress_cell.new(function() return area.value end),
        network_cell.new(function() return area.value end),
        menu.new(function() return area.value end),
        glance_anchor,
        glance_popup,
    },
}

-- A Genoma without it drags blind.
return if g.drag_picture then { window, drag_picture.new() } else window
