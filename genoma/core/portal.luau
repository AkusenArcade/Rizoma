--!strict
-- The desktop's Open dialog, asked of Rizoma through xdg-desktop-portal
-- (docs/portal-plan.md): `rizoma --portal` serves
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

-- What the program asked, from OpenFile's arguments.
local function asked(app_id: string, parent: string, title: string, options: any): picker.Request
    local o = if type(options) == "table" then options else {}
    return {
        title = if title ~= "" then title else "Open",
        accept = if type(o.accept_label) == "string" then o.accept_label else nil,
        multiple = o.multiple == true,
        directory = o.directory == true,
        folder = from_bytes(o.current_folder),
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
local pending: { [string]: (chosen: { string }?) -> () } = {}
local count = 0

local function elsewhere(r: picker.Request, answer: (chosen: { string }?) -> ())
    if self == nil then
        answer(nil)
        return
    end
    count += 1
    local id = tostring(count)
    pending[id] = answer
    others += 1
    local request = { title = r.title, accept = r.accept, multiple = r.multiple, directory = r.directory, folder = picker.folder_for(r), parent = r.parent, app_id = r.app_id, id = id }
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

local function respond(answer: any): (chosen: { string }?) -> ()
    return function(chosen: { string }?)
        if chosen == nil then
            answer:reply(1, {})
            return
        end
        local uris: { string } = {}
        for _, p in chosen do table.insert(uris, g.file_uri(p)) end
        answer:reply(0, { uris = g.dbus.variant("as", uris) })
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
                    OpenFile = {
                        args = "osssa{sv}",
                        returns = "ua{sv}",
                        later = true,
                        call = function(_handle: string, app_id: string, parent: string, title: string, options: any, _sender: string, answer: any)
                            local r = asked(app_id, parent, title, options)
                            local reply = respond(answer)
                            if g.untracked(picker.on) then
                                elsewhere(r, reply)
                                return
                            end
                            r.answer = function(chosen: { string }?)
                                reply(chosen)
                                idle()
                            end
                            picker.ask(r)
                        end,
                    },
                },
                properties = {
                    version = { signature = "u", get = function() return 4 end },
                },
            },
        },
    }
    -- The answers of the processes started for a second dialog.
    g.ipc("portal", {
        chosen = function(id: string, ...: string): string
            local answer = pending[id]
            pending[id] = nil
            if answer == nil then return "unknown" end
            local list: { string } = {}
            for _, uri in { ... } do
                local path = g.uri_path(uri)
                if path then table.insert(list, paths.expand(path)) end
            end
            answer(if #list > 0 then list else nil)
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
        local r: picker.Request = {
            title = request.title or "Open",
            accept = request.accept,
            multiple = request.multiple == true,
            directory = request.directory == true,
            folder = request.folder,
            parent = request.parent or "",
            app_id = request.app_id or "",
            answer = function(chosen: { string }?)
                local bin = g.env("RIZOMA_GENOMA")
                local command = { if bin and bin ~= "" then bin else "genoma", "ipc", "portal", "chosen", id }
                for _, p in chosen or {} do table.insert(command, g.file_uri(p)) end
                g.process {
                    command = command,
                    env = { GENOMA_IPC = g.env("RIZOMA_PORTAL_IPC") or "rizoma-portal" },
                    on_exit = function() g.quit() end,
                }
            end,
        }
        g.after(0, function() picker.ask(r) end)
    else
        g.quit()
    end
end

return M
