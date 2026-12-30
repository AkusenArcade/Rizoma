--!strict
-- Folders on other machines: those the person added, kept in
-- ~/.config/rizoma/network.json (never a password: the keyring has it), and
-- those another program mounted. gvfs mounts them (@genoma/shares), so every
-- program reads them where Rizoma does.
local g = require("@genoma")
local files = require("@genoma/files")
local notice = require("core/notice")
local panes = require("core/panes")
local paths = require("core/paths")

local M = {}

-- A genoma before 0.1.36 has none: nothing of this is shown.
local has, found = pcall(function(): any return require("@genoma/shares") end)
local shares: any = if has then found else nil
M.can = has

-- As a disk is (core/drives), by its address. `kept`: added here; `auto`:
-- connected when Rizoma starts. `why`: how it stands, when it does not.
export type Share = {
    id: string,
    device: string,
    name: string,
    mount: string?,
    size: number,
    kind: string,
    used: number?,
    fixed: boolean,
    writing: boolean,
    busy: string,
    network: boolean,
    kept: boolean,
    auto: boolean,
    error: string,
    why: string,
    question: string?,
}

type Kept = { uri: string, name: string, auto: boolean }

local file = g.file { path = (g.env("XDG_CONFIG_HOME") or (paths.home .. "/.config")) .. "/rizoma/network.json" }

M.kept = g.computed(function(): { Kept }
    local out: { Kept } = {}
    if not has then return out end
    local ok, read = pcall(g.json.decode, file.text or "")
    if not ok or type(read) ~= "table" or type(read.drives) ~= "table" then return out end
    for _, d in read.drives do
        local at = if type(d) == "table" and type(d.uri) == "string" then shares:parse(d.uri) else nil
        if at then
            table.insert(out, { uri = at.uri, name = if type(d.name) == "string" and d.name ~= "" then d.name else at.name, auto = d.auto ~= false })
        end
    end
    return out
end)
local function kept(): { Kept } return table.clone(g.untracked(function() return M.kept.value end)) end
local function write(list: { Kept }) file:write(g.json.encode({ drives = list }, true)) end

local WHY: { [string]: string } = { password = "password needed", refused = "wrong password", unreachable = "does not answer", missing = "not supported here", busy = "in use" }

local function made(uri: string, name: string, own: boolean, auto: boolean): Share
    local s = shares:at(uri)
    return {
        id = uri,
        device = uri,
        name = name,
        mount = s.path,
        size = s.size or 0,
        kind = "network",
        used = if s.path and s.size and s.size > 0 then math.clamp(1 - s.free / s.size, 0, 1) else nil,
        fixed = false,
        writing = false,
        busy = s.busy,
        network = true,
        kept = own,
        auto = auto,
        error = s.error,
        why = if s.error == "" then "" else WHY[s.error] or "not connected",
        question = if s.question then s.question.message else nil,
    }
end

M.list = g.computed(function(): { Share }
    local out: { Share } = {}
    if not has then return out end
    for _, k in M.kept.value do table.insert(out, made(k.uri, k.name, true, k.auto)) end
    for _, m in shares.list do
        local mine = false
        for _, v in out do mine = mine or (v.mount ~= nil and paths.inside(v.mount, m.path)) end
        if not mine then table.insert(out, made(m.uri, m.name, false, false)) end
    end
    return out
end)

-- What a path inside one starts from, and is called (core/paths).
g.effect(function()
    local roots: { [string]: string } = {}
    if has then
        for _, m in shares.list do roots[m.path] = m.name end
        for _, v in M.list.value do
            if v.mount then
                for _, m in shares.list do
                    -- One with no folder of its own in its address is the
                    -- whole machine, opened at the user's own.
                    if v.mount == m.path or (paths.inside(v.mount, m.path) and string.match(v.device, "^%a+://[^/]+$")) then roots[m.path] = v.name end
                end
            end
        end
    end
    g.untracked(function() paths.roots.value = roots end)
end)

local function now(uri: string): Share?
    for _, v in g.untracked(function() return M.list.value end) do
        if v.device == uri then return v end
    end
    return nil
end

-- What a person typed, understood: its address, or nil and why not.
function M.parse(typed: string): (any, string?)
    if not has then return nil, "Genoma is too old for it" end
    return shares:parse(typed)
end
-- Whether it is meant as one, not as a folder's path.
function M.is_address(typed: string): boolean
    return has and (string.sub(typed, 1, 2) == "\\\\" or string.match(typed, "^%a+://") ~= nil)
