-- Shared helpers of the Free Envy scripts. Not a script by itself: each script
-- pulls it in with dofile(), so it has to live outside scripts/.
--
--   local FE = dofile(mp.command_native({ "expand-path", "~~/lib/fe_common.lua" }))
--
-- State is kept as one-word text files in ~~/state (quality.txt, stage.txt,
-- locale.txt): small enough to edit by hand, and deleting the folder puts
-- everything back to the defaults.
local utils = require 'mp.utils'
local M = {}

local function expand(p) return mp.command_native({ "expand-path", p }) end

function M.state_dir() return expand("~~/state") end

function M.read_state(name)
    local f = io.open(utils.join_path(M.state_dir(), name .. ".txt"), "r")
    if not f then return nil end
    local s = f:read("*l")
    f:close()
    s = s and s:match("^%s*(.-)%s*$") or nil
    return (s and s ~= "") and s or nil
end

function M.write_state(name, value)
    local dir = M.state_dir()
    if not utils.file_info(dir) then
        local win = package.config:sub(1, 1) == "\\"
        mp.command_native({ name = "subprocess", playback_only = false, capture_stdout = true, capture_stderr = true,
                            args = win and { "cmd", "/c", "mkdir", (dir:gsub("/", "\\")) } or { "mkdir", "-p", dir } })
    end
    local f = io.open(utils.join_path(dir, name .. ".txt"), "w")
    if not f then return false end
    f:write(tostring(value), "\n")
    f:close()
    return true
end

-- The language of the captions: "ru" or "en". An explicit option wins; "auto"
-- (the default of the public package) follows the language of Windows.
-- FE_LOCALE in the environment overrides the system for tests.
function M.lang(opt)
    if opt == "ru" or opt == "en" then return opt end
    local loc = os.getenv("FE_LOCALE")
    if not loc or loc == "" then loc = M.read_state("locale") end
    if not loc then
        if package.config:sub(1, 1) == "\\" then
            local r = mp.command_native({ name = "subprocess", playback_only = false, capture_stdout = true, capture_stderr = true,
                                          args = { "reg", "query", "HKCU\\Control Panel\\International", "/v", "LocaleName" } })
            loc = r and r.stdout and r.stdout:match("LocaleName%s+REG_SZ%s+([%w%-_]+)")
        else
            loc = os.getenv("LC_ALL") or os.getenv("LANG")
        end
        loc = loc or "en-US"
        M.write_state("locale", loc)
    end
    return loc:lower():match("^ru") and "ru" or "en"
end

-- true when the neural modes can work: the config carries the VapourSynth
-- graphs (the light preset ships none) and, when the config sits next to
-- mpv.exe the portable way, the VapourSynth bridge is there too.
function M.has_neural()
    if not utils.file_info(expand("~~/rife.vpy")) then return false end
    local up = expand("~~/..")
    if utils.file_info(utils.join_path(up, "mpv.exe")) then
        return utils.file_info(utils.join_path(up, "VSScript.dll")) ~= nil
    end
    return true
end

return M
