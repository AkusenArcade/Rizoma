--!strict
-- Rizoma as another program's Open dialog (docs/portal-plan.md): what was
-- asked, and its answer, given once. While a request stands the window is
-- that program's dialog; core/portal is where requests come from.
local g = require("@genoma")
local paths = require("core/paths")

local M = {}

export type Request = {
    -- The dialog's title, as the program gave it.
    title: string,
    -- The accept button's words, when the program gave them.
    accept: string?,
    multiple: boolean,
    -- Folders are what is chosen, not files.
    directory: boolean,
    -- Where it opens, when the program said.
    folder: string?,
    -- The program's window it opens over ("wayland:<handle>"), or "".
    parent: string,
    -- Who asked: the last folder used is kept for each.
    app_id: string,
    -- The answer: the paths chosen, or nil for none.
    answer: (chosen: { string }?) -> (),
}

M.request = g.signal(nil :: Request?)

function M.on(): boolean return M.request.value ~= nil end
function M.multiple(): boolean return M.request.value ~= nil and M.request.value.multiple end
function M.directory(): boolean return M.request.value ~= nil and M.request.value.directory end
function M.title(): string return if M.request.value then M.request.value.title else "" end
function M.parent(): string? return if M.request.value then M.request.value.parent else nil end
function M.accept_label(): string
    local r = M.request.value
    if r == nil then return "" end
    if r.accept and r.accept ~= "" then return (string.gsub(r.accept, "_", "")) end
    return if r.directory then "Select" else "Open"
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
    M.begin(r)
    M.request.value = r
end

local function finish(chosen: { string }?)
    local r = g.untracked(function() return M.request.value end)
    if r == nil then return end
    M.request.value = nil
    if chosen and #chosen > 0 then
        last[r.app_id] = if r.directory then (paths.parent(chosen[1]) or chosen[1]) else (paths.parent(chosen[1]) or paths.home)
    end
    r.answer(chosen)
end

-- These paths chosen: the answer, and the dialog gone.
function M.choose(chosen: { string })
    if #chosen == 0 then return end
    local r = g.untracked(function() return M.request.value end)
    if r and not r.multiple and #chosen > 1 then chosen = { chosen[1] } end
    finish(chosen)
end

-- Nothing chosen: the program hears it was cancelled.
function M.cancel() finish(nil) end

return M