end
function M.at(uri: string): any return shares:at(uri) end
function M.connect(uri: string, login: any): string return shares:connect(uri, login) end
function M.cancel(uri: string) shares:cancel(uri) end
function M.answer(uri: string, choice: number) shares:answer(uri, choice) end

-- Asks the person for what it needs: set by the shell (ui/network_cell).
M.ask = function(_: { uri: string?, share: Share? }) end

function M.go(path: string, beside: boolean?)
    if beside then panes.new_tab(path, true) else g.untracked(panes.active).go(path) end
end

-- Gone to, connected first when it is not. `beside`: in a tab of its own.
local wanted: { uri: string, beside: boolean }? = nil
function M.open(uri: string, beside: boolean?)
    local v = now(uri)
    if v == nil then return end
    -- Asked at the start, when nobody was there to answer.
    if v.question then
        M.ask { share = v }
        return
    end
    if v.busy ~= "" then return end
    if v.mount then
        M.go(v.mount, beside)
    else
        wanted = { uri = uri, beside = beside == true }
        shares:connect(uri)
    end
end
-- An address typed where a path is: one of these, or a new one.
function M.visit(typed: string)
    local at, why = M.parse(typed)
    if at == nil then
        notice.say { text = why or "This is no address" }
    elseif now(at.uri) then
        M.open(at.uri)
    else
        M.ask { uri = at.uri }
    end
end

-- Kept as it was told; in the place of `was`, when it is that one changed.
function M.keep(uri: string, name: string, auto: boolean, was: string?)
    local list = kept()
    local at: number? = nil
    for i = #list, 1, -1 do
        if list[i].uri == uri or list[i].uri == was then
            table.remove(list, i)
            at = i
        end
    end
    table.insert(list, at or #list + 1, { uri = uri, name = name, auto = auto })
    write(list)
end

function M.disconnect(uri: string)
    local v = now(uri)
    if v == nil or v.mount == nil then return end
    for _, j in g.untracked(function() return files.jobs end) do
        if (j.to and paths.inside(j.to, v.mount)) or paths.inside(j.current, v.mount) then
            notice.say { text = `Something is still being done on {v.name}` }
            return
        end
    end
    shares:disconnect(uri)
end
M.eject = M.disconnect

-- Out of the list, its password out of the keyring.
function M.forget(uri: string)
    M.disconnect(uri)
    shares:forget(uri)
    shares:cancel(uri)
    local list = kept()
    for i = #list, 1, -1 do
        if list[i].uri == uri then table.remove(list, i) end
    end
    write(list)
end

-- Whether a path is on another machine: there is no trash there.
function M.holds(path: string): boolean return g.untracked(function() return paths.root(path) ~= nil end) end

-- The folder is being read again: how full its disk is, too.
function M.look_again(path: string)
    for _, v in g.untracked(function() return M.list.value end) do
        if v.mount and paths.root(v.mount) == paths.root(path) then shares:measure(v.device) end
    end
end

-- What it was connected for; what went wrong, said once, and only of what
-- the person asked for: one that does not answer at the start stands back in
-- the list. A folder on one that is no more is left.
local mounted: { [string]: boolean } = {}
local asked: { [string]: string } = {}
g.effect(function()
    local list = M.list.value
    g.untracked(function()
        local still: { [string]: boolean } = {}
        for _, v in list do
            if v.mount then still[v.mount] = true end
            if wanted and wanted.uri == v.device and (v.question or v.busy == "") then
                if v.mount then
                    M.go(v.mount, wanted.beside)
                    wanted = nil
                elseif v.question or v.error == "password" or v.error == "refused" then
                    wanted = nil
                    M.ask { share = v }
                elseif v.error ~= "" then
                    wanted = nil
                    notice.say { text = `{v.name}: {shares:at(v.device).message}` }
                end
            end
            if v.mount and v.error ~= "" and asked[v.device] ~= v.error then
                notice.say { text = `{v.name}: {shares:at(v.device).message}` }
            end
            asked[v.device] = if v.mount then v.error else ""
        end
        for mount in mounted do
            if still[mount] then continue end
            for _, t in panes.tabs.value do
                for _, p in t.panes.value do
                    if paths.inside(p.here.value, mount) then p.go("~") end
                end
            end
        end
        mounted = still
    end)
end)

if has then
    g.after(0, function()
        for _, k in kept() do
            if k.auto then shares:connect(k.uri) end
        end
    end)
end

return M
