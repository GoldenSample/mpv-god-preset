-- music.lua: music mode for the preset. An audio file opens as a living
-- screen instead of a black window: the cover on a glass floor, the title,
-- the queue, a real spectrum analyser, a waveform you seek on, L/R level
-- meters and an honest signal path line (what the file is against what
-- actually leaves for the DAC).
--
-- It turns itself on for files that have audio and no real video (a cover
-- image does not count) and gets out of the way for everything else: every
-- option it touches is saved on entry and put back on exit.
--
-- HOW THE SPECTRUM IS REAL. Lua cannot see PCM. So an audio filter splits the
-- stream, runs a mono copy through a bank of band-pass filters, merges the
-- bands back as extra channels next to the untouched original, lets astats
-- measure every channel, and then drops the extra channels again with a pure
-- channel map. The original samples pass through bit for bit (checked by
-- comparing PCM with and without the filter); the per-band RMS arrives here
-- as frame metadata.
--
-- LOOK: a portable player from the end of the nineties that learned Aero.
-- A real photograph behind real glass (shaders/aero-stage.glsl), a spectrum
-- display with fluorescent segments as on the hi-fi of that time, a lid of
-- brushed aluminium with turned metal buttons, two liquid crystal counters,
-- captions engraved in a wide grotesque. Fonts: Days One for captions and
-- titles, Play for text, DSEG7 for the counters (all OFL, in fonts/).
--
-- Keys while a track plays: M show/hide the screen, x shuffle, R repeat,
-- v spectrum on/off. Mouse: click the queue, click or drag the waveform,
-- wheel over the queue scrolls it, wheel elsewhere is volume.

local mp = require 'mp'
local assdraw = require 'mp.assdraw'
local utils = require 'mp.utils'
local options = require 'mp.options'

local o = {
    enabled = true,
    lang = "auto",        -- auto | en | ru (auto = the language of Windows)
    spectrum = true,      -- the band-pass analyser (stereo and mono sources)
    bands = 40,
    waveform = true,      -- precomputed waveform as the seek bar
    autoload = true,      -- one track opened alone pulls in its folder
    skin = "device",      -- the look: device (ENVY-001) | aero | quiet; the menu remembers the choice
    stage = true,         -- the shader stage; off = plain dark background
    stage_auto = true,    -- fall back to the plain view by itself when the card cannot keep up
    stage_budget_ms = 22, -- a stage frame slower than this, four seconds in a row, is "cannot keep up"
    fps = 30,             -- redraw rate of the moving parts
    delay = -1,           -- seconds the picture waits for the sound; -1 = audio-buffer
    library = true,       -- the library tab (needs tools/fe_library.py and python next to mpv)
    library_autoscan = true,     -- scan by itself when there is no library yet or it is old
    library_rescan_days = 7,
    library_min_sec = 60,        -- anything shorter is not a song
    library_roots = "",          -- "D:/Music;E:/": where to look; empty = every fixed disk
    library_dir = "",            -- where library.json lives; empty = ~~/library
}
options.read_options(o, "music")

-- shared helpers: the language of Windows, small state files in ~~/state
local okfe, FE = pcall(dofile, mp.command_native({ "expand-path", "~~/lib/fe_common.lua" }))
if not okfe then FE = nil end
o.lang = FE and FE.lang(o.lang) or ((o.lang == "ru") and "ru" or "en")
-- the stage choice survives a restart: "simple" (set by hand or by the
-- frame-time check) or "full" (set by hand, the check then stays out of it)
local STAGE_STATE = FE and FE.read_state("stage") or nil
if STAGE_STATE == "simple" then o.stage = false
elseif STAGE_STATE == "full" then o.stage, o.stage_auto = true, false end

-- ---------- palette (Frutiger Aero) ----------
local P = {
    white = "#FFFFFF", ink = "#03101C", night = "#030D1E",
    aqua = "#19C2F0", sky = "#8FE4FF", deep = "#0A7BC2", pearl = "#DDF3FF", steel = "#7FB8DA",
    green = "#5BE38A", lime = "#D8F34A", gold = "#FFC94D", amber = "#FF9A3C",
    chrome = "#E6E8EA", steel2 = "#8C9299", vfd = "#5CFFE6",
    lid = "#D2D6DA", lid2 = "#959BA1",        -- the flat lid of the plain view
    fog = "#E3E8EA", graphite = "#1E2A33",    -- the quiet skin: mist and dark print
    rose = "#FF4FC8",                         -- the aero skin: the pink of a neon sign
}
-- ---------- skins ----------
-- One shader draws all of them (its "skin" parameter picks the branch); here a
-- skin is the fonts and what gets printed. "device" is a hi-fi unit with an
-- aluminium lid, "aero" is glass, gel and daylight, "quiet" is a mist with a
-- sleeve, a title and a hairline, and controls that come up only when the mouse moves.
local SKINS = {
    device = { id = 0, ru = "ЭНВИ-001", en = "ENVY-001", font = "Play", head = "Days One", lcd = "DSEG7 Classic" },
    aero   = { id = 1, ru = "АЭРО", en = "AERO", font = "Segoe UI", head = "Segoe UI Semibold", lcd = "Segoe UI Light",
               credit_ru = "Фото: Leonhard Lenz, CC0, Wikimedia Commons", credit_en = "Photo: Leonhard Lenz, CC0, Wikimedia Commons" },
    quiet  = { id = 2, ru = "ТИШИНА", en = "QUIET", font = "Segoe UI", head = "Segoe UI Light", lcd = "Segoe UI Light" },
}
SKINS.tier = { id = 3, ru = "ЯРУС", en = "TIER", font = "Tektur", head = "Tektur", lcd = "DSEG7 Classic",
               credit_ru = "", credit_en = "" }          -- its backdrop is drawn by code: there is no photograph to credit
local SKIN_ORDER = { "device", "aero", "quiet", "tier" }
local SKIN_NAME = (FE and FE.read_state("skin")) or o.skin
if not SKINS[SKIN_NAME] then SKIN_NAME = "device" end
local SK = SKINS[SKIN_NAME]
local FONT, F_HEAD, F_LCD = SK.font, SK.head, SK.lcd
local STAGE = "~~/shaders/aero-stage.glsl"
local NOCOVER = "~~/art/no-cover.png"

local T = {
    en = { now = "Now playing", queue = "Queue", source = "Source", output = "Output",
           exact = "No resampling", resample = "Resampled", shuffle = "Shuffle",
           rep_off = "Repeat off", rep_all = "Repeat all", rep_one = "Repeat one",
           volume = "Volume", spectrum = "Spectrum", unknown = "Unknown artist",
           bit = "bit", ch1 = "mono", ch2 = "stereo", level = "Level", passthrough = "Bitstream",
           credit = "Photo: Yuliya, CC0, Wikimedia Commons" },
    ru = { now = "Сейчас играет", queue = "Очередь", source = "Источник", output = "Выход",
           exact = "Без пересчёта", resample = "Пересчёт", shuffle = "Вперемешку",
           rep_off = "Повтор выкл", rep_all = "Повтор всего", rep_one = "Повтор трека",
           volume = "Громкость", spectrum = "Спектр", unknown = "Исполнитель не указан",
           bit = "бит", ch1 = "моно", ch2 = "стерео", level = "Уровень", passthrough = "Битстрим",
           credit = "Фото: Yuliya, CC0, Wikimedia Commons" },
}
local L = T[o.lang] or T.en

local AUDIO_EXT = {}
for e in ("mp3 flac wav m4a aac ogg opus oga wma ape wv aiff aif alac dsf dff mka tta tak mpc ac3 dts"):gmatch("%S+") do
    AUDIO_EXT[e] = true
end

-- ---------- state ----------
local S = {
    on = false, hidden = false, saved = nil,
    W = 1920, H = 1080, s = 1, ox = 0, oy = 0,
    lay = nil, hits = {}, hover = nil, drag = false,
    centers = {}, ratio = 1, graph = nil,
    level = {}, cap = {}, cap_t = {}, lr = { 0, 0 }, lr_peak = { 0, 0 }, clip_t = 0,
    queue = {}, top_band = 0, band_max = 0,
    wave = nil, wave_key = nil, wave_busy = nil,
    scroll = 0, scroll_user = false, shuffle = false, autoloaded = {},
    last_static = "", last_dyn = "", last_tick = 0, export_t = 0,
}
local ov_static = mp.create_osd_overlay("ass-events")
local ov_dyn = mp.create_osd_overlay("ass-events")
ov_static.z = -2
ov_dyn.z = -1
local timer = nil

-- ---------- small helpers ----------
local function bgr(hex)
    local r, g, b = hex:match("#(%x%x)(%x%x)(%x%x)")
    return b .. g .. r
end

local function fill(hex, alpha)
    return ("\\1c&H%s&\\1a&H%02X&"):format(bgr(hex), alpha or 0)
end

local function esc(s)
    s = tostring(s or "")
    local r = mp.command_native({ "escape-ass", s })
    return r or s
end

local function clamp(v, a, b) if v < a then return a elseif v > b then return b else return v end end

local function fmt_time(t)
    if not t or t < 0 then return "0:00" end
    t = math.floor(t + 0.5)
    local h, m, sec = math.floor(t / 3600), math.floor(t / 60) % 60, t % 60
    if h > 0 then return ("%d:%02d:%02d"):format(h, m, sec) end
    return ("%d:%02d"):format(m, sec)
end

local function basename(p)
    p = tostring(p or ""):gsub("[/\\]+$", "")
    return p:match("([^/\\]+)$") or p
end

local function strip_ext(n) return (n:gsub("%.[%w]+$", "")) end

local function is_url(p) return p and p:match("^%a[%w+.-]*://") ~= nil end

-- base units (1920x1080 design space) to window pixels
local function X(v) return S.ox + v * S.s end
local function Y(v) return S.oy + v * S.s end
local function U(v) return v * S.s end

-- ---------- drawing primitives ----------
local function rgb_of(hex)
    local r, g, b = hex:match("#(%x%x)(%x%x)(%x%x)")
    return tonumber(r, 16), tonumber(g, 16), tonumber(b, 16)
end

local function mix_hex(h1, h2, t)
    local r1, g1, b1 = rgb_of(h1)
    local r2, g2, b2 = rgb_of(h2)
    return ("#%02X%02X%02X"):format(math.floor(r1 + (r2 - r1) * t + 0.5), math.floor(g1 + (g2 - g1) * t + 0.5),
        math.floor(b1 + (b2 - b1) * t + 0.5))
end

local function rect(a, x0, y0, x1, y1, hex, alpha, extra)
    a:new_event()
    a:append(("{\\an7\\pos(0,0)\\bord0\\shad0%s%s}"):format(fill(hex, alpha), extra or ""))
    a:draw_start(); a:rect_cw(x0, y0, x1, y1); a:draw_stop()
end

local function rrect(a, x0, y0, x1, y1, r, hex, alpha, extra)
    a:new_event()
    a:append(("{\\an7\\pos(0,0)\\bord0\\shad0%s%s}"):format(fill(hex, alpha), extra or ""))
    a:draw_start(); a:round_rect_cw(x0, y0, x1, y1, r); a:draw_stop()
end

local function rframe(a, x0, y0, x1, y1, r, hex, alpha, width)
    a:new_event()
    a:append(("{\\an7\\pos(0,0)\\shad0\\bord%.1f\\1a&HFF&\\3c&H%s&\\3a&H%02X&}"):format(
        width or math.max(1, U(1)), bgr(hex), alpha or 0))
    a:draw_start(); a:round_rect_cw(x0, y0, x1, y1, r); a:draw_stop()
end

