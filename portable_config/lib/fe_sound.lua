-- Free Envy: the sound rack. Not a script: music.lua pulls it in with dofile().
--
-- Everything a free audiophile player is expected to do and mpv can do:
-- output device, exclusive (bit-exact) WASAPI output, a high-quality resampler,
-- output bit depth with dither, graphic equaliser presets, parametric profiles
-- for headphones (AutoEq "ParametricEQ.txt"), crossfeed, room correction by
-- convolution, compressor, loudness levelling, limiter, stereo tools, silence
-- skipping. With every row at its first value the sound is untouched.
--
-- The rack is a list of rows; each row has a set of values and the player
-- cycles through them. The choice lives in ~~/state/sound.json.
--
-- Your own files go to ~~/eq/ :
--   anything.txt   an equaliser in the "ParametricEQ.txt" format of AutoEq
--                  (Preamp: -6.8 dB / Filter 1: ON PK Fc 21 Hz Gain 6.7 dB Q 1.100)
--   room.wav       an impulse response for room correction (REW and the like)
local utils = require 'mp.utils'
local M = {}

local function expand(p) return mp.command_native({ "expand-path", p }) end

-- ---------- graphic equaliser presets ----------
-- ten octave bands; gains in dB. The pre-gain is the largest boost, taken off
-- first, so a loud master does not clip.
local BANDS = { 31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000 }
local PRESETS = {
    { id = "rock",      ru = "рок",        en = "rock",      g = { 4, 3, 2, 0, -1, -1, 1, 2, 3, 3 } },
    { id = "pop",       ru = "поп",        en = "pop",       g = { -1, 1, 2, 3, 2, 0, -1, -1, 1, 1 } },
    { id = "jazz",      ru = "джаз",       en = "jazz",      g = { 2, 2, 1, 1, -1, -1, 0, 1, 2, 3 } },
    { id = "classical", ru = "классика",   en = "classical", g = { 3, 2, 1, 0, 0, 0, 0, 1, 2, 3 } },
    { id = "dance",     ru = "танцы",      en = "dance",     g = { 5, 4, 2, 0, 0, -1, 0, 1, 3, 3 } },
    { id = "bass",      ru = "больше баса", en = "more bass", g = { 6, 5, 4, 2, 0, 0, 0, 0, 0, 0 } },
    { id = "treble",    ru = "больше верха", en = "more treble", g = { 0, 0, 0, 0, 0, 0, 2, 4, 5, 6 } },
    { id = "vocal",     ru = "голос",      en = "vocal",     g = { -2, -2, -1, 1, 3, 4, 3, 2, 0, -1 } },
    { id = "live",      ru = "зал",        en = "live",      g = { -2, 0, 2, 2, 3, 3, 2, 1, 1, 0 } },
    { id = "soft",      ru = "мягко",      en = "soft",      g = { 2, 1, 0, -1, 0, 1, 0, -1, -2, -3 } },
    { id = "night",     ru = "тихая ночь", en = "quiet night", g = { 4, 3, 1, 0, 0, 0, 0, 1, 2, 3 } },
}

