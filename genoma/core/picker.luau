--!strict
-- Rizoma as another program's Open or Save dialog (docs/portal-plan.md):
-- what was asked, and its answer, given once. While a request stands the
-- window is that program's dialog; core/portal is where requests come from.
local g = require("@genoma")
local paths = require("core/paths")

local M = {}

-- One of the program's filters: its name, and the globs and MIME types it
-- shows (`kinds`, as g.directory takes them). `raw` is how the portal said
-- it, given back as the filter chosen.
export type Filter = { name: string, kinds: { string }, raw: any }

-- One of the program's choices: a list of options, or, with none, a yes or
-- no ("true" / "false"). `value` is the option chosen.
export type Choice = { id: string, label: string, options: { { id: string, label: string } }, value: string }

-- What is answered: the paths chosen, the choices as they stand, and the
-- filter chosen (an index into the request's).
export type Result = { paths: { string }, choices: { [string]: string }, filter: number? }

export type Request = {
    -- "open"; "save", one file named; "save_files", a folder for the
    -- program's files.
    kind: string,
    -- The dialog's title, as the program gave it.
    title: string,
    -- The accept button's words, when the program gave them.
    accept: string?,
    multiple: boolean,
    -- Folders are what is chosen, not files.
    directory: boolean,
    -- Where it opens, when the program said.
    folder: string?,
    -- What is saved is called, at first (save).
    name: string?,
    -- The names saved into the folder chosen (save_files).
    files: { string },
    filters: { Filter },
    -- The filter at first, an index into `filters`.
    filter: number?,
    choices: { Choice },
    -- The program's window it opens over ("wayland:<handle>"), or "".
    parent: string,
    -- Who asked: the last folder used is kept for each.
    app_id: string,
    -- The answer, or nil for none.
    answer: (result: Result?) -> (),
}

M.request = g.signal(nil :: Request?)
-- What is saved is called, as typed.
M.name = g.signal("")
-- The filter shown, an index into the request's; nil, none.
M.filter = g.signal(nil :: number?)
-- The choices as they stand, by id.
M.chosen = g.signal({} :: { [string]: string })

function M.on(): boolean return M.request.value ~= nil end
function M.kind(): string return if M.request.value then M.request.value.kind else "" end
function M.saving(): boolean return M.kind() == "save" end
function M.multiple(): boolean return M.request.value ~= nil and M.request.value.multiple end
-- Folders are what is chosen: asked for, or a folder for the files saved.
function M.directory(): boolean
    local r = M.request.value
    return r ~= nil and (r.directory or r.kind == "save_files")
end
function M.title(): string return if M.request.value then M.request.value.title else "" end
function M.parent(): string? return if M.request.value then M.request.value.parent else nil end
function M.filters(): { Filter } return if M.request.value then M.request.value.filters else {} end
function M.choices(): { Choice } return if M.request.value then M.request.value.choices else {} end
function M.accept_label(): string
    local r = M.request.value
    if r == nil then return "" end
    if r.accept and r.accept ~= "" then return (string.gsub(r.accept, "_", "")) end
    if r.kind ~= "open" then return "Save" end
    return if r.directory then "Select" else "Open"
end
-- The kinds of file shown: the filter's, while a dialog has one.
function M.kinds(): { string }?
    local r, i = M.request.value, M.filter.value
    if r == nil or i == nil or r.filters[i] == nil then return nil end
    local kinds = r.filters[i].kinds
    return if #kinds > 0 then kinds else nil
end

-- The last folder each program chose in, while this process lives.
local last: { [string]: string } = {}

-- Where a request opens: where the program said, else where it chose last,
-- else home.
function M.folder_for(r: Request): string
    if r.folder and r.folder ~= "" then return r.folder end
    return last[r.app_id] or paths.home
end

-- Set by the shell: the window made ready for a request (its folder shown,
-- the selection and the filter cleared) before it is shown.
M.begin = function(_: Request) end

function M.ask(r: Request)
    local chosen: { [string]: string } = {}
    for _, c in r.choices do chosen[c.id] = c.value end
    g.batch(function()
        M.name.value = r.name or ""
        M.filter.value = if r.filter then r.filter elseif #r.filters > 0 then 1 else nil
        M.chosen.value = chosen
    end)
    M.begin(r)
    M.request.value = r
end

-- A choice in words: its label, and with a list the option that is.
function M.choice_label(c: Choice): string
    if #c.options == 0 then return c.label end
    local now = M.chosen.value[c.id] or c.value
    for _, o in c.options do
        if o.id == now then return `{c.label}: {o.label}` end
    end
    return c.label
end

function M.choose_option(id: string, value: string)
    local now = table.clone(g.untracked(function() return M.chosen.value end))
    now[id] = value
    M.chosen.value = now
end

local function finish(chosen: { string }?)
    local r = g.untracked(function() return M.request.value end)
    if r == nil then return end
    M.request.value = nil
    if chosen == nil or #chosen == 0 then
        r.answer(nil)
        return
    end
    local first = chosen[1]
    last[r.app_id] = paths.parent(first) or paths.home
    r.answer {
        paths = chosen,
        choices = g.untracked(function() return M.chosen.value end),
        filter = g.untracked(function() return M.filter.value end),
    }
end

-- These paths chosen: the answer, and the dialog gone. For save_files, the
-- folder: the answer is each of the program's files in it.
function M.choose(chosen: { string })
    if #chosen == 0 then return end
    local r = g.untracked(function() return M.request.value end)
    if r == nil then return end
    if r.kind == "save_files" then
        local folder = chosen[1]
        chosen = {}
        for _, name in r.files do table.insert(chosen, if folder == "/" then "/" .. name else folder .. "/" .. name) end
    elseif not r.multiple and #chosen > 1 then
        chosen = { chosen[1] }
    end
    finish(chosen)
end

-- A file opened in the dialog (double click, Return): chosen, unless
-- folders are asked for. The shell makes it the name saved, saving.
M.open_file = function(path: string)
    if not g.untracked(M.directory) then M.choose({ path }) end
end

-- Nothing chosen: the program hears it was cancelled.
function M.cancel() finish(nil) end

return M
