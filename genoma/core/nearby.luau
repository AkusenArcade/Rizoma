--!strict
-- The devices nearby, as Bioma's nearby cell sees them (LocalSend, its
-- services/nearby.luau): Bioma writes them to the runtime folder as they
-- change, and sends what is asked of it over its IPC. Without Bioma, or
-- without its nearby cell, there is none and "Send to" is not offered.
local g = require("@genoma")
local notice = require("core/notice")

local M = {}

local runtime = g.env("XDG_RUNTIME_DIR") or "/tmp"
local file = g.file { path = runtime .. "/bioma-nearby.json", watch = true }

export type Device = { id: string, alias: string, model: string, type: string }

function M.devices(): { Device }
    local text = file.text
    if not text or text == "" then return {} end
    local ok, parsed = pcall(g.json.decode, text)
    if not ok or type(parsed) ~= "table" or type(parsed.devices) ~= "table" then return {} end
    return parsed.devices
end

-- Files and folders to a device, by Bioma: its cell shows the transfer.
function M.send(device: Device, paths: { string })
    local bin = g.env("RIZOMA_GENOMA")
    local command = { if bin and bin ~= "" then bin else "genoma", "ipc", "nearby", "send", device.id }
    for _, p in paths do table.insert(command, p) end
    local said = ""
    g.process {
        command = command,
        env = { GENOMA_IPC = "bioma" },
        on_line = function(line: string) said = line end,
        on_exit = function(code: number)
            if code == 0 and said:find("sending", 1, true) then
                notice.say { text = `Sending to {device.alias}: Bioma's nearby cell shows how it goes.`, passing = true }
            else
                notice.say { text = `Not sent to {device.alias}: {if said ~= "" then said else "Bioma did not answer"}.` }
            end
        end,
    }
end

return M
