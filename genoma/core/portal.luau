--!strict
-- The desktop's Open and Save dialogs, asked of Rizoma through
-- xdg-desktop-portal (docs/portal-plan.md): `rizoma --portal` serves
-- org.freedesktop.impl.portal.FileChooser. One process serves every
-- request: its window is the dialog of one at a time, ready at once; a
-- request that comes while it is somebody's gets a process of its own
-- (`rizoma --pick`), whose choice comes back here over IPC. It ends a
-- while after the last dialog.
local g = require("@genoma")
local desktop = require("core/desktop")
local picker = require("core/picker")
local paths = require("core/paths")

local M = {}

local NAME = "org.freedesktop.impl.portal.desktop.rizoma"
local PATH = "/org/freedesktop/portal/desktop"
local CHOOSER = "org.freedesktop.impl.portal.FileChooser"
-- Where the processes started for a second dialog give their answer.
local IPC = g.env("RIZOMA_PORTAL_IPC") or "rizoma-portal"
-- How long it waits, with no dialog, before it ends.
local IDLE = 300
-- Its own launcher: what is started for a dialog.
local self = g.env("RIZOMA_SELF")

-- ---- What the program asked ---------------------------------------------------------

-- A path as the portal sends it: bytes, ending in a NUL.
local function from_bytes(list: any): string?
    if type(list) ~= "table" then return nil end
    local chars: { string } = {}
    for _, b in list do
        if b == 0 then break end
        table.insert(chars, string.char(b))
    end
    local text = table.concat(chars)
    return if text ~= "" then text else nil
end

-- A filter as the portal sends it, (sa(us)): its name, and patterns that
-- are globs (0) or MIME types (1).
local function filter_of(raw: any): picker.Filter?
    if type(raw) ~= "table" or type(raw[1]) ~= "string" then return nil end
    local kinds: { string } = {}
    for _, p in (if type(raw[2]) == "table" then raw[2] else {}) do
        if type(p) == "table" and type(p[2]) == "string" then table.insert(kinds, p[2]) end
    end
    return { name = raw[1], kinds = kinds, raw = raw }
end

local function same(a: any, b: any): boolean return g.json.encode(a) == g.json.encode(b) end

-- The filters, and which is shown at first: the current one, added when the
-- program's list does not have it.
local function filters_of(o: any): ({ picker.Filter }, number?)
    local list: { picker.Filter } = {}
    for _, raw in (if type(o.filters) == "table" then o.filters else {}) do
        local f = filter_of(raw)
        if f then table.insert(list, f) end
    end
    local current = filter_of(o.current_filter)
    if current == nil then return list, nil end
    for i, f in list do
        if same(f.raw, current.raw) then return list, i end
    end
    table.insert(list, current)
    return list, #list
end

-- The choices, a(ssa(ss)s): id, label, options (none: yes or no), the one
-- at first.
local function choices_of(o: any): { picker.Choice }
    local list: { picker.Choice } = {}
    for _, c in (if type(o.choices) == "table" then o.choices else {}) do
        if type(c) ~= "table" or type(c[1]) ~= "string" then continue end
        local options: { { id: string, label: string } } = {}
        for _, p in (if type(c[3]) == "table" then c[3] else {}) do
            if type(p) == "table" then table.insert(options, { id = tostring(p[1]), label = tostring(p[2]) }) end
        end
        local value = if type(c[4]) == "string" then c[4] else ""
        if #options == 0 then
            value = if value == "true" then "true" else "false"
        elseif value == "" then
            value = options[1].id
        end
        table.insert(list, { id = c[1], label = tostring(c[2] or c[1]), options = options, value = value })
    end
    return list
end

local function asked(kind: string, app_id: string, parent: string, title: string, options: any): picker.Request
    local o = if type(options) == "table" then options else {}
    local filters, filter = filters_of(o)
    local folder = from_bytes(o.current_folder)
    local name = if type(o.current_name) == "string" then o.current_name else nil
    -- Saving over a file the program names: its folder, its name.
    local file = from_bytes(o.current_file)
    if kind == "save" and file then
        folder = paths.parent(file) or folder
        name = paths.name(file)
    end
    local files: { string } = {}
    for _, f in (if type(o.files) == "table" then o.files else {}) do
        local n = from_bytes(f)
        if n then table.insert(files, paths.name(n)) end
    end
    return {
        kind = kind,
        title = if title ~= "" then title elseif kind == "open" then "Open" else "Save",
        accept = if type(o.accept_label) == "string" then o.accept_label else nil,
        multiple = kind == "open" and o.multiple == true,
        directory = kind == "open" and o.directory == true,
        folder = folder,
        name = name,
        files = files,
        filters = filters,
        filter = filter,
        choices = choices_of(o),
        parent = parent,
        app_id = app_id,
        answer = function(_) end,
    }
