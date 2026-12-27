--!strict
-- A size and a moment, as the list and the line below the grid say them:
-- the hours, the order of a date and the decimal separator as the desktop
-- writes them (Bioma's Settings → Appearance → FORMATS, in the theme file the
-- kit follows). With no desktop that says so: 24 hours, the day first, a point.
local g = require("@genoma")
local kit = require("@genoma/kit")

local M = {}

local function desktop(what: string): boolean
    local d = kit.theme.desktop()
    return d ~= nil and type(d.formats) == "table" and d.formats[what] == true
end

function M.size(bytes: number): string
    if bytes < 1000 then return `{math.floor(bytes)} B` end
    local units = { "kB", "MB", "GB", "TB", "PB" }
    local v, u = bytes / 1000, 1
    -- 999.95 would be written "1000": the next unit's 1.
    while v >= 999.5 and u < #units do v, u = v / 1000, u + 1 end
    local figure = string.format(if v < 9.95 then "%.1f" else "%.0f", v)
    if desktop("decimal_comma") then figure = string.gsub(figure, "%.", ",") end
    return `{figure} {units[u]}`
end

local DAY = 86400

-- The day now, looked at again every minute: yesterday's "Today" goes.
local now = g.signal(os.time())
g.timer { every = 60, on_tick = function() now.value = os.time() end }

-- Days as the calendar counts them here, whatever the clocks did between.
local function day_of(seconds: number): number
    local t = os.date("*t", seconds) :: any
    return math.floor(os.time { year = t.year, month = t.month, day = t.day, hour = 12 } / DAY)
end

local today = g.computed(function(): number return day_of(now.value) end)

-- "14:05", or "2:05 PM".
local function clock(at: number): string
    if not desktop("twelve_hours") then return os.date("%H:%M", at) :: string end
    local t = os.date("*t", at) :: any
    return string.format("%d:%02d %s", if t.hour % 12 == 0 then 12 else t.hour % 12, t.min, if t.hour < 12 then "AM" else "PM")
end

function M.moment(seconds: number): string
    if seconds <= 0 then return "" end
    local at = math.floor(seconds)
    local days = today.value - day_of(at)
    if days == 0 then return `Today {clock(at)}` end
    if days == 1 then return `Yesterday {clock(at)}` end
    local t = os.date("*t", at) :: any
    local this = os.date("*t", g.untracked(function() return now.value end)) :: any
    local month = os.date("%b", at) :: string
    local first = desktop("month_first")
    local day = if first then `{month} {t.day}` else `{t.day} {month}`
    if t.year == this.year then return `{day} {clock(at)}` end
    return if first then `{day}, {t.year}` else `{day} {t.year}`
end

return M
