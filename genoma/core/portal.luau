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

local function same(a: any, b: any): boolean return g.to_json(a) == g.to_json(b) end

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

local self = g.env("RIZOMA_SELF")
local pending: { [string]: (result: picker.Result?) -> () } = {}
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
            RIZOMA_PICK = g.to_json(request),
            RIZOMA_IPC = IPC .. "-" .. id,
            RIZOMA_PORTAL_IPC = IPC,
            GENOMA = g.env("RIZOMA_GENOMA") or "",
        },
        -- Gone without a word (it crashed, or was closed): nothing chosen.
        on_exit = function()
            others -= 1
            local left = pending[id]
            pending[id] = nil
            if left then left(nil) end
            idle()
        end,
    }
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
        answer = function(id: string, ...: string): string
            local answer = pending[id]
            pending[id] = nil
            if answer == nil then return "unknown" end
            local ok, result = pcall(g.parse_json, table.concat({ ... }, " "))
            answer(if ok and type(result) == "table" and type(result.paths) == "table" then result else nil)
            return "ok"
        end,
    })
    -- Started by the bus for a request: if it never comes, it ends.
    idle()
elseif desktop.mode == "pick" then
    -- A dialog of its own, for a request the portal's process could not
    -- take at once: the choice goes back to it, then this ends.
    local ok, request = pcall(g.parse_json, g.env("RIZOMA_PICK") or "")
    if ok and type(request) == "table" then
        local id = tostring(request.id)
        local r = request :: picker.Request
        r.answer = function(result: picker.Result?)
            local bin = g.env("RIZOMA_GENOMA")
            g.process {
                command = { if bin and bin ~= "" then bin else "genoma", "ipc", "portal", "answer", id, g.to_json(result or {}) },
                env = { GENOMA_IPC = g.env("RIZOMA_PORTAL_IPC") or "rizoma-portal" },
                on_exit = function() g.quit() end,
            }
        end
        g.after(0, function() picker.ask(r) end)
    else
        g.quit()
    end
end

return M