end

-- ---- Ending when nobody asks -------------------------------------------------------

local waiting = 0
local others = 0
local function idle()
    waiting += 1
    local mine = waiting
    g.after(IDLE, function()
        if mine == waiting and others == 0 and not g.untracked(picker.on) then g.quit() end
    end)
end

-- ---- Another process, for a second dialog at once -----------------------------------

local pending: { [string]: (result: picker.Result?) -> () } = {}
-- The paths a dialog of its own has said so far.
local told: { [string]: { string } } = {}
local count = 0

local function elsewhere(r: picker.Request, answer: (result: picker.Result?) -> ())
    if self == nil then
        answer(nil)
        return
    end
    count += 1
    local id = tostring(count)
    pending[id] = answer
    others += 1
    local request = table.clone(r) :: any
    request.answer = nil
    request.folder = picker.folder_for(r)
    request.id = id
    g.process {
        command = { self, "--pick" },
        env = {
            RIZOMA_PICK = g.json.encode(request),
            RIZOMA_IPC = IPC .. "-" .. id,
            RIZOMA_PORTAL_IPC = IPC,
            GENOMA = g.env("RIZOMA_GENOMA") or "",
        },
        -- Gone without a word (it crashed, or was closed): nothing chosen.
        on_exit = function()
            others -= 1
            local left = pending[id]
            pending[id], told[id] = nil, nil
            if left then left(nil) end
            idle()
        end,
    }
end

-- ---- The switch: Rizoma as every program's dialog ------------------------------------

-- xdg-desktop-portal reads, for each desktop, the first
-- `<desktop>-portals.conf` it finds, the person's before the system's: the
-- switch writes the person's, as the one in force was, with Rizoma first
-- for the file chooser and what served it before after it (taken when
-- Rizoma cannot start). Each line it changes says what it was, so off
-- puts it back; a file it wrote whole says so in its first line, and goes.
-- `rizoma --portal-off` does the same without a window.
--
-- Switched off by the person, here or by `rizoma --portal-off`, it stays
-- off: `rizoma --portal-auto`, which Bioma runs at each login, switches it
-- on only while the person has not said no.
local CONFIG = (g.env("XDG_CONFIG_HOME") or (paths.home .. "/.config")) .. "/xdg-desktop-portal"
local SERVICES = (g.env("XDG_DATA_HOME") or (paths.home .. "/.local/share")) .. "/dbus-1/services"
-- The compositors are peers: each has its file.
local DESKTOPS = { "stroma", "niri", "hyprland", "umbriel" }
local CHOOSER_LINE = "org.freedesktop.impl.portal.FileChooser="
local MARK = "# Rizoma: "
local WRITTEN = "# Written by Rizoma: switched off, it goes."