local function preset_graph(p)
    local top = 0
    for _, g in ipairs(p.g) do if g > top then top = g end end
    local parts = {}
    if top > 0 then parts[#parts + 1] = ("volume=-%gdB"):format(top) end
    for k, g in ipairs(p.g) do
        if g ~= 0 then parts[#parts + 1] = ("equalizer=f=%d:t=q:w=1.41:g=%g"):format(BANDS[k], g) end
    end
    return table.concat(parts, ",")
end

-- ---------- parametric profiles: the AutoEq text format ----------
function M.parse_parametric(body)
    local parts, n = {}, 0
    local pre = body:match("[Pp]reamp:%s*([%+%-]?[%d%.]+)%s*dB")
    if pre and tonumber(pre) ~= 0 then parts[#parts + 1] = ("volume=%gdB"):format(tonumber(pre)) end
    for line in (body .. "\n"):gmatch("(.-)\r?\n") do
        local typ, fc, gain, q = line:match("^%s*Filter%s*%d*:%s*ON%s+(%a+)%s+Fc%s+([%d%.]+)%s*Hz%s+Gain%s+([%+%-]?[%d%.]+)%s*dB%s+Q%s+([%d%.]+)")
        if typ then
            typ = typ:upper()
            local name = (typ == "PK" or typ == "PEQ") and "equalizer"
                or ((typ == "LSC" or typ == "LS" or typ == "LSQ") and "lowshelf")
                or ((typ == "HSC" or typ == "HS" or typ == "HSQ") and "highshelf") or nil
            if name and tonumber(gain) ~= 0 then
                parts[#parts + 1] = ("%s=f=%g:t=q:w=%g:g=%g"):format(name, tonumber(fc), tonumber(q), tonumber(gain))
                n = n + 1
            end
        end
    end
    if n == 0 then return nil end
    return table.concat(parts, ","), n
end

local function eq_dir() return expand("~~/eq") end

local function user_profiles()
    local out = {}
    for _, f in ipairs(utils.readdir(eq_dir(), "files") or {}) do
        if f:lower():match("%.txt$") then out[#out + 1] = f end
    end
    table.sort(out)
    return out
end

local function profile_graph(file)
    local f = io.open(utils.join_path(eq_dir(), file), "r")
    if not f then return nil end
    local body = f:read("*a")
    f:close()
    return M.parse_parametric((body:gsub("^\239\187\191", "")))
end

-- ---------- rows of the rack ----------
-- values: list of ids, the first one always means "off / as it is"
local function devices()
    local ids, names = { "auto" }, { auto = false }
    for _, d in ipairs(mp.get_property_native("audio-device-list") or {}) do
        if d.name and d.name ~= "auto" and d.name:match("^wasapi/") then
            ids[#ids + 1] = d.name
            names[d.name] = d.description or d.name
        end
    end
    return ids, names
end

local T = {
    ru = { off = "выкл", on = "вкл", auto = "как в системе", device = "ВЫХОД", exclusive = "МОНОПОЛЬНО", resampler = "ПЕРЕСЧЁТ",
           rate = "ЧАСТОТА", depth = "РАЗРЯДНОСТЬ", eq = "ЭКВАЛАЙЗЕР", phones = "НАУШНИКИ", crossfeed = "КРОССФИД", room = "КОМНАТА",
           level = "ВЫРАВНИВАНИЕ", comp = "КОМПРЕССОР", limiter = "ОГРАНИЧИТЕЛЬ", stereo = "СТЕРЕО", silence = "ТИШИНА",
           std = "обычный", best = "SoX, высшая точность", asis = "как в файле", soft = "мягкий", strong = "сильный",
           dyn = "по ходу трека", wide = "шире", mono = "моно", swap = "каналы местами", normal = "как есть",
           lead = "срезать в начале", all = "срезать везде", bits = "бит", dither = "с дизерингом", nofile = "нет файла в папке eq",
           file = "файл room.wav", exact = "бит в бит", changed = "звук изменён" },
    en = { off = "off", on = "on", auto = "system default", device = "OUTPUT", exclusive = "EXCLUSIVE", resampler = "RESAMPLER",
           rate = "RATE", depth = "BIT DEPTH", eq = "EQUALISER", phones = "HEADPHONES", crossfeed = "CROSSFEED", room = "ROOM",
           level = "LEVELLING", comp = "COMPRESSOR", limiter = "LIMITER", stereo = "STEREO", silence = "SILENCE",
           std = "standard", best = "SoX, highest precision", asis = "as in the file", soft = "soft", strong = "strong",
           dyn = "along the track", wide = "wider", mono = "mono", swap = "channels swapped", normal = "as it is",
           lead = "cut at the start", all = "cut everywhere", bits = "bit", dither = "with dither", nofile = "no file in the eq folder",
           file = "file room.wav", exact = "bit-exact", changed = "sound shaped" },
}

function M.rows(lang)
    local L = T[lang] or T.en
    local dev_ids, dev_names = devices()
    local eq_ids, eq_names = { "off" }, { off = L.off }
    for _, p in ipairs(PRESETS) do eq_ids[#eq_ids + 1] = p.id; eq_names[p.id] = p[lang] or p.en end
    local ph_ids, ph_names = { "off" }, { off = L.off }
    for _, f in ipairs(user_profiles()) do ph_ids[#ph_ids + 1] = f; ph_names[f] = (f:gsub("%.txt$", "")) end
    local has_room = utils.file_info(utils.join_path(eq_dir(), "room.wav")) ~= nil
    return {
        { key = "device", title = L.device, values = dev_ids,
          label = function(v) return v == "auto" and L.auto or (dev_names[v] or v) end },
        { key = "exclusive", title = L.exclusive, values = { "off", "on" }, label = function(v) return v == "on" and L.on or L.off end },
        { key = "resampler", title = L.resampler, values = { "std", "soxr" }, label = function(v) return v == "soxr" and L.best or L.std end },
        { key = "rate", title = L.rate, values = { "0", "44100", "48000", "88200", "96000", "176400", "192000" },
          label = function(v) return v == "0" and L.asis or (("%g kHz"):format(tonumber(v) / 1000)) end },
        { key = "depth", title = L.depth, values = { "auto", "s16", "s32", "float" },
          label = function(v) return v == "auto" and L.asis or (v == "s16" and ("16 " .. L.bits .. ", " .. L.dither)
              or (v == "s32" and ("24/32 " .. L.bits) or ("32 " .. L.bits .. " float"))) end },
        { key = "eq", title = L.eq, values = eq_ids, label = function(v) return eq_names[v] or v end },
        { key = "phones", title = L.phones, values = ph_ids,
          label = function(v) return (#ph_ids == 1) and L.nofile or (ph_names[v] or v) end },
        { key = "crossfeed", title = L.crossfeed, values = { "off", "soft", "strong" },
          label = function(v) return v == "soft" and L.soft or (v == "strong" and L.strong or L.off) end },
        { key = "room", title = L.room, values = has_room and { "off", "on" } or { "off" },
          label = function(v) return has_room and (v == "on" and L.file or L.off) or L.nofile end },
        { key = "level", title = L.level, values = { "off", "dyn" }, label = function(v) return v == "dyn" and L.dyn or L.off end },
        { key = "comp", title = L.comp, values = { "off", "soft", "strong" },
          label = function(v) return v == "soft" and L.soft or (v == "strong" and L.strong or L.off) end },
        { key = "limiter", title = L.limiter, values = { "off", "on" }, label = function(v) return v == "on" and "-1 dB" or L.off end },
        { key = "stereo", title = L.stereo, values = { "normal", "wide", "mono", "swap" },
          label = function(v) return L[v] or v end },
        { key = "silence", title = L.silence, values = { "off", "lead", "all" }, label = function(v) return L[v] or v end },
    }
end

-- ---------- state ----------
function M.load(FE)
    local s = {}
    local f = io.open(utils.join_path(FE and FE.state_dir() or expand("~~/state"), "sound.json"), "r")
    if f then
        local j = utils.parse_json(f:read("*a") or "")
        f:close()
        if type(j) == "table" then s = j end
    end
    return s
end

function M.save(FE, s)
    if FE then FE.write_state("sound_touch", os.time()) end              -- makes sure the folder exists
    local f = io.open(utils.join_path(FE and FE.state_dir() or expand("~~/state"), "sound.json"), "w")
    if not f then return false end
    f:write(utils.format_json(s) or "{}")
    f:close()
    return true
end

-- the value of a row: what is stored if the row still offers it, else the first value
function M.value(row, s)
    local v = s[row.key]
    for _, x in ipairs(row.values) do if x == v then return v end end
    return row.values[1]
end

function M.step(row, s, dir)
    local cur, n = M.value(row, s), #row.values
    local at = 1
    for k, x in ipairs(row.values) do if x == cur then at = k end end
    s[row.key] = row.values[(at - 1 + dir) % n + 1]
    return s[row.key]
end

-- ---------- what the choice means ----------
-- options of the player set while the music screen is on (and put back when it leaves)
function M.options(s)
    local o = {}
    if s.device and s.device ~= "auto" then o["audio-device"] = s.device end
    if s.exclusive == "on" then o["audio-exclusive"] = "yes" end
    local swr = {}
    if s.resampler == "soxr" then swr[#swr + 1] = "resampler=soxr"; swr[#swr + 1] = "precision=28" end
    if s.depth == "s16" then swr[#swr + 1] = "dither_method=triangular_hp" end
    if #swr > 0 then o["audio-swresample-o"] = table.concat(swr, ",") end
    if s.rate and s.rate ~= "0" then o["audio-samplerate"] = s.rate end
    if s.depth and s.depth ~= "auto" then o["audio-format"] = s.depth end
    return o
end

local function esc_path(p)          -- a Windows path inside a lavfi graph
    return (p:gsub("\\", "/"):gsub(":", "\\:"))
end

-- the filter graph (nil = nothing to do) and the names of what is in it
function M.graph(s, channels, lang)
    local L = T[lang] or T.en
    local stereo_in = (channels or 2) >= 2
    local pre, post, names = {}, {}, {}
    if s.silence == "lead" then pre[#pre + 1] = "silenceremove=start_periods=1:start_threshold=-60dB:start_silence=0.1"; names[#names + 1] = L.silence
    elseif s.silence == "all" then
        pre[#pre + 1] = "silenceremove=start_periods=1:start_threshold=-60dB:start_silence=0.1:stop_periods=-1:stop_threshold=-60dB:stop_duration=2"
        names[#names + 1] = L.silence
    end
    if s.eq and s.eq ~= "off" then
        for _, p in ipairs(PRESETS) do
            if p.id == s.eq then pre[#pre + 1] = preset_graph(p); names[#names + 1] = L.eq .. " " .. (p[lang] or p.en) end
        end
    end
    if s.phones and s.phones ~= "off" then
        local g = profile_graph(s.phones)
        if g then pre[#pre + 1] = g; names[#names + 1] = L.phones end
    end
    local room = nil
    if s.room == "on" then
        local ir = utils.join_path(eq_dir(), "room.wav")
        if utils.file_info(ir) then room = ir; names[#names + 1] = L.room end
    end
    if stereo_in then
        if s.crossfeed == "soft" then post[#post + 1] = "bs2b=profile=cmoy"; names[#names + 1] = L.crossfeed
        elseif s.crossfeed == "strong" then post[#post + 1] = "bs2b=profile=jmeier"; names[#names + 1] = L.crossfeed end
        if s.stereo == "wide" then post[#post + 1] = "volume=-3dB,extrastereo=m=1.6:c=0"; names[#names + 1] = L.stereo .. " " .. L.wide
        elseif s.stereo == "mono" then post[#post + 1] = "pan=stereo|c0=0.5*c0+0.5*c1|c1=0.5*c0+0.5*c1"; names[#names + 1] = L.mono
        elseif s.stereo == "swap" then post[#post + 1] = "pan=stereo|c0=c1|c1=c0"; names[#names + 1] = L.swap end
    end
    if s.comp == "soft" then post[#post + 1] = "acompressor=threshold=0.25:ratio=2:attack=20:release=250:makeup=1.4"; names[#names + 1] = L.comp
    elseif s.comp == "strong" then post[#post + 1] = "acompressor=threshold=0.125:ratio=4:attack=10:release=200:makeup=2"; names[#names + 1] = L.comp end
    if s.level == "dyn" then post[#post + 1] = "dynaudnorm=f=250:g=15:p=0.89:m=8"; names[#names + 1] = L.level end
    if s.limiter == "on" then post[#post + 1] = "alimiter=limit=0.891:attack=5:release=60:level=0"; names[#names + 1] = L.limiter end

    if #pre == 0 and #post == 0 and not room then return nil, names end
    if not room then
        local all = {}
        for _, x in ipairs(pre) do all[#all + 1] = x end
        for _, x in ipairs(post) do all[#all + 1] = x end
        return table.concat(all, ","), names
    end
    -- room correction: the impulse response is a second input of the convolver
    local head = (#pre > 0) and (table.concat(pre, ",") .. "[fe_pre];[fe_pre]") or ""
    local tail = (#post > 0) and ("," .. table.concat(post, ",")) or ""
    return ("amovie='%s'[fe_ir];%s[fe_ir]afir=dry=1:wet=1:gtype=none%s"):format(esc_path(room), head, tail), names
end

M.T = T
M.PRESETS = PRESETS
M.BANDS = BANDS
return M