-- ASS has no gradients. A vertical one is built from horizontal bands, each
-- narrowed where the rounded corners are, so the same call paints a gel
-- button (r = half the height), a pill or a panel. Band edges sit on whole
-- pixels, otherwise the anti-aliased seams between bands show as hairlines.
local function gradient(a, x0, y0, x1, y1, r, c_top, c_bot, a_top, a_bot, n)
    r = math.min(r, (x1 - x0) / 2, (y1 - y0) / 2)
    local function inset(y)
        if y < y0 + r then
            local d = y0 + r - y
            return r - math.sqrt(math.max(0, r * r - d * d))
        elseif y > y1 - r then
            local d = y - (y1 - r)
            return r - math.sqrt(math.max(0, r * r - d * d))
        end
        return 0
    end
    n = math.max(2, math.min(n, math.floor(y1 - y0)))
    -- band edges: even steps, plus finer steps inside the corner arcs, or a
    -- tall band would cut the round corner off as a straight chamfer
    local ys = {}
    for k = 0, n do ys[#ys + 1] = y0 + (y1 - y0) * k / n end
    if r > 2 then
        local steps = math.max(3, math.min(10, math.floor(r / 2)))
        for k = 1, steps - 1 do
            local d = r * (1 - math.cos(k / steps * math.pi / 2))
            ys[#ys + 1] = y0 + d
            ys[#ys + 1] = y1 - d
        end
    end
    table.sort(ys)
    for k = 1, #ys - 1 do
        local ya = math.floor(ys[k] + 0.5)
        local yb = math.floor(ys[k + 1] + 0.5)
        if yb > ya then
            local t = clamp(((ys[k] + ys[k + 1]) / 2 - y0) / (y1 - y0), 0, 1)
            local ia, ib = inset(ya), inset(yb)
            a:new_event()
            a:append(("{\\an7\\pos(0,0)\\bord0\\shad0%s}"):format(
                fill(mix_hex(c_top, c_bot, t), math.floor((a_top or 0) + ((a_bot or 0) - (a_top or 0)) * t + 0.5))))
            a:draw_start()
            a:move_to(x0 + ia, ya); a:line_to(x1 - ia, ya); a:line_to(x1 - ib, yb); a:line_to(x0 + ib, yb)
            a:draw_stop()
        end
    end
end

-- milky glass: soft shadow, translucent body, a lighter upper half, bright rim
local function glass(a, x0, y0, x1, y1, r)
    if S.stage_on then return end          -- the stage shader draws real glass there
    rrect(a, x0 + U(2), y0 + U(8), x1 - U(2), y1 + U(10), r, P.ink, 0x90, ("\\blur%.1f"):format(U(10)))
    rrect(a, x0, y0, x1, y1, r, P.sky, 0xDA)
    -- the light falls from above and dies out half way down: no hard edge
    local gh = (y1 - y0) * 0.5
    a:new_event()
    a:append(("{\\an7\\pos(0,0)\\bord0\\shad0%s\\clip(%d,%d,%d,%d)}"):format(fill(P.white, 0xD6),
        math.floor(x0), math.floor(y0), math.ceil(x1), math.floor(y0 + r + 1)))
    a:draw_start(); a:round_rect_cw(x0, y0, x1, y1, r); a:draw_stop()
    for k = 0, 15 do
        local ya = math.floor(y0 + r + 1 + (gh - r) * k / 16)
        local yb = math.floor(y0 + r + 1 + (gh - r) * (k + 1) / 16)
        if yb > ya then rect(a, x0, ya, x1, yb, P.white, math.floor(0xD6 + (0xFF - 0xD6) * (k + 0.5) / 16 + 0.5)) end
    end
    rframe(a, x0, y0, x1, y1, r, P.white, 0x80, math.max(1, U(1.5)))
end

-- gel button: glow, body gradient, highlight on the upper half, rim
local function gel(a, cx, cy, r, c_top, c_bot, hot, glow)
    if glow then
        rrect(a, cx - r * 1.12, cy - r * 1.12, cx + r * 1.12, cy + r * 1.12, r * 1.12, glow, hot and 0x50 or 0x90,
            ("\\blur%.1f"):format(r * 0.35))
    end
    gradient(a, cx - r, cy - r, cx + r, cy + r, r, hot and mix_hex(c_top, P.white, 0.45) or c_top, c_bot, 0, 0, 12)
    gradient(a, cx - r * 0.66, cy - r * 0.88, cx + r * 0.66, cy - r * 0.04, r * 0.42, P.white, P.white, 0x48, 0xE6, 5)
    rframe(a, cx - r, cy - r, cx + r, cy + r, r, P.white, 0x70, math.max(1, U(1.2)))
end

-- text with the soft drop shadow every label had in 2007
local function text(a, x, y, an, weight, size, hex, str, alpha, clip, shadow)
    a:new_event()
    local c = clip and ("\\clip(%d,%d,%d,%d)"):format(clip[1], clip[2], clip[3], clip[4]) or ""
    local sh = (shadow == false) and "\\shad0" or ("\\shad%.1f\\4c&H%s&\\4a&H78&"):format(math.max(1, size * 0.045), bgr(P.ink))
    a:append(("{\\an%d\\pos(%.1f,%.1f)\\bord0%s\\q2\\fn%s\\b%d\\fs%.1f%s%s}"):format(
        an, x, y, sh, FONT, weight, size, fill(hex, alpha or 0), c))
    a:append(esc(str))
end

-- captions and titles (Days One has one weight), and the segment counters
local function head(a, x, y, an, size, hex, str, alpha, clip, shadow)
    local keep = FONT
    FONT = F_HEAD
    text(a, x, y, an, 400, size, hex, str, alpha, clip, shadow)
    FONT = keep
end

local function lcd(a, x, y, an, size, hex, str, alpha, clip, shadow)
    local keep = FONT
    FONT = F_LCD
    text(a, x, y, an, 700, size, hex, str, alpha, clip, shadow)
    FONT = keep
end

-- ---------- spectrum filter ----------
local function build_centers(sr)
    local n = math.max(8, math.min(60, math.floor(o.bands)))
    local lo, hi = 32, math.min(16000, (sr or 44100) * 0.45)
    local ratio = (hi / lo) ^ (1 / (n - 1))
    local c = {}
    for i = 1, n do c[i] = lo * ratio ^ (i - 1) end
    return c, ratio
end

local function build_graph(channels, centers, ratio)
    local n = #centers
    -- Q of one section; two in series make the skirt steep enough to keep a
    -- pure tone inside its own bar
    local q = 1 / (math.sqrt(ratio) - 1 / math.sqrt(ratio)) * 0.85
    local side = (channels == 1) and "pan=mono|c0=c0" or "pan=mono|c0=0.5*c0+0.5*c1"
    local back = (channels == 1) and "pan=mono|c0=c0" or "pan=stereo|c0=c0|c1=c1"
    local g, splits, merges = {}, {}, { "[dry]" }
    for i = 1, n do
        splits[i] = ("[s%d]"):format(i)
        merges[#merges + 1] = ("[b%d]"):format(i)
    end
    g[#g + 1] = "asplit=2[dry][sc]"
    g[#g + 1] = ("[sc]%s,asplit=%d%s"):format(side, n, table.concat(splits))
    for i = 1, n do
        g[#g + 1] = ("[s%d]bandpass=f=%.2f:width_type=q:w=%.3f,bandpass=f=%.2f:width_type=q:w=%.3f[b%d]"):format(
            i, centers[i], q, centers[i], q, i)
    end
    g[#g + 1] = ("%samerge=inputs=%d,asetnsamples=n=1024:p=0,astats=metadata=1:reset=1:measure_perchannel=RMS_level+Peak_level:measure_overall=none,%s"):format(
        table.concat(merges), n + 1, back)
    return table.concat(g, ";")
end

local function af_without_spec()
    local out = {}
    for _, f in ipairs(mp.get_property_native("af") or {}) do
        if f.label ~= "fe_spec" then out[#out + 1] = f end
    end
    return out
end

local function spec_remove()
    if S.graph then
        mp.set_property_native("af", af_without_spec())
        S.graph = nil
    end
end

local function spec_apply(channels, sr)
    if not o.spectrum or not channels or channels < 1 or channels > 2 then
        spec_remove()
        return
    end
    local centers, ratio = build_centers(sr)
    local graph = build_graph(channels, centers, ratio)
    S.centers, S.ratio, S.channels = centers, ratio, channels
    if graph == S.graph then return end
    local list = af_without_spec()
    list[#list + 1] = { name = "lavfi", label = "fe_spec", params = { graph = graph } }
    mp.set_property_native("af", list)
    S.graph = graph
    for i = 1, #centers do S.level[i], S.cap[i], S.cap_t[i] = 0, 0, 0 end
end

-- ---------- waveform (seek bar) ----------
local draw_static_later      -- defined after the drawing code
local function wave_start()
    S.wave = nil
    if not o.waveform then return end
    local path = mp.get_property("path")
    local dur = mp.get_property_number("duration", 0)
    local sr = mp.get_property_number("audio-params/samplerate", 0)
    if not path or is_url(path) or dur <= 1 or dur > 4 * 3600 or sr <= 0 then return end
    local full = utils.join_path(mp.get_property("working-directory", ""), path)
    local key = full .. "|" .. dur
    S.wave_key = key
    local tmpdir = os.getenv("TEMP") or os.getenv("TMP") or os.getenv("TMPDIR") or "/tmp"
    local tmp = (tmpdir .. "/free-envy-wave-" .. utils.getpid() .. "-" .. math.floor(mp.get_time() * 1000) .. ".txt"):gsub("\\", "/")
    local n = math.max(256, math.floor(dur * sr / 600))
    -- RMS, not peak: a modern master peaks at full scale everywhere and a peak
    -- waveform of it is a solid brick; loudness is what shows the song's shape
    local filter = ("lavfi=[aformat=channel_layouts=mono,asetnsamples=n=%d:p=1,astats=metadata=1:reset=1:measure_perchannel=RMS_level:measure_overall=none,ametadata=mode=print:key=lavfi.astats.1.RMS_level:file='%s']"):format(
        n, tmp:gsub(":", "\\:"))
    local nul = (package.config:sub(1, 1) == "\\") and "NUL" or "/dev/null"
    S.wave_busy = mp.command_native_async({
        name = "subprocess", playback_only = false, capture_stdout = true, capture_stderr = true,
        args = { "mpv", full, "--no-config", "--no-video", "--msg-level=all=no", "--ao=pcm",
                 "--ao-pcm-file=" .. nul, "--ao-pcm-waveheader=no", "--af=" .. filter },
    }, function(ok, res)
        S.wave_busy = nil
        local f = io.open(tmp, "r")
        if not f then return end
        local peaks, top = {}, 0
        for line in f:lines() do
            local v = line:match("RMS_level=(%S+)")
            if v then
                local db = tonumber(v)
                local amp = db and (10 ^ (db / 20)) or 0
                if amp ~= amp then amp = 0 end
                peaks[#peaks + 1] = amp
                if amp > top then top = amp end
            end
        end
        f:close()
        os.remove(tmp)
        if S.wave_key ~= key or #peaks < 8 then return end
        if top <= 0 then top = 1 end
        for i = 1, #peaks do peaks[i] = (peaks[i] / top) ^ 0.85 end
        S.wave = peaks
        if S.on and not S.hidden then draw_static_later() end
    end)
end

-- ---------- queue ----------
local function natural_less(a, b)
    local function key(s)
        return s:lower():gsub("%d+", function(d) return ("%012d"):format(tonumber(d) or 0) end)
    end
    return key(a) < key(b)
end

local function autoload()
    if S.no_autoload then S.no_autoload = nil; return end
    if not o.autoload then return end
    if mp.get_property_number("playlist-count", 0) ~= 1 then return end
    local path = mp.get_property("path")
    if not path or is_url(path) then return end
    local full = utils.join_path(mp.get_property("working-directory", ""), path)
    if S.autoloaded[full] then return end
    S.autoloaded[full] = true
    local dir, name = utils.split_path(full)
    local files = utils.readdir(dir, "files")
    if not files then return end
    local list = {}
    for _, f in ipairs(files) do
        local e = f:match("%.([%w]+)$")
        if e and AUDIO_EXT[e:lower()] then list[#list + 1] = f end
    end
    if #list < 2 then return end
    table.sort(list, natural_less)
    local me
    for i, f in ipairs(list) do if f == name then me = i end end
    if not me then return end
    for i = me + 1, #list do
        mp.commandv("loadfile", utils.join_path(dir, list[i]), "append")
    end
    for i = 1, me - 1 do
        mp.commandv("loadfile", utils.join_path(dir, list[i]), "append")
        mp.commandv("playlist-move", tostring(mp.get_property_number("playlist-count", 1) - 1), tostring(i - 1))
    end
end

local function read_queue()
    local q = {}
    local pl = mp.get_property_native("playlist") or {}
    for i, e in ipairs(pl) do
        q[i] = { title = e.title or strip_ext(basename(e.filename)), current = e.current or e.playing }
    end
    S.queue = q
end

-- ---------- extras: lyrics, sound presets, ReplayGain, sleep timer ----------
local TX = ({
    en = { sound = "Sound", eq = { off = "flat", lamp = "warm", bass = "bass", voice = "voice", karaoke = "karaoke" },
           rg_track = "RG track", rg_album = "RG album", sleep = "Sleep", min = "min", shaped = "Sound shaped",
           slept = "Sleep timer: paused" },
    ru = { sound = "Звук", eq = { off = "ровный", lamp = "лампа", bass = "бас", voice = "голос", karaoke = "караоке" },
           rg_track = "RG трек", rg_album = "RG альбом", sleep = "Сон", min = "мин", shaped = "Звук изменён",
           slept = "Таймер сна: пауза" },
})[o.lang] or {}
if not TX.sound then
    TX = { sound = "Sound", eq = { off = "flat", lamp = "warm", bass = "bass", voice = "voice", karaoke = "karaoke" }, rg_track = "RG track",
           rg_album = "RG album", sleep = "Sleep", min = "min", shaped = "Sound shaped", slept = "Sleep timer: paused" }
end

-- Sound presets. Each one starts by pulling the level down by as much as it
-- boosts, so a loud master does not clip. "lamp" is the cosy one: a little
-- more body, softer top, the way an old valve amplifier is remembered.
local EQ = {
    { id = "off" },
    { id = "lamp", graph = "volume=-3dB,bass=g=3:f=110:w=0.7,equalizer=f=3200:t=q:w=1.0:g=-1.5,treble=g=-3:f=9000:w=0.6" },
    { id = "bass", graph = "volume=-5dB,bass=g=5:f=70:w=0.8,equalizer=f=140:t=q:w=1.2:g=2" },
    { id = "voice", graph = "volume=-3dB,equalizer=f=220:t=q:w=1.0:g=-2,equalizer=f=2600:t=q:w=1.2:g=3" },
    -- karaoke: left minus right removes whatever sits in the middle of the stereo picture, usually the voice
    { id = "karaoke", graph = "pan=stereo|c0=c0-c1|c1=c1-c0", stereo_only = true },
}
S.eq = 1

local function eq_apply()
    local list = {}
    for _, f in ipairs(mp.get_property_native("af") or {}) do
        if f.label ~= "fe_eq" then list[#list + 1] = f end
    end
    local e = EQ[S.eq]
    -- first in the chain, so the analyser shows what is actually heard
    if e.graph and S.on and not (e.stereo_only and (S.channels or 2) < 2) then
        table.insert(list, 1, { name = "lavfi", label = "fe_eq", params = { graph = e.graph } })
    end
    mp.set_property_native("af", list)
end

-- Lyrics: a .lrc file next to the track, or a lyrics tag with time stamps.
-- Nothing is fetched from the network.
local function lrc_parse(body)
    local lines, offset = {}, 0
    for raw in (body .. "\n"):gmatch("(.-)\r?\n") do
        local off = raw:match("^%[offset:%s*([%+%-]?%d+)%]")
        if off then offset = tonumber(off) / 1000 end
        local stamps, rest = {}, raw
        while true do
            local m, sec, tail = rest:match("^%[(%d+):(%d+[%.:]?%d*)%](.*)$")
            if not m then break end
            stamps[#stamps + 1] = tonumber(m) * 60 + (tonumber((sec:gsub(":", "."))) or 0)
            rest = tail
        end
        rest = rest:gsub("<%d+:%d+[%.:]?%d*>", ""):match("^%s*(.-)%s*$")
        for _, t in ipairs(stamps) do lines[#lines + 1] = { t = t - offset, text = rest } end
    end
    table.sort(lines, function(x, y) return x.t < y.t end)
    return (#lines >= 2) and lines or nil
end

local function lyrics_load()
    S.lyrics = nil
    local path = mp.get_property("path")
    if path and not is_url(path) then
        local full = utils.join_path(mp.get_property("working-directory", ""), path)
        local f = io.open(strip_ext(full) .. ".lrc", "r")
        if f then
            local body = f:read("*a")
            f:close()
            S.lyrics = lrc_parse((body:gsub("^\239\187\191", "")))
        end
    end
    if not S.lyrics then
        for k, v in pairs(mp.get_property_native("metadata") or {}) do
            local lk = k:lower()
            if lk:match("^lyrics") or lk == "unsyncedlyrics" then
                S.lyrics = lrc_parse(v)
                if S.lyrics then break end
            end
        end
    end
end

local function lyric_at(t)
    local ly = S.lyrics
    if not ly then return nil end
    local cur = 0
    for i = 1, #ly do
        if ly[i].t <= t then cur = i else break end
    end
    return (cur > 0) and ly[cur].text or "", ly[cur + 1] and ly[cur + 1].text or nil, cur
end

local function sleep_label()
    if not S.sleep_until then return TX.sleep end
    return ("%s %d %s"):format(TX.sleep, math.max(1, math.ceil((S.sleep_until - mp.get_time()) / 60)), TX.min)
end

-- ---------- library ----------
-- The collection is found by tools/fe_library.py (it walks the disks and
-- throws out system sounds, voice notes, game effects and short clips) and
-- kept in ~~/library/library.json. Here it is loaded, grouped by artist and
-- album, and shown in the right pane next to the queue.
local TXL = ({
    ru = { queue = "ОЧЕРЕДЬ", lib = "ФОНОТЕКА", all = "Всё вперемешку", back = "назад", noartist = "Без исполнителя",
           tracks = "ТРЕКОВ", cut = "ОТСЕЧЕНО", scanning = "СКАНИРОВАНИЕ", folders = "ПАПОК", files = "ФАЙЛОВ", music = "МУЗЫКИ",
           refresh = "ОБНОВИТЬ", empty = "Фонотека пуста: нажми «ОБНОВИТЬ»", noscanner = "Нет сканера: tools/fe_library.py и python рядом с mpv",
           failed = "Скан не удался", albums = "альб.", one = "Очередь из одного трека",
           folders_view = "Папки", top = "Часто играет", recent = "Недавно добавленные", fav = "Любимое" },
    en = { queue = "QUEUE", lib = "LIBRARY", all = "Everything, shuffled", back = "back", noartist = "No artist",
           tracks = "TRACKS", cut = "REJECTED", scanning = "SCANNING", folders = "FOLDERS", files = "FILES", music = "MUSIC",
           refresh = "RESCAN", empty = "The library is empty: press RESCAN", noscanner = "No scanner: tools/fe_library.py and python next to mpv",
           failed = "The scan failed", albums = "alb.", one = "One track in the queue",
           folders_view = "Folders", top = "Most played", recent = "Recently added", fav = "Favourites" },
})[o.lang]
if not TXL then
    TXL = { queue = "QUEUE", lib = "LIBRARY", all = "Everything, shuffled", back = "back", noartist = "No artist", tracks = "TRACKS",
            cut = "REJECTED", scanning = "SCANNING", folders = "FOLDERS", files = "FILES", music = "MUSIC", refresh = "RESCAN",
            empty = "The library is empty: press RESCAN", noscanner = "No scanner: tools/fe_library.py and python next to mpv",
            failed = "The scan failed", albums = "alb.", one = "One track in the queue",
            folders_view = "Folders", top = "Most played", recent = "Recently added", fav = "Favourites" }
end

local LIB = { tracks = nil, artists = {}, view = "queue", level = 0, artist = nil, album = nil, scroll = 0,
              scanning = false, prog = nil, rejected = 0, scanned = nil, err = nil, poll_t = 0, inited = false }

local function lib_dir()
    return mp.command_native({ "expand-path", o.library_dir ~= "" and o.library_dir or "~~/library" })
end

local function lib_load()
    local f = io.open(utils.join_path(lib_dir(), "library.json"), "r")
    if not f then return false end
    local body = f:read("*a")
    f:close()
    local j = utils.parse_json(body)
    if not j or not j.tracks then return false end
    LIB.tracks, LIB.scanned = j.tracks, j.scanned
    local rej = 0
    for _, v in pairs(j.rejected or {}) do rej = rej + v end
    LIB.rejected = rej
    local by = {}
    LIB.artists = {}
    for _, t in ipairs(j.tracks) do
        local a = (t.a and t.a ~= "") and t.a or TXL.noartist
        local al = (t.al and t.al ~= "") and t.al or basename((utils.split_path(t.p)))
        local A = by[a]
        if not A then
            A = { name = a, albums = {}, list = {}, count = 0 }
            by[a] = A
            LIB.artists[#LIB.artists + 1] = A
        end
        local AL = A.albums[al]
        if not AL then
            AL = { name = al, year = t.y or "", tracks = {} }
            A.albums[al] = AL
            A.list[#A.list + 1] = AL
        end
        AL.tracks[#AL.tracks + 1] = t
        A.count = A.count + 1
    end
    table.sort(LIB.artists, function(x, y) return x.name:lower() < y.name:lower() end)
    for _, A in ipairs(LIB.artists) do
        table.sort(A.list, function(x, y) if x.year ~= y.year then return x.year < y.year end return x.name < y.name end)
        for _, AL in ipairs(A.list) do
            table.sort(AL.tracks, function(x, y) if (x.n or 0) ~= (y.n or 0) then return (x.n or 0) < (y.n or 0) end return x.t < y.t end)
        end
    end
    LIB.err = nil
    return true
end

local function lib_scan()
    if LIB.scanning then return end
    local script = mp.command_native({ "expand-path", "~~/tools/fe_library.py" })
    if not script or not utils.file_info(script) then
        LIB.err = TXL.noscanner
        return
    end
    LIB.scanning, LIB.prog, LIB.err = true, nil, nil
    -- "python" resolves to the one that sits next to mpv.exe (the bundle ships it for VapourSynth)
    local args = { "python", "-B", script, "scan", "--out", lib_dir(), "--quiet", "--min-sec", tostring(o.library_min_sec) }
    if o.library_roots ~= "" then args[#args + 1] = "--roots"; args[#args + 1] = o.library_roots end
    mp.command_native_async({ name = "subprocess", playback_only = false, capture_stdout = true, capture_stderr = true, args = args },
        function(ok, res)
            LIB.scanning = false
            if ok and res and res.status == 0 then lib_load() else LIB.err = (res and res.status == -3) and TXL.noscanner or TXL.failed end
            draw_static_later()
        end)
end

local function lib_age_days()
    local y, m, d, hh, mm = (LIB.scanned or ""):match("(%d+)-(%d+)-(%d+)T(%d+):(%d+)")
    if not y then return math.huge end
    return (os.time() - os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = tonumber(hh), min = tonumber(mm) })) / 86400
end

-- Play counts and ratings, the way an iPod kept them: per file, on this disk only.
local STATS = { data = {}, loaded = false }

local function stats_load()
    if STATS.loaded then return end
    STATS.loaded = true
    local f = io.open(utils.join_path(lib_dir(), "stats.json"), "r")
    if f then
        local j = utils.parse_json(f:read("*a") or "")
        f:close()
        if type(j) == "table" then STATS.data = j end
    end
end

local function stats_save()
    local dir = lib_dir()
    if not utils.file_info(dir) then
        mp.command_native({ name = "subprocess", playback_only = false, capture_stdout = true, capture_stderr = true,
                            args = (package.config:sub(1, 1) == "\\") and { "cmd", "/c", "mkdir", (dir:gsub("/", "\\")) } or { "mkdir", "-p", dir } })
    end
    local f = io.open(utils.join_path(dir, "stats.json"), "w")
    if f then
        f:write(utils.format_json(STATS.data) or "{}")
        f:close()
    end
end

local function cur_path()
    local path = mp.get_property("path")
    if not path or is_url(path) then return nil end
    return (utils.join_path(mp.get_property("working-directory", ""), path):gsub("/", "\\"))
end

local function stat_of(path)
    stats_load()
    if not path then return { plays = 0, rating = 0 } end
    local key = path:gsub("/", "\\")
    local st = STATS.data[key]
    if not st then
        st = { plays = 0, rating = 0, last = 0 }
        STATS.data[key] = st
    end
    return st
end

local function lib_init()
    if LIB.inited or not o.library then return end
    LIB.inited = true
    stats_load()
    local have = lib_load()
    if o.library_autoscan and (not have or lib_age_days() > o.library_rescan_days) then lib_scan() end
end

local function lib_poll(now)
    if not LIB.scanning or now - LIB.poll_t < 1 then return end
    LIB.poll_t = now
    local f = io.open(utils.join_path(lib_dir(), "scan_progress.json"), "r")
    if f then
        local j = utils.parse_json(f:read("*a") or "")
        f:close()
        if j then LIB.prog = j end
    end
    if LIB.view == "lib" then draw_static_later() end
end

-- put a list of tracks into the queue and start at one of them
local function lib_play(tracks, start, shuffle)
    if #tracks == 0 then return end
    start = start or 1
    S.no_autoload = true
    mp.commandv("loadfile", tracks[start].p, "replace")
    for i = start + 1, #tracks do mp.commandv("loadfile", tracks[i].p, "append") end
    for i = 1, start - 1 do
        mp.commandv("loadfile", tracks[i].p, "append")
        mp.commandv("playlist-move", tostring(mp.get_property_number("playlist-count", 1) - 1), tostring(i - 1))
    end
    if shuffle then mp.command("playlist-shuffle"); S.shuffle = true end
    LIB.view = "queue"
end

-- ---------- lyrics pane, play next, playlists, search, quality mark ----------
local TX2_EN = { text = "LYRICS", notext = "No lyrics: put a .lrc file next to the track", playlists = "Playlists",
                 save = "SAVE AS PLAYLIST", saved = "Playlist saved", nextup = "Plays next", search = "SEARCH", found = "FOUND",
                 hires = "HI-RES", lossless = "LOSSLESS", lossy = "COMPRESSED" }
local TX2 = ({
    ru = { text = "ТЕКСТ", notext = "Текста нет: положи файл .lrc рядом с треком", playlists = "Плейлисты",
           save = "СОХРАНИТЬ ПЛЕЙЛИСТ", saved = "Плейлист сохранён", nextup = "Следующим", search = "ПОИСК", found = "НАЙДЕНО",
           hires = "HI-RES", lossless = "БЕЗ ПОТЕРЬ", lossy = "СЖАТЫЙ" },
    en = TX2_EN,
})[o.lang] or TX2_EN

local SRCH = { on = false, q = "", found = 0 }
local PL = { count = 0 }
local search_begin, search_end          -- defined with the rest of the input code

-- lower case for ASCII and Russian letters (Lua's own lower only knows ASCII)
local function fold(s)
    s = s:lower()
    s = s:gsub("\208([\144-\159])", function(c) return "\208" .. string.char(c:byte() + 32) end)
    s = s:gsub("\208([\160-\175])", function(c) return "\209" .. string.char(c:byte() - 32) end)
    return (s:gsub("\208\129", "\209\145"))
end

-- every word of the query has to be in the title, the artist or the album
local function lib_search(query)
    local words = {}
    for w in fold(query):gmatch("%S+") do words[#words + 1] = w end
    local out = {}
    if #words == 0 then return out end
    for _, t in ipairs(LIB.tracks or {}) do
        if not t._f then t._f = fold((t.t or "") .. " " .. (t.a or "") .. " " .. (t.al or "")) end
        local hit = true
        for _, w in ipairs(words) do
            if not t._f:find(w, 1, true) then hit = false; break end
        end
        if hit then out[#out + 1] = t end
    end
    return out
end

local function ensure_dir(dir)
    if utils.file_info(dir) then return end
    mp.command_native({ name = "subprocess", playback_only = false, capture_stdout = true, capture_stderr = true,
                        args = (package.config:sub(1, 1) == "\\") and { "cmd", "/c", "mkdir", (dir:gsub("/", "\\")) } or { "mkdir", "-p", dir } })
end

-- Playlists are plain .m3u8 files in ~~/library/playlists: any other player opens them too.
local function pl_dir() return utils.join_path(lib_dir(), "playlists") end

local function pl_list()
    local out = {}
    for _, f in ipairs(utils.readdir(pl_dir(), "files") or {}) do
        if f:lower():match("%.m3u8?$") then out[#out + 1] = f end
    end
    table.sort(out, function(x, y) return x > y end)          -- named by date: the newest first
    PL.count = #out
    return out
end

local function pl_save()
    local items = mp.get_property_native("playlist") or {}
    if #items == 0 then return nil end
    ensure_dir(pl_dir())
    local name = os.date("%Y-%m-%d %H-%M-%S")
    local f = io.open(utils.join_path(pl_dir(), name .. ".m3u8"), "w")
    if not f then return nil end
    f:write("#EXTM3U\n")
    local wd = mp.get_property("working-directory", "")
    for _, e in ipairs(items) do
        local p = e.filename
        if p and not is_url(p) then p = utils.join_path(wd, p) end
        if p then f:write(p, "\n") end
    end
    f:close()
    pl_list()
    return name
end

local function pl_open(file)
    S.no_autoload = true
    mp.commandv("loadlist", utils.join_path(pl_dir(), file), "replace")
    LIB.view = "queue"
end

-- "play next", the On-The-Go of a 2004 player: a track from the library goes
-- right behind the one that is playing, a row of the queue is moved there
local function play_next(t)
    mp.commandv("loadfile", t.p, "insert-next")
    mp.osd_message(TX2.nextup .. ": " .. (t.t or basename(t.p)), 2)
end

local function queue_next(idx)
    local cur = mp.get_property_number("playlist-pos", 0)
    local i0 = idx - 1
    if i0 == cur or i0 == cur + 1 then return end
    mp.commandv("playlist-move", tostring(i0), tostring(cur + 1))
end

-- what kind of file this is, said in one word next to the title
local LOSSLESS = { flac = true, alac = true, wavpack = true, ape = true, tta = true, truehd = true, mlp = true, tak = true }
local function quality()
    local codec = (mp.get_property("audio-codec-name") or ""):lower()
    if codec == "" then return nil end
    if not (LOSSLESS[codec] or codec:match("^pcm_") or codec:match("^dsd")) then return "lossy" end
    local sr = mp.get_property_number("audio-params/samplerate") or 0
    local fmtname = ((mp.get_property("audio-params/format") or ""):gsub("p$", ""))
    if sr > 48000 or fmtname == "s32" or fmtname == "s64" or fmtname == "float" or fmtname == "double" then return "hires" end
    return "lossless"
end

-- ---------- layout ----------
-- Design space is 1920x1080 and everything is sized to be read from a sofa:
-- nothing below 14 units, the things you actually look at are 22 and up.
local NCOL = 40          -- columns of the spectrum display, one per analyser band

-- What is engraved on the lid. The Russian set is the point: the vocabulary of
-- Soviet hi-fi (ARU for automatic gain, L and P for the channels, a model
-- number whose first digit is the quality class).
local CAP = ({
    ru = { model = "ЭНВИ-001-СТЕРЕО   ·   ПРОИГРЫВАТЕЛЬ ЦИФРОВОЙ   ·   ВЫСШАЯ ГРУППА СЛОЖНОСТИ",
           analyzer = "АНАЛИЗАТОР СПЕКТРА   дБ", peak = "УДЕРЖАНИЕ ПИКА   ·   40 ПОЛОС", off = "ВЫКЛ", on = "ВКЛ",
           l = "Л", r = "П", zero = "0 дБ", counter = "СЧЁТЧИК", total = "ВСЕГО", mains = "СЕТЬ", stereo = "СТЕРЕО",
           back = "НАЗАД", fwd = "ВПЕРЁД", start = "ПУСК  ·  ПАУЗА", shuffle = "СЛУЧ.", rep = "ПОВТОР", spec = "СПЕКТР",
           agc = "АРУ", sleep = "СОН", all = "ВСЁ", one = "ОДИН", track = "ТРЕК", album = "АЛЬБОМ", min = "МИН",
           tone = "ТЕМБР", volume = "ГРОМКОСТЬ", price = "ЦЕНА 220 р.", tones = { "РОВНО", "ЛАМПА", "БАС", "ГОЛОС", "КАРАОКЕ" } },
    en = { model = "ENVY-001-STEREO   ·   DIGITAL AUDIO PLAYER   ·   TOP QUALITY CLASS",
           analyzer = "SPECTRUM ANALYZER   dB", peak = "PEAK HOLD   ·   40 BAND", off = "OFF", on = "ON",
           l = "L", r = "R", zero = "0 dB", counter = "COUNTER", total = "TOTAL", mains = "MAINS", stereo = "STEREO",
           back = "BACK", fwd = "FWD", start = "START  ·  PAUSE", shuffle = "RANDOM", rep = "REPEAT", spec = "SPECTR.",
           agc = "AGC", sleep = "SLEEP", all = "ALL", one = "ONE", track = "TRACK", album = "ALBUM", min = "MIN",
           tone = "TONE", volume = "VOLUME", price = "PRICE 220 r.", tones = { "FLAT", "WARM", "BASS", "VOICE", "KARAOKE" } },
})[o.lang] or nil
if not CAP then
    CAP = { model = "ENVY-001-STEREO   ·   DIGITAL AUDIO PLAYER", analyzer = "SPECTRUM ANALYZER   dB", peak = "PEAK HOLD   ·   40 BAND",
            off = "OFF", on = "ON", l = "L", r = "R", zero = "0 dB", counter = "COUNTER", total = "TOTAL", mains = "MAINS",
            stereo = "STEREO", back = "BACK", fwd = "FWD", start = "START  ·  PAUSE", shuffle = "RANDOM", rep = "REPEAT",
            spec = "SPECTR.", agc = "AGC", sleep = "SLEEP", all = "ALL", one = "ONE", track = "TRACK", album = "ALBUM", min = "MIN",
            tone = "TONE", volume = "VOLUME", price = "PRICE 220 r.", tones = { "FLAT", "WARM", "BASS", "VOICE", "KARAOKE" } }
end

local function osd_size()
    local d = mp.get_property_native("osd-dimensions")
    local W = (d and d.w and d.w > 0) and d.w or 1920
    local H = (d and d.h and d.h > 0) and d.h or 1080
    return W, H
end

local function cover_aspect()
    local w = mp.get_property_number("video-params/dw") or mp.get_property_number("current-tracks/video/demux-w")
    local h = mp.get_property_number("video-params/dh") or mp.get_property_number("current-tracks/video/demux-h")
    if w and h and w > 0 and h > 0 then return w / h end
    return nil
end

local function layout()
    local W, H = osd_size()
    S.W, S.H = W, H
    S.s = math.min(W / 1920, H / 1080)
    S.ox = (W - 1920 * S.s) / 2
    S.oy = (H - 1080 * S.s) / 2
    local l = {
        cover = { x = 96, y = 92, size = 420 },
        info = { x = 556, y = 92, w = 660, h = 420 },
        queue = { x = 1246, y = 92, w = 578, h = 420, row = 56, top = 64 },      -- the right pane: queue and library
        spec = { x = 96, y = 612, w = 1728, h = 232 },       -- the display window
        wave = { x = 96, y = 862, w = 1728, h = 40 },
        bar_top = 928, bar_y = 1006,
        lcd1 = { x = 96, y = 968, w = 220, h = 76 }, lcd2 = { x = 1604, y = 968, w = 220, h = 76 },
        -- the lid is asymmetric on purpose: keys of different sizes on the left, dials on the right
        prev = { x = 372, y = 972, w = 84, h = 72 }, play = { x = 468, y = 950, w = 176, h = 100 },
        next = { x = 656, y = 972, w = 84, h = 72 },
        tone = { x = 1212, y = 1014, r = 36 }, vol = { x = 1420, y = 1012, r = 48 },
    }
    S.lay = l
    l.lyr = { cx = 1190, y = 552, x0 = 556, x1 = 1824 }                    -- where the sung line is printed
    if SK.id == 2 then l.cover = { x = 770, y = 150, size = 380 } end      -- quiet: the sleeve sits in the middle
    -- Every skin has its own composition, not just its own paint.
    if SK.id == 1 then
        -- aero: a tall sidebar down the right (queue, library, lyrics), the spectrum under the sleeve and the title
        l.queue = { x = 1246, y = 92, w = 578, h = 752, row = 56, top = 64 }
        l.spec = { x = 96, y = 612, w = 1110, h = 232 }
        l.lyr = { cx = 881, y = 552, x0 = 556, x1 = 1206 }
    elseif SK.id == 3 then
        -- tier: the queue is a tall column on the left, the spectrum runs along the top, the sleeve hangs on the right
        l.queue = { x = 96, y = 92, w = 578, h = 752, row = 56, top = 64 }
        l.spec = { x = 714, y = 92, w = 1110, h = 200 }
        l.info = { x = 714, y = 332, w = 650, h = 420 }
        l.cover = { x = 1404, y = 332, size = 420 }
        l.lyr = { cx = 1269, y = 786, x0 = 714, x1 = 1824 }
        if o.stage then                                                    -- the keys are round lift buttons on gears
            l.prev = { x = 364, y = 958, w = 100, h = 100 }
            l.play = { x = 490, y = 938, w = 132, h = 132 }
            l.next = { x = 648, y = 958, w = 100, h = 100 }
        end
    end
    if SK.id == 1 and o.stage then                                         -- aero: the keys are round medallions, bigger than the metal ones
        l.prev = { x = 358, y = 952, w = 112, h = 112 }
        l.play = { x = 486, y = 934, w = 140, h = 140 }
        l.next = { x = 642, y = 952, w = 112, h = 112 }
    end
    local c = l.cover
    local ar = cover_aspect() or 1
    local w, h = c.size, c.size
    if ar > 1 then h = c.size / ar else w = c.size * ar end
    local x0, y0 = c.x + (c.size - w) / 2, c.y + c.size - h
    S.cov = { X(x0) / W, Y(y0) / H, U(w) / W, U(h) / H }
    if not o.stage then
        local m = { left = X(c.x) / W, right = 1 - X(c.x + c.size) / W, top = Y(c.y) / H, bottom = 1 - Y(c.y + c.size) / H }
        for k, v in pairs(m) do
            local name = "video-margin-ratio-" .. k
            v = clamp(v, 0, 0.95)
            if math.abs((mp.get_property_number(name, 0)) - v) > 0.0005 then mp.set_property_number(name, v) end
        end
    end
end

-- where the grid of the spectrum display sits inside its window (the shader uses the same numbers)
local function grid_of(sp)
    return sp.x + sp.w * 0.045, sp.y + sp.h * 0.14, sp.w * 0.935, sp.h * 0.70
end

-- the level meter window inside the "now playing" pane, and where its lamps start and end
local function meter_of(i)
    return { x = i.x + 36, y = i.y + 342, w = i.w - 72, h = 66 }
end
local function meter_x(mt, seg) return mt.x + mt.w * (0.085 + 0.895 * seg / 24) end

-- ---------- static layer ----------
local function tech_lines()
    local codec = (mp.get_property("audio-codec-name") or "?"):upper()
    local sr = mp.get_property_number("audio-params/samplerate")
    local fmtname = mp.get_property("audio-params/format") or ""
    local ch = mp.get_property_number("audio-params/channel-count")
    local br = mp.get_property_number("audio-bitrate")
    local depth = ({ u8 = "8 " .. L.bit, s16 = "16 " .. L.bit, s32 = "24/32 " .. L.bit, s64 = "64 " .. L.bit,
                     float = "32 " .. L.bit .. " float", double = "64 " .. L.bit .. " float" })[fmtname:gsub("p$", "")]
    local function khz(v) return v and ((v % 1000 == 0) and ("%d kHz"):format(v / 1000) or ("%.1f kHz"):format(v / 1000)) or nil end
    local function chn(n, name) return n == 1 and L.ch1 or n == 2 and L.ch2 or name or (n and (n .. " ch")) end
    local src = { codec }
    if khz(sr) then src[#src + 1] = khz(sr) end
    if depth then src[#src + 1] = depth end
    if ch then src[#src + 1] = chn(ch, mp.get_property("audio-params/hr-channels")) end
    if br and br > 0 then src[#src + 1] = ("%d kbps"):format(math.floor(br / 1000 + 0.5)) end

    local osr = mp.get_property_number("audio-out-params/samplerate")
    local ofmt = mp.get_property("audio-out-params/format") or ""
    local och = mp.get_property_number("audio-out-params/channel-count")
    local out = { mp.get_property("current-ao") or "?" }
    if khz(osr) then out[#out + 1] = khz(osr) end
    if ofmt ~= "" then out[#out + 1] = ofmt:gsub("p$", "") end
    if och then out[#out + 1] = chn(och, mp.get_property("audio-out-params/hr-channels")) end
    local verdict, good
    if ofmt:match("^spdif") then verdict, good = L.passthrough, true
    elseif sr and osr then
        good = (sr == osr)
        verdict = good and L.exact or (L.resample .. " " .. khz(sr) .. " > " .. khz(osr))
    end
    local rg = mp.get_property("replaygain", "no")
    if S.eq > 1 or rg ~= "no" then
        local what = {}
        if S.eq > 1 then what[#what + 1] = TX.eq[EQ[S.eq].id] end
        if rg ~= "no" then what[#what + 1] = "ReplayGain" end
        verdict, good = TX.shaped .. ": " .. table.concat(what, ", "), false
    end
    return table.concat(src, " · "), table.concat(out, " · "), verdict, good
end

local function track_names()
    local meta = mp.get_property_native("metadata") or {}
    local function tag(...)
        for _, k in ipairs({ ... }) do
            for mk, mv in pairs(meta) do if mk:lower() == k and mv ~= "" then return mv end end
        end
    end
    local title = tag("title")
    local artist = tag("artist", "album_artist", "albumartist")
    if not title then
        -- no tags: "Artist - Title.mp3" is how untagged files are usually named
        local name = mp.get_property("filename/no-ext") or strip_ext(basename(mp.get_property("filename") or ""))
        local a1, t1 = name:match("^(.-)%s+%-%s+(.+)$")
        if not a1 then a1, t1 = name:match("^(.-)%s+\226\128[\147\148]%s+(.+)$") end   -- en dash, em dash
        if a1 and t1 and not artist and not a1:match("^%d+$") then artist, title = a1, t1
        else title = (t1 and a1:match("^%d+$")) and t1 or name end
    end
    local date = tag("date", "year", "originaldate")
    return title, artist or L.unknown, tag("album"), date and tostring(date):match("%d%d%d%d")
end

local function upper(s2)
    -- ASCII and Russian letters to capitals (Lua's own upper only knows ASCII)
    s2 = s2:upper()
    s2 = s2:gsub("\208([\176-\191])", function(c) return "\208" .. string.char(c:byte() - 32) end)
    s2 = s2:gsub("\209([\128-\143])", function(c) return "\208" .. string.char(c:byte() + 32) end)
    return (s2:gsub("\209\145", "\208\129"))
end

-- a push button of the bar: brushed plate, engraved caption, a little LED
local function plate(a, id, x, y, str, lit, act)
    str = upper(str)
    local wch = 46 + (#str:gsub("[\128-\191]", "")) * 12.4
    local x0, y0, x1, y1 = X(x), Y(y - 20), X(x + wch), Y(y + 20)
    rrect(a, x0 + U(1), y0 + U(3), x1 + U(1), y1 + U(4), U(9), P.ink, 0x70, ("\\blur%.1f"):format(U(3)))
    gradient(a, x0, y0, x1, y1, U(9), P.chrome, P.steel2, 0, 0, 8)
    gradient(a, x0 + U(2), y0 + U(2), x1 - U(2), (y0 + y1) / 2, U(7), P.white, P.white, 0x90, 0xE8, 3)
    rframe(a, x0, y0, x1, y1, U(9), P.ink, 0x90, math.max(1, U(1.2)))
    gel(a, x0 + U(19), (y0 + y1) / 2, U(6), lit and P.gold or P.steel2, lit and P.amber or P.ink, false, lit and P.amber or nil)
    head(a, x0 + U(34), (y0 + y1) / 2, 4, U(15), P.ink, str, 0x18, nil, false)
    S.hits[#S.hits + 1] = { id = id, static = true, r = U(9), x0 = x0, y0 = y0, x1 = x1, y1 = y1, act = act }
    return x + wch + 12
end

-- ---------- the quiet skin ----------
local QUIET = { x0 = 560, x1 = 1360, y = 812 }

local function draw_quiet_static(a)
    if not S.stage_on then rect(a, 0, 0, S.W, S.H, P.fog, 0) end           -- no shader: a flat mist
    local title, artist, album, year = track_names()
    local box = { X(260), Y(540), X(1660), Y(1080) }
    head(a, X(960), Y(628), 5, U(50), P.graphite, title, 0x08, box, false)
    text(a, X(960), Y(694), 5, 400, U(28), P.graphite, artist, 0x48, box, false)
    if album then text(a, X(960), Y(736), 5, 400, U(20), P.graphite, year and (album .. " · " .. year) or album, 0x78, box, false) end
    rect(a, X(QUIET.x0), Y(QUIET.y), X(QUIET.x1), Y(QUIET.y) + math.max(1, U(1.5)), P.graphite, 0xB0)
    S.wave_rect = { X(QUIET.x0), Y(QUIET.y - 14), X(QUIET.x1), Y(QUIET.y + 14) }
    S.queue_rect, S.playing_row, S.ticker = nil, nil, nil
    local t = a.text
    if t ~= S.last_static then
        S.last_static = t
        ov_static.res_x, ov_static.res_y, ov_static.data = S.W, S.H, t
        ov_static:update()
    end
end

local function draw_quiet_dynamic(a, mpos)
    local dur = mp.get_property_number("duration", 0)
    local tp = mp.get_property_number("time-pos", 0)
    local frac = (dur > 0) and clamp(tp / dur, 0, 1) or 0
    if S.drag and S.wave_rect then frac = clamp((mpos.x - S.wave_rect[1]) / (S.wave_rect[3] - S.wave_rect[1]), 0, 1) end
    S.prog = frac
    local px = X(QUIET.x0 + (QUIET.x1 - QUIET.x0) * frac)
    rect(a, X(QUIET.x0), Y(QUIET.y) - U(1), px, Y(QUIET.y) + U(2.5), P.graphite, 0x10)
    rrect(a, px - U(6), Y(QUIET.y) - U(5.2), px + U(6), Y(QUIET.y) + U(6.8), U(6), P.graphite, 0)
    text(a, X(QUIET.x0 - 18), Y(QUIET.y), 6, 400, U(20), P.graphite, fmt_time(S.drag and frac * dur or tp), 0x40, nil, false)
    text(a, X(QUIET.x1 + 18), Y(QUIET.y), 4, 400, U(20), P.graphite, fmt_time(dur), 0x40, nil, false)
    local paused = mp.get_property_bool("pause", false)
    S.paused = paused
    if S.lyrics then
        local cur, _, li = lyric_at(tp + 0.15)
        S.lyric, S.lyric_idx = cur, li
        if cur and cur ~= "" then
            text(a, X(960), Y(880), 5, 400, U(26), P.graphite, cur, 0x30, { X(260), Y(840), X(1660), Y(920) }, false)
        end
    else
        S.lyric, S.lyric_idx = nil, nil
    end
    -- the controls come up when the mouse moves and fade out three seconds later; on pause they stay
    local idle = mp.get_time() - (S.mouse_t or -10)
    local vis = paused and 1 or clamp(1 - (idle - 2.2) / 0.8, 0, 1)
    local al = math.floor(0x20 + (1 - vis) * (0xFF - 0x20))
    local function btn(id, cx, w, act, draw_icon)
        local x0, y0, x1, y1 = X(cx - w / 2), Y(940), X(cx + w / 2), Y(1010)
        if vis > 0 then
            if S.hover and S.hover.id == id then rrect(a, x0, y0, x1, y1, U(12), P.graphite, 0xE0) end
            a:new_event()
            a:append(("{\\an7\\pos(0,0)\\bord0\\shad0%s}"):format(fill(P.graphite, al)))
            a:draw_start(); draw_icon(a, (x0 + x1) / 2, (y0 + y1) / 2, U(1)); a:draw_stop()
        end
        S.dyn_hits[#S.dyn_hits + 1] = { id = id, x0 = x0, y0 = y0, x1 = x1, y1 = y1, act = act }
    end
    btn("prev", 860, 80, function() mp.commandv("playlist-prev", "weak") end, function(d, cx, cy, u)
        d:rect_cw(cx - 13 * u, cy - 12 * u, cx - 8 * u, cy + 12 * u)
        d:move_to(cx + 12 * u, cy - 12 * u); d:line_to(cx + 12 * u, cy + 12 * u); d:line_to(cx - 7 * u, cy)
    end)
    btn("play", 960, 96, function() mp.commandv("cycle", "pause") end, function(d, cx, cy, u)
        if paused then
            d:move_to(cx - 11 * u, cy - 17 * u); d:line_to(cx + 18 * u, cy); d:line_to(cx - 11 * u, cy + 17 * u)
        else
            d:rect_cw(cx - 13 * u, cy - 15 * u, cx - 4 * u, cy + 15 * u)
            d:rect_cw(cx + 4 * u, cy - 15 * u, cx + 13 * u, cy + 15 * u)
        end
    end)
    btn("next", 1060, 80, function() mp.commandv("playlist-next", "weak") end, function(d, cx, cy, u)
        d:rect_cw(cx + 8 * u, cy - 12 * u, cx + 13 * u, cy + 12 * u)
        d:move_to(cx - 12 * u, cy - 12 * u); d:line_to(cx + 7 * u, cy); d:line_to(cx - 12 * u, cy + 12 * u)
    end)
    if vis > 0 then head(a, X(1630), Y(975), 5, U(15), P.graphite, (o.lang == "ru") and "ОБЛИК" or "LOOK", al, nil, false) end
    S.dyn_hits[#S.dyn_hits + 1] = { id = "skin", x0 = X(1540), y0 = Y(950), x1 = X(1720), y1 = Y(1000),
                                    act = function() mp.commandv("script-message", "music-skin", "next") end }
    local t = a.text
    if t ~= S.last_dyn then
        S.last_dyn = t
        ov_dyn.res_x, ov_dyn.res_y, ov_dyn.data = S.W, S.H, t
        ov_dyn:update()
    end
end

local function draw_static()
    local l = S.lay
    local a = assdraw.ass_new()
    S.hits = {}
    if SK.id == 2 then return draw_quiet_static(a) end

    -- the badge and the credit: what a device carries on its lid
    head(a, X(96), Y(52), 4, U(28), P.white, "FREE ENVY", 0x10)
    head(a, X(338), Y(56), 4, U(14), P.white, (SK.id == 0) and CAP.model or ((o.lang == "ru") and SK.ru or SK.en), 0x70)
    if SK.id == 1 then          -- aero: fullwidth letters and katakana for "music", the way vaporwave sleeves were lettered
        text(a, X(430), Y(56), 4, 400, U(16), P.white, "Ａ Ｅ Ｒ Ｏ　　ミュージック　　２ ０ ０ ７", 0x50)
    end
    text(a, X(1824), Y(56), 6, 400, U(16), P.white, ((o.lang == "ru") and SK.credit_ru or SK.credit_en) or L.credit, 0x78)

    -- now playing
    local i = l.info
    glass(a, X(i.x), Y(i.y), X(i.x + i.w), Y(i.y + i.h), U(18))
    local ix, iw = i.x + 36, i.w - 72
    local clip = { X(ix), Y(i.y), X(ix + iw), Y(i.y + i.h) }
    local pos = mp.get_property_number("playlist-pos-1", 1)
    local cnt = mp.get_property_number("playlist-count", 1)
    head(a, X(ix), Y(i.y + 36), 4, U(16), P.white, upper(L.now), 0x50)
    if cnt > 1 then lcd(a, X(ix + iw), Y(i.y + 36), 6, U(22), P.sky, ("%02d-%02d"):format(pos, cnt), 0x10) end
    local title, artist, album, year = track_names()
    local n = #title:gsub("[\128-\191]", "")
    local ts = clamp(iw / 0.70 / math.max(n, 1), 40, 54)
    -- A title that does not fit even at the smallest size runs as a ticker
    -- (drawn in the dynamic layer); otherwise it is printed once, here.
    local tw = n * ts * 0.70
    if not S.ticker or S.ticker.text ~= title then S.title_t0 = mp.get_time() end      -- a new title types itself in
    S.ticker = { text = title, size = ts, width = tw, x = ix, y = i.y + 96, w = iw, clip = clip, run = tw > iw + 4 }
    -- five stars, as on an iPod: click one to rate, click the same one again to clear
    local st = stat_of(cur_path())
    for k = 1, 5 do
        local sx, sy, sr = ix + 214 + (k - 1) * 28, i.y + 36, 10
        a:new_event()
        if k <= (st.rating or 0) then
            a:append(("{\\an7\\pos(0,0)\\bord0\\shad0%s}"):format(fill(P.gold, 0)))
        else
            a:append(("{\\an7\\pos(0,0)\\shad0\\bord%.1f\\1a&HFF&\\3c&H%s&\\3a&H70&}"):format(math.max(1, U(1.3)), bgr(P.white)))
        end
        a:draw_start()
        for j = 0, 9 do
            local ar = math.rad(-90 + 36 * j)
            local rr = (j % 2 == 0) and sr or sr * 0.44
            local qx, qy = X(sx + math.cos(ar) * rr), Y(sy + math.sin(ar) * rr)
            if j == 0 then a:move_to(qx, qy) else a:line_to(qx, qy) end
        end
        a:draw_stop()
        S.hits[#S.hits + 1] = { id = "star" .. k, static = true, r = U(8), x0 = X(sx - 13), y0 = Y(sy - 14), x1 = X(sx + 13), y1 = Y(sy + 14),
                                act = function()
                                    local s2 = stat_of(cur_path())
                                    s2.rating = (s2.rating == k) and 0 or k
                                    stats_save()
                                    S.last_static = ""
                                end }
    end
    -- the quality mark: a small framed word, lit by what the file really is
    do
        local ql = quality()
        if ql then
            local str = TX2[ql]
            local col = (ql == "hires") and P.gold or ((ql == "lossless") and P.lime or P.white)
            local qx, qy = ix + 356, i.y + 36
            local qw = (#str:gsub("[\128-\191]", "")) * 9.9 + 20
            rframe(a, X(qx), Y(qy - 13), X(qx + qw), Y(qy + 13), U(6), col, ql == "lossy" and 0x80 or 0x20, math.max(1, U(1.3)))
            head(a, X(qx + qw / 2), Y(qy), 5, U(12), col, str, ql == "lossy" and 0x60 or 0x08)
        end
    end
    clip = { X(ix), Y(i.y), X((S.stage_on and SK.id == 0) and 980 or (ix + iw)), Y(i.y + i.h) }      -- the cassette window sits to the right
    text(a, X(ix), Y(i.y + 152), 4, 700, U(32), P.sky, artist, 0, clip)
    if album then
        text(a, X(ix), Y(i.y + 194), 4, 400, U(24), P.white, year and (album .. " · " .. year) or album, 0x30, clip)
    end
    clip = { X(ix), Y(i.y), X(ix + iw), Y(i.y + i.h) }
    rect(a, X(ix), Y(i.y + 222), X(ix + iw), Y(i.y + 222) + math.max(1, U(1.5)), P.white, 0xB0)

    local src, out, verdict, good = tech_lines()
    head(a, X(ix), Y(i.y + 250), 4, U(14), P.white, upper(L.source), 0x58)
    text(a, X(ix + 136), Y(i.y + 250), 4, 700, U(22), P.white, src, 0, clip)
    head(a, X(ix), Y(i.y + 286), 4, U(14), P.white, upper(L.output), 0x58)
    text(a, X(ix + 136), Y(i.y + 286), 4, 700, U(22), P.white, out, 0, clip)
    if verdict then
        gel(a, X(ix + 146), Y(i.y + 326), U(9), good and P.lime or P.gold, good and P.green or P.amber, false, good and P.green or P.amber)
        text(a, X(ix + 168), Y(i.y + 326), 4, 700, U(20), good and P.green or P.gold, verdict, 0, clip)
    end

    -- level meter: marks and the dB scale printed on its glass (the lamps are in the shader)
    local mt = meter_of(i)
    if not S.stage_on then rrect(a, X(mt.x), Y(mt.y), X(mt.x + mt.w), Y(mt.y + mt.h), U(8), P.ink, 0x40) end
    head(a, X(mt.x + 16), Y(mt.y + mt.h * 0.25), 4, U(15), P.white, CAP.l, 0x20, nil, false)
    head(a, X(mt.x + 16), Y(mt.y + mt.h * 0.75), 4, U(15), P.white, CAP.r, 0x20, nil, false)
    for _, db in ipairs({ -50, -40, -30, -20, -10, 0 }) do
        local seg = (db + 60) / 60 * 24
        head(a, X(meter_x(mt, seg) - (db == 0 and 8 or 0)), Y(mt.y + mt.h * 0.5), db == 0 and 6 or 5, U(12), db >= -5 and P.amber or P.white,
            db == 0 and CAP.zero or tostring(db), 0x38, nil, false)
    end

    -- the right pane: two tabs, the queue and the library
    do
        local q = l.queue
        glass(a, X(q.x), Y(q.y), X(q.x + q.w), Y(q.y + q.h), U(18))
        local function tab(id, x, str, on, act)
            local wch = (#str:gsub("[\128-\191]", "")) * 13.2 + 8
            head(a, X(x), Y(q.y + 36), 4, U(16), P.white, str, on and 0 or 0x70)
            if on then rect(a, X(x), Y(q.y + 52), X(x + wch), Y(q.y + 52) + math.max(2, U(3)), P.amber, 0) end
            S.hits[#S.hits + 1] = { id = id, static = true, r = U(8), x0 = X(x - 8), y0 = Y(q.y + 16), x1 = X(x + wch + 8), y1 = Y(q.y + 58), act = act }
            return x + wch + 26
        end
        local tx = tab("tab_queue", q.x + 32, TXL.queue, LIB.view == "queue", function() LIB.view = "queue"; search_end(); S.last_static = "" end)
        if o.library then
            tx = tab("tab_lib", tx, TXL.lib, LIB.view == "lib", function() LIB.view = "lib"; lib_init(); S.last_static = "" end)
        end
        tab("tab_text", tx, TX2.text, LIB.view == "text", function() LIB.view = "text"; search_end(); S.ly_user_t = nil; S.last_static = "" end)
        S.queue_rect = { X(q.x), Y(q.y), X(q.x + q.w), Y(q.y + q.h) }

        if LIB.view == "text" then
            -- the lyrics as a column: sung lines dim, the current one bright, a click on a line jumps to it
            local ly = S.lyrics
            if ly then
                lcd(a, X(q.x + q.w - 32), Y(q.y + 36), 6, U(22), P.sky, ("%02d"):format(#ly), 0x10)
                local rh = 40
                local top = q.top + 2
                local rows = math.floor((q.h - top - 14) / rh)
                local cur = S.lyric_idx or 0
                local maxs = math.max(0, #ly - rows)
                if S.ly_user_t and mp.get_time() - S.ly_user_t < 6 then
                    S.ly_scroll = clamp(S.ly_scroll or 0, 0, maxs)
                else
                    S.ly_user_t = nil
                    S.ly_scroll = clamp(cur - math.ceil(rows / 2), 0, maxs)
                end
                for r = 1, rows do
                    local idx = S.ly_scroll + r
                    local ln = ly[idx]
                    if not ln then break end
                    local y0 = q.y + top + (r - 1) * rh
                    local rc = { X(q.x + 16), Y(y0), X(q.x + q.w - 16), Y(y0 + rh - 4) }
                    local my = y0 + (rh - 4) / 2
                    local now_line = (idx == cur)
                    if now_line then
                        gradient(a, rc[1], rc[2], rc[3], rc[4], U(10), P.sky, P.deep, 0x60, 0x78, 6)
                        rect(a, rc[1], rc[2] + U(6), rc[1] + math.max(2, U(4)), rc[4] - U(6), P.amber, 0)
                    end
                    local str = (ln.text ~= "") and ln.text or "· · ·"
                    text(a, X(q.x + 36), Y(my), 4, now_line and 700 or 400, U(now_line and 24 or 22), P.white, str,
                        now_line and 0 or ((idx < cur) and 0x98 or 0x38), { X(q.x + 36), Y(y0), X(q.x + q.w - 30), Y(y0 + rh) })
                    S.hits[#S.hits + 1] = { id = "ly" .. idx, static = true, r = U(10), x0 = rc[1], y0 = rc[2], x1 = rc[3], y1 = rc[4],
                                            act = function()
                                                mp.commandv("no-osd", "seek", tostring(ln.t), "absolute+exact")
                                                S.ly_user_t = nil
                                            end }
                end
                if #ly > rows then
                    local track = rows * rh
                    local th = track * rows / #ly
                    local ty = q.y + top + (track - th) * S.ly_scroll / (#ly - rows)
                    rrect(a, X(q.x + q.w - 11), Y(ty), X(q.x + q.w - 6), Y(ty + th), U(2.5), P.white, 0x90)
                end
            else
                text(a, X(q.x + q.w / 2), Y(q.y + q.h / 2), 5, 400, U(20), P.white, TX2.notext, 0x60,
                    { X(q.x + 20), Y(q.y), X(q.x + q.w - 20), Y(q.y + q.h) })
            end
        elseif LIB.view == "queue" then
            lcd(a, X(q.x + q.w - 32), Y(q.y + 36), 6, U(22), P.sky, ("%02d"):format(#S.queue), 0x10)
            -- the foot: keep this queue as a playlist
            do
                local fy = q.y + q.h - 15
                head(a, X(q.x + q.w - 32), Y(fy), 6, U(12), P.sky, TX2.save, 0x10)
                S.hits[#S.hits + 1] = { id = "q_save", static = true, r = U(6), x0 = X(q.x + q.w - 250), y0 = Y(fy - 12), x1 = X(q.x + q.w - 20), y1 = Y(fy + 12),
                                        act = function()
                                            local name = pl_save()
                                            mp.osd_message(name and (TX2.saved .. ": " .. name) or "?", 3)
                                        end }
            end
            local rows = math.floor((q.h - q.top - 12) / q.row)
            local cur = 1
            for k, e in ipairs(S.queue) do if e.current then cur = k end end
            if not S.scroll_user then S.scroll = clamp(cur - math.ceil(rows / 2), 0, math.max(0, #S.queue - rows)) end
            S.scroll = clamp(S.scroll, 0, math.max(0, #S.queue - rows))
            for r = 1, rows do
                local idx = S.scroll + r
                local e = S.queue[idx]
                if not e then break end
                local y0 = q.y + q.top + (r - 1) * q.row
                local rc = { X(q.x + 16), Y(y0), X(q.x + q.w - 16), Y(y0 + q.row - 8) }
                if e.current then
                    gradient(a, rc[1], rc[2], rc[3], rc[4], U(10), P.sky, P.deep, 0x50, 0x68, 6)
                    rframe(a, rc[1], rc[2], rc[3], rc[4], U(10), P.white, 0x70, math.max(1, U(1.2)))
                    S.playing_row = { x = q.x + q.w - 70, y = y0 + (q.row - 8) / 2 }      -- little live bars go here
                end
                local my = y0 + (q.row - 8) / 2
                lcd(a, X(q.x + 36), Y(my), 4, U(20), P.white, ("%02d"):format(idx), e.current and 0x10 or 0x80)
                text(a, X(q.x + 88), Y(my), 4, e.current and 700 or 400, U(26), P.white, e.title, e.current and 0 or 0x28,
                    { X(q.x + 88), Y(y0), X(q.x + q.w - (e.current and 90 or 30)), Y(y0 + q.row) })
                S.hits[#S.hits + 1] = { id = "q" .. idx, static = true, r = U(10), x0 = rc[1], y0 = rc[2], x1 = rc[3], y1 = rc[4],
                                        act = function() mp.commandv("playlist-play-index", tostring(idx - 1)) end,
                                        alt = function() queue_next(idx) end }
            end
            if #S.queue > rows then
                local track = q.h - q.top - 12
                local th = track * rows / #S.queue
                local ty = q.y + q.top + (track - th) * S.scroll / (#S.queue - rows)
                rrect(a, X(q.x + q.w - 11), Y(ty), X(q.x + q.w - 6), Y(ty + th), U(2.5), P.white, 0x90)
            end
        else
            -- the library: artists, then the albums of one, then the tracks of an album
            local rh = 44
            local top = q.top + 2
            local rows = math.floor((q.h - top - 44) / rh)
            local list = {}
            if LIB.tracks and #LIB.tracks > 0 then
                local function open_list(name, tracks, back)
                    LIB.level, LIB.album, LIB.back, LIB.scroll = 2, { name = name, year = "", tracks = tracks }, back, 0
                end
                if SRCH.q == "" then SRCH.found = 0 end
                if SRCH.q ~= "" then
                    -- a search is on: one flat list of what matches, whatever level was open
                    local found = lib_search(SRCH.q)
                    SRCH.found = #found
                    list[#list + 1] = { main = "‹  " .. TX2.found, right = tostring(#found), strong = true,
                                        act = function() SRCH.q = ""; search_end(); LIB.scroll = 0 end }
                    for k, t in ipairs(found) do
                        list[#list + 1] = { main = t.t, sub = t.a,
                                            act = function() lib_play(found, k); SRCH.q = ""; search_end() end,
                                            alt = function() play_next(t) end }
                    end
                elseif LIB.level == 0 then
                    list[#list + 1] = { main = TXL.all, right = tostring(#LIB.tracks), strong = true,
                                        act = function() lib_play(LIB.tracks, 1, true) end }
                    -- the lists a player of 2005 built by itself
                    local top, fav, recent = {}, {}, {}
                    for _, t in ipairs(LIB.tracks) do
                        local st = STATS.data[(t.p:gsub("/", "\\"))]
                        if st and (st.plays or 0) > 0 then top[#top + 1] = t end
                        if st and (st.rating or 0) >= 4 then fav[#fav + 1] = t end
                        recent[#recent + 1] = t
                    end
                    local function plays(t) local st = STATS.data[(t.p:gsub("/", "\\"))]; return st and st.plays or 0 end
                    table.sort(top, function(x, y) return plays(x) > plays(y) end)
                    table.sort(recent, function(x, y) return (x._m or 0) > (y._m or 0) end)
                    while #top > 25 do top[#top] = nil end
                    while #recent > 50 do recent[#recent] = nil end
                    list[#list + 1] = { main = TXL.folders_view, right = "›", act = function() LIB.level, LIB.scroll = 3, 0 end }
                    list[#list + 1] = { main = TXL.top, right = tostring(#top), act = function() open_list(TXL.top, top, 0) end }
                    list[#list + 1] = { main = TXL.recent, right = tostring(#recent), act = function() open_list(TXL.recent, recent, 0) end }
                    list[#list + 1] = { main = TXL.fav, right = tostring(#fav), act = function() open_list(TXL.fav, fav, 0) end }
                    list[#list + 1] = { main = TX2.playlists, right = tostring(#pl_list()), act = function() LIB.level, LIB.scroll = 4, 0 end }
                    for _, A in ipairs(LIB.artists) do
                        list[#list + 1] = { main = A.name, right = tostring(A.count),
                                            act = function() LIB.level, LIB.artist, LIB.scroll = 1, A, 0 end }
                    end
                elseif LIB.level == 1 and LIB.artist then
                    list[#list + 1] = { main = "‹  " .. LIB.artist.name, strong = true, act = function() LIB.level, LIB.scroll = 0, 0 end }
                    for _, AL in ipairs(LIB.artist.list) do
                        list[#list + 1] = { main = AL.name, right = (AL.year ~= "" and (AL.year .. "  ") or "") .. #AL.tracks,
                                            act = function() LIB.level, LIB.album, LIB.back, LIB.scroll = 2, AL, 1, 0 end }
                    end
                elseif LIB.level == 3 then
                    -- folders, as the players without a tag database browsed
                    list[#list + 1] = { main = "‹  " .. TXL.folders_view, strong = true, act = function() LIB.level, LIB.scroll = 0, 0 end }
                    local by, order = {}, {}
                    for _, t in ipairs(LIB.tracks) do
                        local dir = (utils.split_path(t.p))
                        if not by[dir] then by[dir] = {}; order[#order + 1] = dir end
                        by[dir][#by[dir] + 1] = t
                    end
                    table.sort(order)
                    for _, dir in ipairs(order) do
                        local tr = by[dir]
                        list[#list + 1] = { main = basename(dir), right = tostring(#tr), act = function() open_list(basename(dir), tr, 3) end }
                    end
                elseif LIB.level == 4 then
                    -- playlists saved from the queue
                    list[#list + 1] = { main = "‹  " .. TX2.playlists, strong = true, act = function() LIB.level, LIB.scroll = 0, 0 end }
                    for _, f in ipairs(pl_list()) do
                        list[#list + 1] = { main = strip_ext(f), right = "›", act = function() pl_open(f) end }
                    end
                elseif LIB.level == 2 and LIB.album then
                    local AL = LIB.album
                    list[#list + 1] = { main = "‹  " .. AL.name, strong = true, act = function() LIB.level, LIB.scroll = LIB.back or 1, 0 end }
                    for k, t in ipairs(AL.tracks) do
                        list[#list + 1] = { left = ("%02d"):format((t.n and t.n > 0 and LIB.back == 1) and t.n or k), main = t.t,
                                            right = (t.d and t.d > 0) and fmt_time(t.d) or nil,
                                            act = function() lib_play(AL.tracks, k) end,
                                            alt = function() play_next(t) end }
                    end
                end
            end
            LIB.scroll = clamp(LIB.scroll, 0, math.max(0, #list - rows))
            for r = 1, rows do
                local it = list[LIB.scroll + r]
                if not it then break end
                local y0 = q.y + top + (r - 1) * rh
                local rc = { X(q.x + 16), Y(y0), X(q.x + q.w - 16), Y(y0 + rh - 4) }
                local my = y0 + (rh - 4) / 2
                local lx = q.x + 34
                if it.left then
                    lcd(a, X(lx), Y(my), 4, U(18), P.white, it.left, 0x70)
                    lx = lx + 48
                end
                text(a, X(lx), Y(my), 4, it.strong and 700 or 400, U(22), it.strong and P.sky or P.white, it.main, it.strong and 0 or 0x18,
                    { X(lx), Y(y0), X(q.x + q.w - ((it.sub and it.sub ~= "") and 240 or (it.right and 110 or 30))), Y(y0 + rh) })
                if it.right then lcd(a, X(q.x + q.w - 32), Y(my), 6, U(18), P.white, it.right, 0x60) end
                if it.sub and it.sub ~= "" then      -- a search result carries its artist on the right
                    text(a, X(q.x + q.w - 32), Y(my), 6, 400, U(18), P.sky, it.sub, 0x30, { X(q.x + q.w - 230), Y(y0), X(q.x + q.w - 30), Y(y0 + rh) })
                end
                S.hits[#S.hits + 1] = { id = "lib" .. r, static = true, r = U(8), x0 = rc[1], y0 = rc[2], x1 = rc[3], y1 = rc[4],
                                        act = function() it.act(); S.last_static = "" end,
                                        alt = it.alt and function() it.alt(); S.last_static = "" end or nil }
            end
            -- the search box, in the header next to the tabs: click it or press "/" and type
            do
                local bx0, bx1, by0, by1 = q.x + q.w - 186, q.x + q.w - 24, q.y + 20, q.y + 52
                rrect(a, X(bx0), Y(by0), X(bx1), Y(by1), U(8), P.ink, 0x70)
                rframe(a, X(bx0), Y(by0), X(bx1), Y(by1), U(8), SRCH.on and P.amber or P.white, SRCH.on and 0x10 or 0xA0, math.max(1, U(1.3)))
                if SRCH.q == "" and not SRCH.on then
                    head(a, X(bx0 + 14), Y((by0 + by1) / 2), 4, U(12), P.white, TX2.search, 0x70)
                else
                    text(a, X(bx0 + 12), Y((by0 + by1) / 2), 4, 700, U(18), P.white, SRCH.q .. (SRCH.on and "_" or ""), 0,
                        { X(bx0 + 8), Y(by0), X(bx1 - 8), Y(by1) })
                end
                S.hits[#S.hits + 1] = { id = "lib_search", static = true, r = U(8), x0 = X(bx0), y0 = Y(by0), x1 = X(bx1), y1 = Y(by1),
                                        act = function() if SRCH.on then search_end() else search_begin() end end }
            end
            if #list > rows then
                local track = rows * rh
                local th = track * rows / #list
                local ty = q.y + top + (track - th) * LIB.scroll / (#list - rows)
                rrect(a, X(q.x + q.w - 11), Y(ty), X(q.x + q.w - 6), Y(ty + th), U(2.5), P.white, 0x90)
            end
            -- the foot: what was found, what was thrown out, and the rescan key
            local fy = q.y + q.h - 24
            local foot
            if LIB.scanning then
                local p = LIB.prog or {}
                foot = ("%s   %s %d   %s %d   %s %d"):format(TXL.scanning, TXL.folders, p.dirs or 0, TXL.files, p.files or 0, TXL.music, p.music or 0)
            elseif LIB.err then foot = LIB.err
            elseif LIB.tracks then foot = ("%d %s   ·   %s %d"):format(#LIB.tracks, TXL.tracks, TXL.cut, LIB.rejected)
            else foot = TXL.empty end
            head(a, X(q.x + 32), Y(fy), 4, U(12), LIB.scanning and P.gold or P.white, foot, LIB.scanning and 0 or 0x50)
            if not LIB.scanning then
                head(a, X(q.x + q.w - 32), Y(fy), 6, U(12), P.sky, TXL.refresh, 0x10)
                S.hits[#S.hits + 1] = { id = "lib_rescan", static = true, r = U(6), x0 = X(q.x + q.w - 150), y0 = Y(fy - 14), x1 = X(q.x + q.w - 20), y1 = Y(fy + 14),
                                        act = function() lib_scan(); S.last_static = "" end }
            end
        end
    end

    -- the spectrum display: captions printed on its glass
    local sp = l.spec
    local gx, gy, gw, gh = grid_of(sp)
    head(a, X(sp.x + 30), Y(sp.y + 18), 4, U(14), P.vfd, CAP.analyzer, 0x30, nil, false)
    head(a, X(sp.x + sp.w - 30), Y(sp.y + 18), 6, U(14), P.vfd, S.graph and CAP.peak or CAP.off, 0x30, nil, false)
    for k, db in ipairs({ 0, -10, -20, -30 }) do                 -- 12 rows cover 40 dB
        head(a, X(gx - 12), Y(gy + gh * (k - 1) * 3 / 12 + gh / 24), 6, U(12), db == 0 and P.amber or P.vfd, tostring(db), 0x48, nil, false)
    end
    if S.graph and #S.centers >= 2 then
        local nb = #S.centers
        for _, f in ipairs({ 63, 125, 250, 500, 1000, 2000, 4000, 8000, 16000 }) do
            local idx = math.log(f / S.centers[1]) / math.log(S.ratio)       -- band index, 0-based, fractional
            local col = (idx + 0.5) / nb * NCOL                              -- column position
            if col >= 0.3 and col <= NCOL - 0.3 then
                head(a, X(gx + gw * col / NCOL), Y(sp.y + sp.h - 18), 5, U(14), P.vfd,
                    f >= 1000 and ((f / 1000) .. "K") or tostring(f), 0x48, nil, false)
            end
        end
    end
    if not S.stage_on then
        rect(a, X(sp.x), Y(sp.y + sp.h), X(sp.x + sp.w), Y(sp.y + sp.h) + math.max(1, U(1.5)), P.white, 0x98)
    end

    -- waveform, the part not played yet
    local w = l.wave
    local cy = w.y + w.h / 2
    if S.wave then
        a:new_event()
        a:append(("{\\an7\\pos(0,0)\\bord0\\shad0%s}"):format(fill(P.white, 0xA8)))
        a:draw_start()
        local nb = math.floor(w.w / 6)
        for k = 0, nb - 1 do
            local v = S.wave[math.min(#S.wave, math.floor(k / nb * #S.wave) + 1)] or 0
            local hh = math.max(2, v * w.h / 2 * (S.stage_on and 0.62 or 1))
            a:rect_cw(X(w.x + k * 6), Y(cy - hh), X(w.x + k * 6 + 3.6), Y(cy + hh))
        end
        a:draw_stop()
    elseif not S.stage_on then
        rrect(a, X(w.x), Y(cy - 2), X(w.x + w.w), Y(cy + 2), U(2), P.white, 0xB8)
    end
    S.wave_rect = { X(w.x), Y(w.y - 12), X(w.x + w.w), Y(w.y + w.h + 12) }
    for k = 1, mp.get_property_number("chapters", 0) do
        local t = mp.get_property_number(("chapter-list/%d/time"):format(k - 1))
        local dur = mp.get_property_number("duration", 0)
        if t and dur > 0 and t > 0 then
            rect(a, X(w.x + w.w * t / dur), Y(w.y - 8), X(w.x + w.w * t / dur) + math.max(1, U(2)), Y(w.y), P.gold, 0)
        end
    end

    -- the lid: toggles, dials and engravings (the metal itself is in the shader)
    if not S.stage_on then
        -- the plain view (weak graphics card): the shader is not there to mill
        -- the metal, so the lid, the counter windows and the two dials are drawn flat
        gradient(a, 0, Y(l.bar_top), S.W, S.H, 0, P.lid, P.lid2, 0, 0, 10)
        rect(a, 0, Y(l.bar_top), S.W, Y(l.bar_top) + math.max(1, U(2)), P.white, 0x30)
        for _, b in ipairs({ l.lcd1, l.lcd2 }) do
            rrect(a, X(b.x), Y(b.y), X(b.x + b.w), Y(b.y + b.h), U(8), P.ink, 0x10)
        end
        local vfrac = clamp(mp.get_property_number("volume", 100) / mp.get_property_number("volume-max", 130), 0, 1)
        for _, k in ipairs({ { l.tone, (S.eq - 1) / (#EQ - 1), -75, 75 }, { l.vol, vfrac, -135, 135 } }) do
            local d = k[1]
            local ar = math.rad(k[3] + (k[4] - k[3]) * k[2])
            rrect(a, X(d.x - d.r - 3), Y(d.y - d.r - 1), X(d.x + d.r + 3), Y(d.y + d.r + 5), U(d.r + 4), P.ink, 0x80, ("\\blur%.1f"):format(U(3)))
            gel(a, X(d.x), Y(d.y), U(d.r), P.white, P.steel2, false, nil)
            local px, py = X(d.x + math.sin(ar) * (d.r - 11)), Y(d.y - math.cos(ar) * (d.r - 11))
            rrect(a, px - U(5), py - U(5), px + U(5), py + U(5), U(5), P.ink, 0x10)          -- the pointer dot
        end
    end
    local loopf, loopp = mp.get_property("loop-file"), mp.get_property("loop-playlist")
    local rg = mp.get_property("replaygain", "no")
    local function engrave(x, y, an, size, str)
        if SK.id == 1 or SK.id == 3 then         -- aero and tier: nothing is cut into bright metal, the print is white
            head(a, X(x), Y(y), an, U(size + 1), P.white, str, 0x28)
            return
        end
        head(a, X(x), Y(y) + U(1), an, U(size), P.white, str, 0x80, nil, false)      -- the lit lower edge of the cut
        head(a, X(x), Y(y), an, U(size), P.ink, str, 0x18, nil, false)
    end
    -- a toggle switch: pos 1 = lever up, 0 = middle, -1 = down
    local function toggle(id, x, cap, pos, legend, act)
        local cx, cy = X(x), Y(1016)
        engrave(x, 958, 5, 13, cap)
        gel(a, cx, Y(980), U(5), pos ~= -1 and P.gold or P.steel2, pos ~= -1 and P.amber or P.ink, false, pos ~= -1 and P.amber or nil)
        rrect(a, cx - U(17), cy - U(17), cx + U(17), cy + U(17), U(17), P.ink, 0x50, ("\\blur%.1f"):format(U(2)))
        gel(a, cx, cy, U(15), P.chrome, P.steel2, false, nil)
        rrect(a, cx - U(8), cy - U(8), cx + U(8), cy + U(8), U(8), P.ink, 0x30)
        local tip = cy - pos * U(24)
        if pos ~= 0 then
            gradient(a, cx - U(6), math.min(cy, tip), cx + U(6), math.max(cy, tip), U(6), P.white, P.steel2, 0, 0, 6)
        end
        gel(a, cx, tip, U(pos == 0 and 11 or 9), P.white, P.steel, false, nil)
        engrave(x, 1062, 5, 12, legend)
        S.hits[#S.hits + 1] = { id = id, static = true, r = U(10), x0 = cx - U(32), y0 = Y(946), x1 = cx + U(32), y1 = Y(1072), act = act }
    end
    toggle("shuffle", 800, CAP.shuffle, S.shuffle and 1 or -1, S.shuffle and CAP.on or CAP.off,
        function() mp.commandv("script-binding", "music-shuffle") end)
    toggle("repeat", 870, CAP.rep, (loopf ~= "no") and 0 or ((loopp ~= "no") and 1 or -1),
        (loopf ~= "no") and CAP.one or ((loopp ~= "no") and CAP.all or CAP.off), function() mp.commandv("script-binding", "music-repeat") end)
    toggle("spectrum", 940, CAP.spec, S.graph and 1 or -1, S.graph and CAP.on or CAP.off,
        function() mp.commandv("script-binding", "music-spectrum") end)
    toggle("rg", 1010, CAP.agc, (rg == "track") and 0 or ((rg == "album") and 1 or -1),
        (rg == "track") and CAP.track or ((rg == "album") and CAP.album or CAP.off), function() mp.commandv("script-binding", "music-replaygain") end)
    toggle("sleep", 1080, CAP.sleep, S.sleep_until and 1 or -1,
        S.sleep_until and (math.max(1, math.ceil((S.sleep_until - mp.get_time()) / 60)) .. " " .. CAP.min) or CAP.off,
        function() mp.commandv("script-binding", "music-sleep") end)

    -- the tone dial: five positions printed around it
    local tn = l.tone
    for k, a_deg in ipairs({ -75, -38, 0, 38, 75 }) do
        local ar = math.rad(a_deg)
        local tx, ty = tn.x + math.sin(ar) * 56, tn.y - math.cos(ar) * 56
        local on = (S.eq == k)
        head(a, X(tx), Y(ty), (k == 1) and 6 or ((k == 5) and 4 or ((k == 2) and 3 or ((k == 4) and 1 or 2))), U(11), (SK.id == 1 or SK.id == 3) and P.white or P.ink, CAP.tones[k], on and 0 or 0x58, nil, false)
    end
    engrave(tn.x, 1066, 5, 12, CAP.tone)
    S.hits[#S.hits + 1] = { id = "sound", static = true, r = U(40), x0 = X(tn.x - 44), y0 = Y(tn.y - 40), x1 = X(tn.x + 44), y1 = Y(tn.y + 40),
                            act = function() mp.commandv("script-binding", "music-sound") end }

    -- the volume dial: dots for the scale, 0 and 10 at the ends
    local vk = l.vol
    a:new_event()
    a:append(("{\\an7\\pos(0,0)\\bord0\\shad0%s}"):format(fill(P.ink, 0x30)))
    a:draw_start()
    for k = 0, 10 do
        local ar = math.rad(-135 + 27 * k)
        local dx, dy = X(vk.x + math.sin(ar) * 59), Y(vk.y - math.cos(ar) * 59)
        local rr = U((k % 5 == 0) and 3.2 or 2)
        a:round_rect_cw(dx - rr, dy - rr, dx + rr, dy + rr, rr)
    end
    a:draw_stop()
    engrave(vk.x - 60, vk.y + 50, 5, 12, "0")
    engrave(vk.x + 62, vk.y + 50, 5, 12, "10")
    engrave(1500, 1062, 4, 12, CAP.volume)

    -- small print, the way a factory left it: lamps, the price, a quality mark
    if SK.id == 0 then
        engrave(344, 1004, 5, 11, CAP.mains)
        engrave(344, 1048, 5, 11, CAP.stereo)
    end
    engrave(l.lcd1.x + 4, l.lcd1.y - 14, 4, 13, CAP.counter)
    engrave(l.lcd2.x + 4, l.lcd2.y - 14, 4, 13, CAP.total)
    if not ((SK.id == 1 or SK.id == 3) and S.stage_on) then      -- a medallion or a lift button fills the lid: no captions
        engrave(l.prev.x + l.prev.w / 2, 961, 5, 12, CAP.back)
        engrave(l.next.x + l.next.w / 2, 961, 5, 12, CAP.fwd)
        engrave(l.play.x + l.play.w / 2, 1065, 5, 12, CAP.start)
    end
    if SK.id == 0 then
    a:new_event()                       -- the pentagon of a quality mark
    a:append(("{\\an7\\pos(0,0)\\shad0\\bord%.1f\\1a&HFF&\\3c&H%s&\\3a&H30&}"):format(math.max(1, U(1.6)), bgr(P.ink)))
    a:draw_start()
    for k = 0, 4 do
        local ar = math.rad(72 * k)
        local qx, qy = X(1548 + math.sin(ar) * 19), Y(982 - math.cos(ar) * 19)
        if k == 0 then a:move_to(qx, qy) else a:line_to(qx, qy) end
    end
    a:draw_stop()
    engrave(1548, 984, 5, 14, "К")
    engrave(1548, 1016, 5, 11, CAP.price)
    end

    local t = a.text
    if t ~= S.last_static then
        S.last_static = t
        ov_static.res_x, ov_static.res_y, ov_static.data = S.W, S.H, t
        ov_static:update()
    end
end

-- ---------- dynamic layer ----------
local function hit_at(x, y)
    for _, h in ipairs(S.hits) do
        if x >= h.x0 and x <= h.x1 and y >= h.y0 and y <= h.y1 then return h end
    end
    for _, h in ipairs(S.dyn_hits or {}) do
        if x >= h.x0 and x <= h.x1 and y >= h.y0 and y <= h.y1 then return h end
    end
    return nil
end

local function in_rect(r, x, y) return r and x >= r[1] and x <= r[3] and y >= r[2] and y <= r[4] end

local function draw_dynamic()
    local l = S.lay
    if not l then return end
    local a = assdraw.ass_new()
    S.dyn_hits = {}
    local mpos = mp.get_property_native("mouse-pos") or { x = -1, y = -1 }
    if SK.id == 2 then return draw_quiet_dynamic(a, mpos) end

    if S.hover and S.hover.static then
        rrect(a, S.hover.x0, S.hover.y0, S.hover.x1, S.hover.y1, S.hover.r or U(9), P.white, 0xC8)
    end

    -- without the shader stage: plain bars, so the screen still works on a weak card
    local sp = l.spec
    local n = #S.centers
    if S.graph and n > 0 and not S.stage_on then
        local gx, gy, gw, gh = grid_of(sp)
        a:new_event(); a:append(("{\\an7\\pos(0,0)\\bord0\\shad0%s}"):format(fill(P.vfd, 0)))
        a:draw_start()
        for c = 0, NCOL - 1 do
            local v = S.level[math.min(n, math.floor(c * n / NCOL) + 1)] or 0
            a:rect_cw(X(gx + gw * c / NCOL + 4), Y(gy + gh - math.max(0.01, v) * gh), X(gx + gw * (c + 1) / NCOL - 4), Y(gy + gh))
        end
        a:draw_stop()
    end

    -- L/R meters without the shader stage: plain lamps
    local i = l.info
    local mt = meter_of(i)
    if not S.stage_on then
        for k = 1, 2 do
            local v = clamp(S.lr[k] or 0, 0, 1)
            a:new_event(); a:append(("{\\an7\\pos(0,0)\\bord0\\shad0%s}"):format(fill(P.lime, 0)))
            a:draw_start()
            a:rect_cw(0, 0, 0, 0)
            for sg = 0, 23 do
                if v * 24 > sg + 0.3 then
                    a:rect_cw(X(meter_x(mt, sg) + 3), Y(mt.y + mt.h * (k == 1 and 0.25 or 0.75) - 6), X(meter_x(mt, sg + 1) - 3),
                        Y(mt.y + mt.h * (k == 1 and 0.25 or 0.75) + 6))
                end
            end
            a:draw_stop()
        end
    end

    -- waveform: the played part, and the knob riding the playhead
    local w = l.wave
    local dur = mp.get_property_number("duration", 0)
    local tp = mp.get_property_number("time-pos", 0)
    local frac = (dur > 0) and clamp(tp / dur, 0, 1) or 0
    if S.drag and S.wave_rect then frac = clamp((mpos.x - S.wave_rect[1]) / (S.wave_rect[3] - S.wave_rect[1]), 0, 1) end
    local cy = w.y + w.h / 2
    local px = X(w.x + w.w * frac)
    if S.wave then
        a:new_event()
        a:append(("{\\an7\\pos(0,0)\\bord0\\shad0%s\\clip(%d,%d,%d,%d)}"):format(fill(S.stage_on and P.white or P.sky, S.stage_on and 0x28 or 0),
            math.floor(X(w.x)), math.floor(Y(w.y - 4)), math.floor(px), math.ceil(Y(w.y + w.h + 4))))
        a:draw_start()
        local nb = math.floor(w.w / 6)
        for k = 0, nb - 1 do
            local v = S.wave[math.min(#S.wave, math.floor(k / nb * #S.wave) + 1)] or 0
            local hh = math.max(2, v * w.h / 2 * (S.stage_on and 0.62 or 1))
            a:rect_cw(X(w.x + k * 6), Y(cy - hh), X(w.x + k * 6 + 3.6), Y(cy + hh))
        end
        a:draw_stop()
    elseif not S.stage_on then
        rrect(a, X(w.x), Y(cy - 2), px, Y(cy + 2), U(2), P.sky, 0)
    end
    S.prog = frac
    gel(a, px, Y(cy), U(17), P.white, P.steel, S.drag, P.sky)
    if in_rect(S.wave_rect, mpos.x, mpos.y) and dur > 0 and not S.drag then
        local hf = clamp((mpos.x - S.wave_rect[1]) / (S.wave_rect[3] - S.wave_rect[1]), 0, 1)
        rect(a, mpos.x, Y(w.y - 8), mpos.x + math.max(1, U(1.5)), Y(w.y + w.h + 8), P.white, 0x90)
        lcd(a, mpos.x, Y(w.y - 14), 2, U(22), P.white, fmt_time(hf * dur))
    end

    -- the title: types itself in when the track changes; a long one then runs as a ticker
    if S.ticker then
        local tk = S.ticker
        local shown = tk.text
        local typed = math.floor((mp.get_time() - (S.title_t0 or 0)) / 0.035)
        local n3 = #tk.text:gsub("[\128-\191]", "")
        if typed < n3 then
            local out, k = {}, 0
            for ch in tk.text:gmatch("[^\128-\191][\128-\191]*") do
                k = k + 1
                if k > typed then break end
                out[#out + 1] = ch
            end
            shown = table.concat(out) .. "_"
        end
        local shift = 0
        if tk.run and typed >= n3 then
            local over = tk.width - tk.w + 30
            local speed = 70                                 -- design units per second
            local cycle = 2.5 + over / speed + 2.0
            local ph = (mp.get_time() - (S.title_t0 or 0)) % cycle
            shift = (ph < 2.5) and 0 or math.min(over, (ph - 2.5) * speed)
        end
        if SK.id == 1 then          -- aero: the title splits into a pink and a cyan ghost
            head(a, X(tk.x - shift) - U(3), Y(tk.y), 4, U(tk.size), P.rose, shown, 0x70, tk.clip, false)
            head(a, X(tk.x - shift) + U(3), Y(tk.y), 4, U(tk.size), P.aqua, shown, 0x70, tk.clip, false)
        end
        head(a, X(tk.x - shift), Y(tk.y), 4, U(tk.size), P.white, shown, 0, tk.clip)
    end

    -- A-B repeat: the two marks on the seek bar
    do
        local la, lb = mp.get_property_number("ab-loop-a"), mp.get_property_number("ab-loop-b")
        local d2 = mp.get_property_number("duration", 0)
        local wv = l.wave
        for _, v in ipairs({ la or false, lb or false }) do
            if v and d2 > 0 then
                rect(a, X(wv.x + wv.w * v / d2) - U(2), Y(wv.y - 12), X(wv.x + wv.w * v / d2) + U(2), Y(wv.y + wv.h + 12), P.gold, 0)
            end
        end
    end

    -- the row that is playing gets four little bars fed by the real spectrum
    if S.playing_row and LIB.view == "queue" then
        local pr = S.playing_row
        local n2 = #S.centers
        a:new_event()
        a:append(("{\\an7\\pos(0,0)\\bord0\\shad0%s}"):format(fill(P.white, 0x10)))
        a:draw_start()
        for k = 0, 3 do
            local src = (n2 > 0) and math.min(n2, math.floor(n2 * (0.12 + 0.2 * k)) + 1) or 0
            local v = (S.graph and not S.paused) and (S.level[src] or 0) or 0
            local hh = 3 + v * 22
            a:rect_cw(X(pr.x + k * 10), Y(pr.y + 12 - hh), X(pr.x + k * 10 + 6), Y(pr.y + 12))
        end
        a:draw_stop()
    end

    -- lyrics: the line being sung, and the one that comes next
    if S.lyrics then
        local cur, nxt, li = lyric_at(tp + 0.15)
        S.lyric = cur
        if li ~= S.lyric_idx then              -- the lyrics pane follows the line being sung
            S.lyric_idx = li
            if LIB.view == "text" then draw_static_later() end
        end
        local ly = l.lyr
        local box = { X(ly.x0), Y(ly.y - 30), X(ly.x1), Y(ly.y + 60) }
        if LIB.view ~= "text" then              -- the lyrics pane already shows the line: no second copy under it
            if cur and cur ~= "" then text(a, X(ly.cx), Y(ly.y), 5, 700, U(36), P.white, cur, 0, box) end
            if nxt and nxt ~= "" then text(a, X(ly.cx), Y(ly.y + 40), 5, 400, U(22), P.white, nxt, 0x60, box) end
        end
    else
        S.lyric, S.lyric_idx = nil, nil
    end

    -- counters: dark segments on the grey-green of a liquid crystal display
    local by = l.bar_y
    local function counter(box, str, blink)
        if blink and mp.get_property_bool("pause", false) and (mp.get_time() % 1.0) > 0.55 then return end
        if S.stage_on and SK.id == 0 then
            lcd(a, X(box.x + box.w - 16), Y(box.y + box.h / 2 + 2), 6, U(46), P.ink, str, 0x10, nil, false)
        else
            lcd(a, X(box.x + box.w - 16), Y(box.y + box.h / 2 + 2), 6, U(46), P.white, str, 0)
        end
    end
    counter(l.lcd1, fmt_time(S.drag and frac * dur or tp), true)
    counter(l.lcd2, fmt_time(dur))

    -- transport: three keys of different sizes (the shader mills the metal, the symbol is engraved here)
    local paused = mp.get_property_bool("pause", false)
    S.paused = paused
    local function key(id, k, dy, u, act, draw_icon)
        local x0, y0, x1, y1 = X(k.x), Y(k.y), X(k.x + k.w), Y(k.y + k.h)
        local cx, cyy = (x0 + x1) / 2, (y0 + y1) / 2 + U(dy)
        local hot = S.hover and S.hover.id == id
        if not S.stage_on then
            rrect(a, x0 + U(1), y0 + U(3), x1 + U(1), y1 + U(5), U(10), P.ink, 0x70, ("\\blur%.1f"):format(U(3)))
            gradient(a, x0, y0, x1, y1, U(9), P.white, P.chrome, 0, 0, 8)
            rframe(a, x0, y0, x1, y1, U(9), P.ink, 0x70, math.max(1, U(1.5)))
        end
        a:new_event()
        local glassy = (SK.id == 1 or SK.id == 3) and S.stage_on    -- on a jewel or a dark steel plate the symbol is white
        a:append(("{\\an7\\pos(0,0)\\bord0\\shad0%s}"):format(fill(glassy and P.ink or P.white, 0x70)))
        a:draw_start(); draw_icon(a, cx, cyy + U(1.5), U(u)); a:draw_stop()
        a:new_event()
        a:append(("{\\an7\\pos(0,0)\\bord0\\shad0%s}"):format(fill(glassy and P.white or P.ink, hot and 0 or (glassy and 0x10 or 0x28))))
        a:draw_start(); draw_icon(a, cx, cyy, U(u)); a:draw_stop()
        S.dyn_hits[#S.dyn_hits + 1] = { id = id, x0 = x0, y0 = y0, x1 = x1, y1 = y1, act = act }
    end
    -- aero: the key is a jewelled miniature and the symbol sits small on the plaque at its foot
    local jewel = (SK.id == 1) and S.stage_on
    local lift = (SK.id == 3) and S.stage_on              -- tier: a round lift button, the symbol in its middle
    key("prev", l.prev, jewel and 23 or 0, jewel and 0.72 or (lift and 0.75 or 0.95), function() mp.commandv("playlist-prev", "weak") end, function(d, cx, cyy, u)
        d:rect_cw(cx - 13 * u, cyy - 12 * u, cx - 8 * u, cyy + 12 * u)
        d:move_to(cx + 12 * u, cyy - 12 * u); d:line_to(cx + 12 * u, cyy + 12 * u); d:line_to(cx - 7 * u, cyy)
    end)
    key("play", l.play, jewel and 29 or ((SK.id == 1 or SK.id == 3) and 0 or 8), jewel and 0.85 or (lift and 1.1 or 1.5), function() mp.commandv("cycle", "pause") end, function(d, cx, cyy, u)
        if paused then
            d:move_to(cx - 9 * u, cyy - 14 * u); d:line_to(cx + 15 * u, cyy); d:line_to(cx - 9 * u, cyy + 14 * u)
        else
            d:rect_cw(cx - 11 * u, cyy - 12 * u, cx - 3 * u, cyy + 12 * u)
            d:rect_cw(cx + 3 * u, cyy - 12 * u, cx + 11 * u, cyy + 12 * u)
        end
    end)
    key("next", l.next, jewel and 23 or 0, jewel and 0.72 or (lift and 0.75 or 0.95), function() mp.commandv("playlist-next", "weak") end, function(d, cx, cyy, u)
        d:rect_cw(cx + 8 * u, cyy - 12 * u, cx + 13 * u, cyy + 12 * u)
        d:move_to(cx - 12 * u, cyy - 12 * u); d:line_to(cx + 7 * u, cyy); d:line_to(cx - 12 * u, cyy + 12 * u)
    end)

    local t = a.text
    if t ~= S.last_dyn then
        S.last_dyn = t
        ov_dyn.res_x, ov_dyn.res_y, ov_dyn.data = S.W, S.H, t
        ov_dyn:update()
    end
end

-- ---------- spectrum data ----------
local pending = {}
local stage_mode_later          -- the stage switch is defined further down, next to enter()

local function db_to_unit(db, lo, hi)
    if not db then return 0 end
    return clamp((db - lo) / (hi - lo), 0, 1)
end

local function poll_spectrum(now)
    if not S.graph then return nil end
    local md = mp.get_property_native("af-metadata/fe_spec")
    if md and md ~= S.last_md then
        local stamp = tostring(md["lavfi.astats.1.RMS_level"]) .. "|" .. tostring(md["lavfi.astats.3.RMS_level"]) .. "|" .. tostring(md["lavfi.astats.9.RMS_level"])
        if stamp ~= S.last_stamp then
            S.last_stamp = stamp
            pending[#pending + 1] = { t = now, md = md }
        end
    end
    local delay = (o.delay >= 0) and o.delay or mp.get_property_number("audio-buffer", 0.2)
    local use
    while pending[1] and pending[1].t <= now - delay do use = table.remove(pending, 1) end
    return use and use.md or nil
end

local function tick()
    if not S.on or S.hidden then return end
    local now = mp.get_time()
    local dt = clamp(now - (S.last_tick > 0 and S.last_tick or now), 0, 0.2)
    S.last_tick = now
    if S.sleep_until then
        if now >= S.sleep_until then
            S.sleep_until = nil
            mp.set_property_bool("pause", true)
            mp.osd_message(TX.slept, 4)
            draw_static_later()
        elseif math.ceil((S.sleep_until - now) / 60) ~= S.sleep_shown then
            S.sleep_shown = math.ceil((S.sleep_until - now) / 60)
            draw_static_later()
        end
    end
    lib_poll(now)
    -- Can this card keep up with the stage? Measured, not guessed from the
    -- name of the card: the render time of a frame as mpv reports it.
    if S.stage_on and now - (S.frame_t or 0) >= 1 then
        S.frame_t = now
        local worst = 0
        -- vo-passes holds two lists, "fresh" frames and "redraw" frames; the units are nanoseconds
        for _, group in pairs(mp.get_property_native("vo-passes") or {}) do
            local sum = 0
            for _, p in ipairs(group) do sum = sum + (p.avg or 0) end
            if sum > worst then worst = sum end
        end
        S.frame_ms = worst / 1e6
        if o.stage_auto and now - (S.stage_t0 or now) > 3 and not mp.get_property_bool("pause", false) then
            S.slow_n = (S.frame_ms > o.stage_budget_ms) and ((S.slow_n or 0) + 1) or 0
            if S.slow_n >= 4 then
                mp.msg.info(("stage frame %.1f ms over the budget of %.1f ms: plain view from now on"):format(S.frame_ms, o.stage_budget_ms))
                mp.osd_message(o.lang == "ru" and "Видеокарта не успевает рисовать сцену: включён простой вид. Вернуть: меню (m), СЦЕНА"
                    or "The graphics card cannot keep up with the stage: plain view is on. To bring it back: menu (m), STAGE", 6)
                stage_mode_later(false, "auto")
            end
        end
    end
    do
        local tp2, d2 = mp.get_property_number("time-pos", 0), mp.get_property_number("duration", 0)
        -- a play counts once the track is half heard, or four minutes in
        if not S.counted and d2 > 0 and (tp2 >= d2 * 0.5 or tp2 >= 240) then
            S.counted = true
            local st = stat_of(cur_path())
            st.plays, st.last = (st.plays or 0) + 1, os.time()
            stats_save()
        end
        -- intro scan: ten seconds of every track, then the next one
        if S.intro and tp2 >= 10 then
            if mp.get_property_number("playlist-pos", 0) < mp.get_property_number("playlist-count", 1) - 1 then
                mp.commandv("playlist-next", "weak")
            else
                S.intro = false
            end
        end
        -- the reels: the same length of tape passes both, so the smaller pack turns faster
        if not mp.get_property_bool("pause", false) then
            local pr = (d2 > 0) and clamp(tp2 / d2, 0, 1) or 0
            local function rp(share) return math.sqrt(12 * 12 + (31 * 31 - 12 * 12) * share) end
            S.ang_l = ((S.ang_l or 0) + dt * 48 / rp(1 - pr)) % (2 * math.pi)
            S.ang_r = ((S.ang_r or 0) + dt * 48 / rp(pr)) % (2 * math.pi)
        end
    end
    local md = poll_spectrum(now)
    local paused = mp.get_property_bool("pause", false) or mp.get_property_bool("seeking", false)
    local n = #S.centers
    local off = S.channels or 2
    local top, topv = 0, -1
    for k = 1, n do
        local target = S.level[k] or 0
        if md and not paused then
            local db = tonumber(md[("lavfi.astats.%d.RMS_level"):format(off + k)])
            if db and db == db then
                -- mild tilt: music falls off towards the top, keep the highs readable
                local oct = math.log(S.centers[k] / 1000) / math.log(2)
                target = db_to_unit(db + clamp(oct * 3, -9, 12), -52, -12)
            else
                target = 0
            end
            if target > topv then top, topv = k, target end
        elseif paused then
            target = 0
        end
        local cur = S.level[k] or 0
        if target >= cur then cur = cur + (target - cur) * math.min(1, dt * 30)
        else cur = math.max(target, cur - dt * 1.4) end
        S.level[k] = cur
        if cur >= (S.cap[k] or 0) then S.cap[k], S.cap_t[k] = cur, now
        elseif now - (S.cap_t[k] or 0) > 0.5 then S.cap[k] = math.max(0, (S.cap[k] or 0) - dt * 0.7) end
    end
    if md and not paused then S.top_band, S.band_max = top, topv end
    for c = 1, 2 do
        local src = math.min(c, off)
        local target, peak = S.lr[c] or 0, nil
        if md and not paused then
            target = db_to_unit(tonumber(md[("lavfi.astats.%d.RMS_level"):format(src)]), -60, 0)
            peak = db_to_unit(tonumber(md[("lavfi.astats.%d.Peak_level"):format(src)]), -60, 0)
        elseif paused then target = 0 end
        local cur = S.lr[c] or 0
        if target >= cur then cur = cur + (target - cur) * math.min(1, dt * 25) else cur = math.max(target, cur - dt * 0.9) end
        S.lr[c] = cur
        if peak and peak >= (S.lr_peak[c] or 0) then S.lr_peak[c] = peak
        else S.lr_peak[c] = math.max(0, (S.lr_peak[c] or 0) - dt * 0.35) end
    end
    draw_dynamic()
    -- the stage breathes with the music: bass moves the lamp and the bubbles,
    -- the mids move the aurora; the shader also needs to know where the cover is
    if S.stage_on and S.cov then
        local bass, mids = 0, 0
        if n >= 24 then
            for k = 1, 8 do bass = bass + (S.level[k] or 0) end
            for k = 12, 24 do mids = mids + (S.level[k] or 0) end
            bass, mids = bass / 8, mids / 13
        end
        S.bass = (S.bass or 0) + (bass - (S.bass or 0)) * 0.25
        S.mids = (S.mids or 0) + (mids - (S.mids or 0)) * 0.25
        local l, W, H = S.lay, S.W, S.H
        local t = { ("cov_x=%.5f,cov_y=%.5f,cov_w=%.5f,cov_h=%.5f,tm=%.3f,bass=%.3f,mids=%.3f"):format(
            S.cov[1], S.cov[2], S.cov[3], S.cov[4], now % 10000, S.bass, S.mids) }
        local function box(name, x, y, w, h)
            t[#t + 1] = ("%s_x=%.5f,%s_y=%.5f,%s_w=%.5f,%s_h=%.5f"):format(name, X(x) / W, name, Y(y) / H, name, U(w) / W, name, U(h) / H)
        end
        box("p1", l.info.x, l.info.y, l.info.w, l.info.h)
        if l.queue then box("p2", l.queue.x, l.queue.y, l.queue.w, l.queue.h) else t[#t + 1] = "p2_w=0" end
        t[#t + 1] = ("tb_y=%.5f"):format(Y(l.bar_top) / H)
        box("sp", l.spec.x, l.spec.y + l.spec.h, l.spec.w, l.spec.h)      -- the display stays, dark, when the analyser is off
        box("sk", l.wave.x, l.wave.y, l.wave.w, l.wave.h)
        t[#t + 1] = ("prog=%.5f"):format(S.prog or 0)
        t[#t + 1] = ("skin=%d"):format(SK.id)
        t[#t + 1] = ("ui_ox=%.6f,ui_oy=%.6f,ui_sx=%.7f,ui_sy=%.7f"):format(S.ox / W, S.oy / H, S.s / W, S.s / H)
        local hov = S.hover and ({ prev = 1, play = 2, next = 3 })[S.hover.id] or 0
        t[#t + 1] = ("hov=%d,paused=%d"):format(hov, S.paused and 1 or 0)
        -- the cover settles down on pause and comes back on play, over about a third of a second
        S.breath = clamp((S.breath or 1) + (S.paused and -1 or 1) * dt / 0.3, 0, 1)
        t[#t + 1] = ("breath=%.3f"):format(S.breath * S.breath * (3 - 2 * S.breath))
        t[#t + 1] = ("ang_l=%.4f,ang_r=%.4f"):format(S.ang_l or 0, S.ang_r or 0)
        t[#t + 1] = ("kn_snd=%.3f,kn_vol=%.3f,stereo=%d"):format((S.eq - 1) / (#EQ - 1),
            clamp(mp.get_property_number("volume", 100) / mp.get_property_number("volume-max", 130), 0, 1), (S.channels or 2) >= 2 and 1 or 0)
        for c = 0, 39 do                 -- 40 columns, one per analyser band (resampled if the band count differs)
            local src = (n > 0) and math.min(n, math.floor(c * n / 40) + 1) or 0
            t[#t + 1] = ("b%d=%.3f,k%d=%.3f"):format(c, S.graph and (S.level[src] or 0) or 0, c, S.graph and (S.cap[src] or 0) or 0)
        end
        local mt = meter_of(l.info)
        box("mt", mt.x, mt.y, mt.w, mt.h)
        t[#t + 1] = ("lv_l=%.3f,lv_r=%.3f,pk_l=%.3f,pk_r=%.3f"):format(S.lr[1] or 0, S.lr[2] or 0, S.lr_peak[1] or 0, S.lr_peak[2] or 0)
        mp.set_property("glsl-shader-opts", table.concat(t, ","))
    end
    if now - S.export_t > 0.25 then           -- state for tests and other scripts
        S.export_t = now
        local lv = 0
        for k = 1, n do lv = math.max(lv, S.level[k] or 0) end
        local r = S.top_band > 0 and S.centers[S.top_band] or 0
        mp.set_property_native("user-data/music", {
            on = true, bands = n, spectrum = S.graph ~= nil, top_band = S.top_band,
            top_lo = r / math.sqrt(S.ratio), top_hi = r * math.sqrt(S.ratio), level_max = lv,
            wave = S.wave and #S.wave or 0, queue = #S.queue, shuffle = S.shuffle,
            lyric = S.lyric, lyrics = S.lyrics and #S.lyrics or 0, sound = EQ[S.eq].id,
            intro = S.intro and true or false, rating = stat_of(cur_path()).rating or 0, plays = stat_of(cur_path()).plays or 0,
            ab = mp.get_property_number("ab-loop-a") ~= nil, skin = SKIN_NAME, font = FONT,
            stage = { on = S.stage_on and true or false, want = o.stage and true or false, auto = o.stage_auto and true or false,
                      frame_ms = S.frame_ms or 0, budget_ms = o.stage_budget_ms }, lang = o.lang,
            lyric_idx = S.lyric_idx or 0, quality = quality() or "", playlists = PL.count,
            search = { on = SRCH.on, q = SRCH.q, found = SRCH.found },
            lib = { tracks = LIB.tracks and #LIB.tracks or 0, artists = #LIB.artists, view = LIB.view, level = LIB.level,
                    scanning = LIB.scanning, rejected = LIB.rejected, err = LIB.err },
            sleep = S.sleep_until and math.ceil((S.sleep_until - now) / 60) or 0,
            wave_rect = S.wave_rect, queue_rect = S.queue_rect, hits = (function()
                local t = {}
                for _, h in ipairs(S.hits) do t[h.id] = { (h.x0 + h.x1) / 2, (h.y0 + h.y1) / 2 } end
                for _, h in ipairs(S.dyn_hits or {}) do t[h.id] = { (h.x0 + h.x1) / 2, (h.y0 + h.y1) / 2 } end
                return t
            end)(),
        })
    end
end

local function refresh()
    if not S.on or S.hidden then return end
    read_queue()
    layout()
    draw_static()
    draw_dynamic()
end
draw_static_later = function() mp.add_timeout(0, refresh) end

-- ---------- input ----------
local function seek_to_mouse()
    local pos = mp.get_property_native("mouse-pos")
    local r = S.wave_rect
    if not pos or not r then return end
    local f = clamp((pos.x - r[1]) / (r[3] - r[1]), 0, 1)
    mp.commandv("no-osd", "seek", tostring(f * 100), "absolute-percent+exact")
end

local function on_click(tbl)
    local pos = mp.get_property_native("mouse-pos")
    if not pos then return end
    -- a real mouse sends "down" then "up"; a key press injected by another
    -- script or a remote arrives as a single "press"
    if tbl.event == "down" or tbl.event == "press" then
        if in_rect(S.wave_rect, pos.x, pos.y) then
            S.drag = true
        else
            local h = hit_at(pos.x, pos.y)
            if h then h.act(); mp.add_timeout(0.05, refresh) end
        end
    end
    if tbl.event == "up" or tbl.event == "press" then
        if S.drag then seek_to_mouse(); S.drag = false end
    end
end

local function on_dbl()
    local pos = mp.get_property_native("mouse-pos")
    if pos and (hit_at(pos.x, pos.y) or in_rect(S.wave_rect, pos.x, pos.y)) then
        local h = hit_at(pos.x, pos.y)
        if h then h.act(); mp.add_timeout(0.05, refresh) end
        return
    end
    mp.commandv("cycle", "fullscreen")
end

-- the right mouse button: "play next" on a track, the menu anywhere else (as on a film)
local function on_rclick()
    local pos = mp.get_property_native("mouse-pos")
    local h = pos and hit_at(pos.x, pos.y)
    if h and h.alt then
        h.alt()
        mp.add_timeout(0.05, refresh)
    else
        mp.commandv("script-binding", "gui-toggle")
    end
end

-- Search: while the box is open every printable key goes into it. Esc clears,
-- Enter plays what was found, Backspace on an empty box closes it.
local SEARCH_BINDS = {
    { "any_unicode", "music-search-char", function(tbl)
        if tbl.event == "up" or not tbl.key_text or tbl.key_text == "" then return end
        SRCH.q = SRCH.q .. tbl.key_text
        LIB.scroll = 0
        refresh()
    end, { complex = true, repeatable = true } },
    { "BS", "music-search-bs", function()
        if SRCH.q == "" then search_end() else SRCH.q = SRCH.q:gsub("[^\128-\191][\128-\191]*$", "") end
        LIB.scroll = 0
        refresh()
    end, { repeatable = true } },
    { "SPACE", "music-search-space", function() SRCH.q = SRCH.q .. " "; refresh() end, { repeatable = true } },
    { "ESC", "music-search-esc", function() SRCH.q = ""; search_end(); refresh() end },
    { "ENTER", "music-search-enter", function()
        local found = lib_search(SRCH.q)
        if #found > 0 then lib_play(found, 1) end
        SRCH.q = ""
        search_end()
        refresh()
    end },
}

search_begin = function()
    if SRCH.on or not S.on or not o.library then return end
    SRCH.on = true
    LIB.view = "lib"
    lib_init()
    for _, b in ipairs(SEARCH_BINDS) do mp.add_forced_key_binding(b[1], b[2], b[3], b[4]) end
end

search_end = function()
    if not SRCH.on then return end
    SRCH.on = false
    for _, b in ipairs(SEARCH_BINDS) do mp.remove_key_binding(b[2]) end
end

local function on_wheel(dir)
    local pos = mp.get_property_native("mouse-pos")
    if pos and in_rect(S.queue_rect, pos.x, pos.y) then
        if LIB.view == "lib" then
            LIB.scroll = math.max(0, LIB.scroll - dir * 2)
        elseif LIB.view == "text" then
            S.ly_user_t = mp.get_time()
            S.ly_scroll = math.max(0, (S.ly_scroll or 0) - dir * 2)
        else
            S.scroll_user = true
            S.scroll = math.max(0, S.scroll - dir)
        end
        draw_static()
    else
        mp.commandv("no-osd", "add", "volume", tostring(dir * 2))
    end
end

local function on_mouse_move()
    if not S.on or S.hidden then return end
    local pos = mp.get_property_native("mouse-pos")
    if not pos then return end
    S.mouse_t = mp.get_time()              -- the quiet skin shows its controls for a while after this
    local h = hit_at(pos.x, pos.y)
    if h ~= S.hover then S.hover = h end
end

local BINDS = {
    { "MBTN_LEFT", "music-click", on_click, { complex = true } },
    { "MBTN_LEFT_DBL", "music-dbl", on_dbl },
    { "MBTN_RIGHT", "music-rclick", on_rclick },
    { "/", "music-key-search", function() search_begin(); S.last_static = ""; refresh() end },
    { "Ctrl+f", "music-key-search2", function() search_begin(); S.last_static = ""; refresh() end },
    { "WHEEL_UP", "music-wheel-up", function() on_wheel(1) end },
    { "WHEEL_DOWN", "music-wheel-down", function() on_wheel(-1) end },
    { "x", "music-key-shuffle", function() mp.commandv("script-binding", "music-shuffle") end },
    { "R", "music-key-repeat", function() mp.commandv("script-binding", "music-repeat") end },
    { "v", "music-key-spectrum", function() mp.commandv("script-binding", "music-spectrum") end },
}

-- ---------- enter / leave ----------
local OPTS = {
    ["force-window"] = "yes", ["video-sync"] = "audio", ["interpolation"] = "no",
    ["background"] = "color", ["background-color"] = P.night, ["osd-bar"] = "no", ["osd-on-seek"] = "no",
    ["video-margin-ratio-left"] = "0", ["video-margin-ratio-right"] = "0",
    ["video-margin-ratio-top"] = "0", ["video-margin-ratio-bottom"] = "0",
    ["video-align-x"] = "0", ["video-align-y"] = "0", ["video-zoom"] = "0", ["video-unscaled"] = "no",
    ["title"] = "${?metadata/by-key/artist:${metadata/by-key/artist} - }${media-title} · Free Envy",
    -- mpv picks a .lrc up as a subtitle track and would print it across the
    -- buttons; the lyrics have their own place on this screen
    ["sub-visibility"] = "no",
    ["save-position-on-quit"] = "no",
}
-- With the stage on, the cover is stretched over the window and the shader
-- puts it back into its slot; a plain bilinear stretch is enough for that and
-- costs nothing, the heavy scalers of the video profile would run for no
-- reason. Kept apart from OPTS so the stage can be switched while playing.
local STAGE_OPTS = { ["keepaspect"] = "no", ["scale"] = "bilinear", ["cscale"] = "bilinear", ["dscale"] = "bilinear",
                     ["deband"] = "no", ["glsl-shader-opts"] = "" }

local function stage_opts(on)
    if not S.saved then return end
    for k, v in pairs(STAGE_OPTS) do
        if on then
            if S.saved[k] == nil then S.saved[k] = mp.get_property(k) end
            mp.set_property(k, v)
        elseif S.saved[k] ~= nil then
            mp.set_property(k, S.saved[k])
            S.saved[k] = nil
        end
    end
end

local function stage_set(on)
    on = on and true or false
    if on == (S.stage_on or false) then return end
    mp.commandv("change-list", "glsl-shaders", on and "append" or "remove", STAGE)
    S.stage_on = on
end

-- Switch between the shader stage and the plain view while a track plays.
-- remember = "user" writes the choice down (and takes the frame-time check
-- out of it), "auto" writes down that this card could not keep up.
local function stage_mode(on, remember)
    on = on and true or false
    if remember and FE then
        FE.write_state("stage", on and "full" or "simple")
        if remember == "user" then o.stage_auto = false end
    end
    if on == (o.stage and true or false) then return end
    o.stage = on
    if not S.on then return end
    if on then
        stage_opts(true)
        for _, k in ipairs({ "left", "right", "top", "bottom" }) do mp.set_property("video-margin-ratio-" .. k, "0") end
        -- a track without any picture gives the shader nothing to run on: hand it the stand-in cover
        if mp.get_property_native("current-tracks/video") == nil then
            local art = mp.command_native({ "expand-path", NOCOVER })
            if art and utils.file_info(art) then mp.commandv("video-add", art, "auto", "", "", "yes") end
        end
        if not S.hidden then stage_set(true) end
        S.stage_t0, S.slow_n = mp.get_time(), 0
    else
        stage_set(false)
        stage_opts(false)
    end
    S.last_static, S.last_dyn = "", ""
    mp.add_timeout(0.05, function() if S.on and not S.hidden then read_queue(); layout(); draw_static(); draw_dynamic() end end)
end

stage_mode_later = function(on, remember) mp.add_timeout(0, function() stage_mode(on, remember) end) end

local function enter()
    if S.on then return end
    S.on = true
    S.saved = {}
    for k, v in pairs(OPTS) do
        S.saved[k] = mp.get_property(k)
        mp.set_property(k, v)
    end
    if o.stage then stage_opts(true) end
    if o.stage and not S.hidden then stage_set(true) end
    S.stage_t0, S.slow_n = mp.get_time(), 0
    lib_init()
    S.saved_rg = mp.get_property("replaygain", "no")
    if S.rg then mp.set_property("replaygain", S.rg) end
    eq_apply()
    mp.commandv("script-message", "osc-visibility", "never", "no_osd")
    if not S.hidden then
        for _, b in ipairs(BINDS) do mp.add_forced_key_binding(b[1], b[2], b[3], b[4]) end
    end
    timer = mp.add_periodic_timer(1 / math.max(10, o.fps), tick)
    mp.set_property_native("user-data/music", { on = true })
end

local function leave()
    if not S.on then return end
    S.on = false
    if timer then timer:kill(); timer = nil end
    search_end()
    for _, b in ipairs(BINDS) do mp.remove_key_binding(b[2]) end
    spec_remove()
    eq_apply()                                   -- S.on is already false: this takes the preset out
    if S.saved_rg then mp.set_property("replaygain", S.saved_rg) end
    S.sleep_until = nil
    stage_set(false)
    for k, v in pairs(S.saved or {}) do if v ~= nil then mp.set_property(k, v) end end
    S.saved = nil
    mp.commandv("script-message", "osc-visibility", "auto", "no_osd")
    ov_static:remove(); ov_dyn:remove()
    S.last_static, S.last_dyn, S.wave, S.wave_key, S.hover, S.drag = "", "", nil, nil, nil, false
    pending = {}
    mp.set_property_native("user-data/music", { on = false })
end

-- music = has sound and no real picture (a cover image is not a picture)
local function tracks_say_music()
    local audio, video = nil, false
    for _, t in ipairs(mp.get_property_native("track-list") or {}) do
        if t.type == "audio" and not audio then audio = t end
        if t.type == "video" and not t.albumart then video = true end
    end
    if not audio or video then return nil end
    return audio
end

-- A track with no picture at all would leave the stage shader nothing to run
-- on (no video, no shader). So an audio file that has neither an embedded
-- cover nor a cover image next to it gets a stand-in: a compact disc drawn by
-- code (art/no-cover.png). An embedded cover always wins over it.
local COVER_NAMES = { cover = true, folder = true, front = true, albumart = true, album = true,
                      albumartsmall = true, [".folder"] = true, thumb = true }
local IMG_EXT = { jpg = true, jpeg = true, png = true, webp = true, bmp = true, gif = true, avif = true, jxl = true }

mp.add_hook("on_load", 50, function()
    if not o.enabled or not o.stage then return end
    local path = mp.get_property("stream-open-filename", "")
    local ext = path:match("%.([%w]+)$")
    local art = mp.command_native({ "expand-path", NOCOVER })
    local use = ext and AUDIO_EXT[ext:lower()] and not is_url(path) and art and utils.file_info(art) ~= nil
    if use then
        local full = utils.join_path(mp.get_property("working-directory", ""), path)
        local dir, name = utils.split_path(full)
        local stem = strip_ext(name):lower()
        for _, f in ipairs(utils.readdir(dir, "files") or {}) do
            local fe = f:match("%.([%w]+)$")
            local fs = strip_ext(f):lower()
            if fe and IMG_EXT[fe:lower()] and (COVER_NAMES[fs] or fs == stem) then use = false; break end
        end
    end
    mp.set_property_native("cover-art-files", use and { art } or {})
end)

mp.add_hook("on_preloaded", 50, function()
    if not o.enabled then return end
    local audio = tracks_say_music()
    if audio then
        enter()
        spec_apply(audio["demux-channel-count"], audio["demux-samplerate"])
    else
        leave()
    end
end)

mp.register_event("file-loaded", function()
    if not S.on then return end
    S.scroll_user = false
    S.counted = false
    S.ly_user_t, S.lyric_idx = nil, nil
    -- a song starts from the beginning next time; an audiobook or a long mix resumes where it stopped
    local keep = S.saved and S.saved["save-position-on-quit"] or "no"
    mp.set_property("save-position-on-quit", (mp.get_property_number("duration", 0) > 1200) and keep or "no")
    autoload()
    lyrics_load()
    refresh()
    wave_start()
end)

mp.register_event("end-file", function()
    if S.on then S.wave, S.wave_key = nil, nil end
end)

for _, p in ipairs({ "osd-dimensions", "metadata", "playlist", "video-params", "audio-out-params", "volume",
                     "loop-file", "loop-playlist", "audio-params", "chapter-list" }) do
    mp.observe_property(p, "native", function() if S.on then refresh() end end)
end
mp.observe_property("mouse-pos", "native", on_mouse_move)

-- ---------- commands ----------
mp.add_key_binding("M", "music-toggle", function()
    if not S.on then
        mp.osd_message("Music mode starts by itself on audio files")
        return
    end
    S.hidden = not S.hidden
    if S.hidden then
        ov_static:remove(); ov_dyn:remove()
        S.last_static, S.last_dyn = "", ""
        search_end()
        for _, b in ipairs(BINDS) do mp.remove_key_binding(b[2]) end
        for _, k in ipairs({ "left", "right", "top", "bottom" }) do mp.set_property("video-margin-ratio-" .. k, "0") end
        if o.stage then stage_set(false); mp.set_property("keepaspect", "yes") end      -- just the cover, as it is
    else
        for _, b in ipairs(BINDS) do mp.add_forced_key_binding(b[1], b[2], b[3], b[4]) end
        if o.stage then mp.set_property("keepaspect", "no"); stage_set(true) end
        refresh()
    end
end)

mp.add_key_binding(nil, "music-shuffle", function()
    S.shuffle = not S.shuffle
    mp.command(S.shuffle and "playlist-shuffle" or "playlist-unshuffle")
    refresh()
end)

mp.add_key_binding(nil, "music-repeat", function()
    local loopf, loopp = mp.get_property("loop-file"), mp.get_property("loop-playlist")
    if loopf ~= "no" then mp.set_property("loop-file", "no"); mp.set_property("loop-playlist", "no")
    elseif loopp ~= "no" then mp.set_property("loop-playlist", "no"); mp.set_property("loop-file", "inf")
    else mp.set_property("loop-playlist", "inf") end
    refresh()
end)

mp.add_key_binding(nil, "music-spectrum", function()
    if not S.on then return end
    if S.graph then
        o.spectrum = false
        spec_remove()
    else
        o.spectrum = true
        spec_apply(mp.get_property_number("audio-params/channel-count"), mp.get_property_number("audio-params/samplerate"))
    end
    S.last_static = ""
    refresh()
end)

-- intro scan (iRiver): ten seconds of every track in the queue
mp.add_key_binding(nil, "music-intro", function()
    if not S.on then return end
    S.intro = not S.intro
    mp.osd_message(S.intro and (o.lang == "ru" and "Обзор: по 10 секунд каждого трека" or "Intro scan: 10 seconds of each track")
        or (o.lang == "ru" and "Обзор выключен" or "Intro scan off"), 2)
end)

-- A-B repeat: first press marks A, second marks B and loops, third clears
mp.add_key_binding(nil, "music-ab", function()
    if not S.on then return end
    mp.command("ab-loop")
end)

-- keep the queue as a playlist (.m3u8 in ~~/library/playlists)
mp.add_key_binding(nil, "music-save-playlist", function()
    if not S.on then return end
    local name = pl_save()
    mp.osd_message(name and (TX2.saved .. ": " .. name) or "?", 3)
    S.last_static = ""
    refresh()
end)

mp.add_key_binding(nil, "music-search", function()
    if not S.on then return end
    search_begin()
    S.last_static = ""
    refresh()
end)

-- the look: a skin by name, or "next" to walk through them; remembered in state/skin.txt
mp.register_script_message("music-skin", function(name)
    if name == "next" or not name then
        local at = 1
        for k, v in ipairs(SKIN_ORDER) do if v == SKIN_NAME then at = k end end
        name = SKIN_ORDER[at % #SKIN_ORDER + 1]
    end
    if not SKINS[name] then return end
    SKIN_NAME, SK = name, SKINS[name]
    FONT, F_HEAD, F_LCD = SK.font, SK.head, SK.lcd
    if FE then FE.write_state("skin", name) end
    S.last_static, S.last_dyn, S.ticker, S.hover, S.title_t0 = "", "", nil, nil, mp.get_time()
    mp.set_property_native("user-data/music/skin", name)
    mp.osd_message(((o.lang == "ru") and "Облик: " or "Look: ") .. ((o.lang == "ru") and SK.ru or SK.en), 2)
    if S.on and not S.hidden then
        mp.add_timeout(0, function() if S.on and not S.hidden then read_queue(); layout(); draw_static(); draw_dynamic() end end)
    end
end)
mp.set_property_native("user-data/music-skin", SKIN_NAME)        -- known to the menu before any track plays

-- the stage by hand: "toggle", "full" or "simple"; the choice is remembered
mp.register_script_message("music-stage", function(what)
    local on = (what == "full") or (what ~= "simple" and not o.stage)
    stage_mode(on, "user")
    mp.osd_message(o.lang == "ru" and (on and "Сцена: полная" or "Сцена: простой вид") or (on and "Stage: full" or "Stage: plain view"), 2)
end)

-- from an empty window: play the whole library shuffled (scan first if there is none yet)
mp.register_script_message("music-play-library", function()
    if not o.enabled or not o.library then return end
    lib_init()
    if LIB.tracks and #LIB.tracks > 0 then
        lib_play(LIB.tracks, 1, true)
    elseif LIB.scanning then
        mp.osd_message(o.lang == "ru" and "Фонотека сканируется: попробуй через минуту" or "The library is being scanned: try again in a minute", 4)
    else
        lib_scan()
        mp.osd_message(o.lang == "ru" and "Музыка ещё не найдена: запущен поиск по дискам" or "No music found yet: the disks are being scanned", 4)
    end
end)

mp.register_script_message("music-rescan", function()
    lib_scan()
    S.last_static = ""
end)

mp.add_key_binding(nil, "music-sound", function()
    if not S.on then return end
    S.eq = S.eq % #EQ + 1
    eq_apply()
    S.last_static = ""
    refresh()
end)

mp.add_key_binding(nil, "music-replaygain", function()
    if not S.on then return end
    local cur = mp.get_property("replaygain", "no")
    S.rg = (cur == "no") and "track" or ((cur == "track") and "album" or "no")
    mp.set_property("replaygain", S.rg)
    S.last_static = ""
    refresh()
end)

mp.add_key_binding(nil, "music-sleep", function()
    if not S.on then return end
    local steps = { 15, 30, 60 }
    local nxt = steps[(S.sleep_step or 0) + 1]
    S.sleep_step = nxt and ((S.sleep_step or 0) + 1) or 0
    S.sleep_until = nxt and (mp.get_time() + nxt * 60) or nil
    S.sleep_shown = nil
    S.last_static = ""
    refresh()
end)

mp.register_event("shutdown", function()
    ov_static:remove(); ov_dyn:remove()
end)