-- What tells the portal of Rizoma, from the package (root's to put there).
local described = g.file { path = "/usr/share/xdg-desktop-portal/portals/rizoma.portal" }
local service = g.file { path = SERVICES .. "/" .. NAME .. ".service" }
-- The person's no, as the launcher's --portal-off leaves it too.
local OWN = (g.env("XDG_CONFIG_HOME") or (paths.home .. "/.config")) .. "/rizoma"
local DECLINED = OWN .. "/dialogs-off"
local declined = g.file { path = DECLINED, watch = false }
local mine: { [string]: any } = {}
local systems: { [string]: any } = {}
for _, d in DESKTOPS do
    mine[d] = g.file { path = `{CONFIG}/{d}-portals.conf` }
    systems[d] = g.file { path = `/usr/share/xdg-desktop-portal/{d}-portals.conf` }
end

local function lines(text: string): { string }
    local out: { string } = {}
    for line in string.gmatch(text, "([^\n]*)\n?") do table.insert(out, line) end
    while #out > 0 and out[#out] == "" do table.remove(out) end
    return out
end

-- A portals.conf with Rizoma the file chooser, what served before after it:
-- `base` the one in force (the person's, else the system's), `whole` when
-- the person had none, so the file is Rizoma's to take away.
function M.with_rizoma(base: string?, whole: boolean): string
    local out: { string } = {}
    if whole then table.insert(out, WRITTEN) end
    local all = lines(base or "[preferred]\ndefault=gtk\n")
    -- What served it: its own line, else the default.
    local before: string? = nil
    local default = "gtk"
    local section = ""
    for _, line in all do
        local name = string.match(line, "^%s*%[(.-)%]")
        if name then section = name end
        if section == "preferred" then
            if string.sub(line, 1, #CHOOSER_LINE) == CHOOSER_LINE then before = line end
            local d = string.match(line, "^default%s*=%s*(.-)%s*$")
            if d and d ~= "" then default = d end
        end
    end
    local after = if before then string.sub(before, #CHOOSER_LINE + 1) else default
    local ours = CHOOSER_LINE .. "rizoma;" .. string.gsub(after, "^rizoma;", "")
    section = ""
    local placed = false
    for _, line in all do
        local name = string.match(line, "^%s*%[(.-)%]")
        if name then section = name end
        if line == before then
            table.insert(out, MARK .. "before " .. line)
            table.insert(out, ours)
            placed = true
        else
            table.insert(out, line)
            if name == "preferred" and before == nil then
                table.insert(out, MARK .. "none")
                table.insert(out, ours)
                placed = true
            end
        end
    end
    if not placed then
        table.insert(out, "[preferred]")
        table.insert(out, MARK .. "none")
        table.insert(out, ours)
    end
    return table.concat(out, "\n") .. "\n"
end

-- The same file as it was: nil, a file Rizoma wrote whole, gone.
function M.without_rizoma(text: string): string?
    local all = lines(text)
    if all[1] == WRITTEN then return nil end
    local out: { string } = {}
    for _, line in all do
        if string.sub(line, 1, #CHOOSER_LINE + 7) == CHOOSER_LINE .. "rizoma;" or line == MARK .. "none" then continue end
        local was = string.match(line, "^# Rizoma: before (.*)$")
        table.insert(out, was or line)
    end
    return table.concat(out, "\n") .. "\n"
end

local function chosen_in(text: string?): boolean
    return text ~= nil and string.find(text, "\n" .. CHOOSER_LINE .. "rizoma;", 1, true) ~= nil
end

-- Whether it can be: the package told the portal of it, and it has its own
-- launcher to be started by.
function M.can_be_chooser(): boolean return self ~= nil and described.text ~= nil end
-- In force in the session's desktop, or, outside the four, in any.
function M.is_chooser(): boolean
    local here = string.lower(g.env("XDG_CURRENT_DESKTOP") or "")
    for _, d in DESKTOPS do
        if string.find(here, d, 1, true) then return chosen_in(mine[d].text) end
    end
    for _, d in DESKTOPS do
        if chosen_in(mine[d].text) then return true end
    end
    return false
end

-- The portal reads its files when it starts; the session bus (dbus-broker)
-- learns of a service file added or taken away only when told to reload.
local function portal_again(done: (() -> ())?)
    g.process {
        command = { "busctl", "--user", "call", "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "ReloadConfig" },
        on_exit = function()
            g.process {
                command = { "systemctl", "--user", "try-restart", "xdg-desktop-portal.service" },
                on_exit = function() if done then done() end end,
            }
        end,
    }
end

-- On or off; `person` when the person chose, so that a no is remembered and
-- a yes forgets it. `done` once the portal has been told.
local function apply(on: boolean, person: boolean, done: (() -> ())?)
    g.process {
        command = { "mkdir", "-p", CONFIG, SERVICES, OWN },
        on_exit = function()
            local gone: { string } = {}
            for _, d in DESKTOPS do
                local text = g.untracked(function() return mine[d].text end)
                if on then
                    if not chosen_in(text) then
                        mine[d]:write(M.with_rizoma(text or g.untracked(function() return systems[d].text end), text == nil))
                    end
                elseif chosen_in(text) then
                    local back = M.without_rizoma(text :: string)
                    if back then mine[d]:write(back) else table.insert(gone, `{CONFIG}/{d}-portals.conf`) end
                end
            end
            if on then
                service:write(`[D-BUS Service]\nName={NAME}\nExec={self} --portal\n`)
            else
                table.insert(gone, SERVICES .. "/" .. NAME .. ".service")
            end
            if person and on then
                table.insert(gone, DECLINED)
            elseif person then
                declined:write("Switched off in Rizoma: the login does not switch it on again.\n")
            end
            g.process {
                command = { "rm", "-f", "--", table.unpack(gone) },
                on_exit = function() portal_again(done) end,
            }
        end,
    }
end

function M.set_chooser(on: boolean)
    if on and not g.untracked(M.can_be_chooser) then return end
    apply(on, true)
end

-- ---- Served ----------------------------------------------------------------------

-- The portal's answer: 0 and what was chosen, or 1, cancelled.
local function respond(r: picker.Request, answer: any): (result: picker.Result?) -> ()
    return function(result: picker.Result?)
        if result == nil then
            answer:reply(1, {})
            return
        end
        local uris: { string } = {}
        for _, p in result.paths do table.insert(uris, g.file_uri(p)) end
        local out: { [string]: any } = { uris = g.dbus.variant("as", uris) }
        if #r.choices > 0 then
            local pairs: { { string } } = {}
            for _, c in r.choices do table.insert(pairs, { c.id, result.choices[c.id] or c.value }) end
            out.choices = g.dbus.variant("a(ss)", pairs)
        end
        local f = if result.filter then r.filters[result.filter] else nil
        if f then out.current_filter = g.dbus.variant("(sa(us))", f.raw) end
        answer:reply(0, out)
    end
end

-- A request taken: shown here, or, while this window is somebody's dialog,
-- in a process of its own.
local function take(kind: string): any
    return function(_handle: string, app_id: string, parent: string, title: string, options: any, _sender: string, answer: any)
        local r = asked(kind, app_id, parent, title, options)
        local reply = respond(r, answer)
        if g.untracked(picker.on) then
            elsewhere(r, reply)
            return
        end
        r.answer = function(result: picker.Result?)
            reply(result)
            idle()
        end
        picker.ask(r)
    end
end

if desktop.mode == "portal" then
    g.dbus.serve {
        bus = "session",
        name = NAME,
        path = PATH,
        queue = true,
        interfaces = {
            [CHOOSER] = {
                methods = {
                    OpenFile = { args = "osssa{sv}", returns = "ua{sv}", later = true, call = take("open") },
                    SaveFile = { args = "osssa{sv}", returns = "ua{sv}", later = true, call = take("save") },
                    SaveFiles = { args = "osssa{sv}", returns = "ua{sv}", later = true, call = take("save_files") },
                },
                properties = {
                    version = { signature = "u", get = function() return 4 end },
                },
            },
        },
    }
    -- The answers of the processes started for a second dialog, as JSON.
    g.ipc("portal", {
        -- Its paths, some at a time: an argument has a length, and a
        -- selection has not. Then `answer`, with the rest.
        more = function(id: string, ...: string): string
            if pending[id] == nil then return "unknown" end
            local ok, list = pcall(g.json.decode, table.concat({ ... }, " "))
            if not ok or type(list) ~= "table" then return "not a list" end
            told[id] = told[id] or {}
            for _, p in list do table.insert(told[id], p) end
            return "ok"
        end,
        answer = function(id: string, ...: string): string
            local answer, before = pending[id], told[id]
            pending[id], told[id] = nil, nil
            if answer == nil then return "unknown" end
            local ok, result = pcall(g.json.decode, table.concat({ ... }, " "))
            if ok and type(result) == "table" and before then result.paths = before end
            answer(if ok and type(result) == "table" and type(result.paths) == "table" then result else nil)
            return "ok"
        end,
    })
    -- Started by the bus for a request: if it never comes, it ends.
    idle()
elseif desktop.mode == "portal-auto" then
    -- At login, from Bioma: on, unless the person said no, it cannot be, or
    -- it already is in every desktop's file. Then it ends.
    local missing = service.text == nil
    for _, d in DESKTOPS do
        if not chosen_in(mine[d].text) then missing = true end
    end
    if declined.text ~= nil or not M.can_be_chooser() or not missing then
        g.after(0, function() g.quit() end)
    else
        apply(true, false, function() g.quit() end)
    end
elseif desktop.mode == "pick" then
    -- A dialog of its own, for a request the portal's process could not
    -- take at once: the choice goes back to it, then this ends.
    local ok, request = pcall(g.json.decode, g.env("RIZOMA_PICK") or "")
    if ok and type(request) == "table" then
        local id = tostring(request.id)
        local r = request :: picker.Request
        r.answer = function(result: picker.Result?)
            local bin = g.env("RIZOMA_GENOMA")
            local function tell(verb: string, what: any, after: () -> ())
                g.process {
                    command = { if bin and bin ~= "" then bin else "genoma", "ipc", "portal", verb, id, g.json.encode(what) },
                    env = { GENOMA_IPC = g.env("RIZOMA_PORTAL_IPC") or "rizoma-portal" },
                    on_exit = after,
                }
            end
            local AT_ONCE = 200
            local list = if result then result.paths else {}
            if #list <= AT_ONCE then
                tell("answer", result or {}, g.quit)
                return
            end
            local said = 0
            local function go()
                if said >= #list then
                    local rest = table.clone(result) :: any
                    rest.paths = {}
                    tell("answer", rest, g.quit)
                    return
                end
                local some = table.move(list, said + 1, math.min(said + AT_ONCE, #list), 1, {})
                said += #some
                tell("more", some, go)
            end
            go()
        end
        g.after(0, function() picker.ask(r) end)
    else
        g.quit()
    end
end

return M
