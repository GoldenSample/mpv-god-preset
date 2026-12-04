-- gui.lua — on-screen menu: every mode as a key, driven by the mouse.
-- Open: right-click the picture, or press m.
-- Close: right-click, m, Esc, or click outside the panel.
--
-- Why, on top of hotkeys: two dozen keys have piled up, and nobody keeps that
-- in their head from a couch or a remote. The menu shows EVERYTHING that is on
-- at a glance, and switches it with one click.
--
-- State is read from the player at draw time rather than cached, so it can
-- never drift out of sync after a keypress or a profile switch.
--
-- LOOK: the front panel of the same device as the music screen. A plate of
-- brushed aluminium with four screws and a black nameplate, keys milled from
-- metal, an amber lamp in every key that is on, captions engraved in a wide
-- grotesque. Fonts: Days One and Play (fonts/). Everything is drawn here with
-- ASS shapes: there is no gradient in ASS, so the metal is built from bands.
--
-- script-opts/gui.conf:  lang=ru   Russian captions
--                        panel=yes the PANEL group (HDR and display modes; needs the display panel script and its tools)

local mp = require 'mp'
local assdraw = require 'mp.assdraw'
local options = require 'mp.options'

local o = { lang = "auto", panel = false }
options.read_options(o, "gui")
local okfe, FE = pcall(dofile, mp.command_native({ "expand-path", "~~/lib/fe_common.lua" }))
if not okfe then FE = nil end
local RU = (FE and FE.lang(o.lang) or ((o.lang == "ru") and "ru" or "en")) == "ru"

-- ---------- picture quality: three steps, remembered ----------
-- The steps are profiles of mpv.conf (q-fast, q-standard, q-high). A config
-- without them (an older or a hand-made one) simply gets no quality buttons.
local QUALITY = FE and FE.read_state("quality") or nil
local function has_profile(name)
    for _, p in ipairs(mp.get_property_native("profile-list") or {}) do
        if p.name == name then return true end
    end
    return false
end
local HAS_Q = has_profile("q-fast") and has_profile("q-standard") and has_profile("q-high")
local function music_on() return mp.get_property_native("user-data/music/on") == true end
local function quality_apply()
    -- the music screen runs its own cheap scalers and puts the old ones back
    -- when it leaves: applying a step under it would be lost, so wait for it
    if HAS_Q and QUALITY and not music_on() then mp.commandv("apply-profile", "q-" .. QUALITY) end
end
local function quality_set(name)
    QUALITY = name
    if FE then FE.write_state("quality", name) end
    quality_apply()
    local cap = ({ fast = RU and "быстро" or "fast", standard = RU and "стандарт" or "standard", high = RU and "высокое" or "high" })[name]
    mp.osd_message((RU and "Качество картинки: " or "Picture quality: ") .. cap
        .. (music_on() and (RU and " (применится к видео)" or " (applies to video)") or ""), 2)
end
if HAS_Q then
    if QUALITY ~= "fast" and QUALITY ~= "standard" and QUALITY ~= "high" then QUALITY = nil end
    quality_apply()
    mp.observe_property("user-data/music/on", "native", function(_, v) if v ~= true then quality_apply() end end)
end
-- the same from a key or another script:  script-message fe-quality fast|standard|high
mp.register_script_message("fe-quality", function(name)
    if HAS_Q and (name == "fast" or name == "standard" or name == "high") then quality_set(name) end
end)
-- with nothing remembered yet, the lit button is what the config itself asks for; read once at
-- start, because the music screen later swaps in its own cheap scalers
local BOOT_Q = (function()
    local sc = mp.get_property("scale", "")
    return (sc == "bilinear") and "fast" or ((sc == "ewa_lanczossharp") and "high" or "standard")
end)()
local function quality_is(name) return (QUALITY or BOOT_Q) == name end

local open, hover, timer = false, nil, nil

-- ---------- palette ----------
local P = {
    chrome = "#E6E8EA", steel = "#8C9299", dark = "#5C6268", ink = "#03101C", white = "#FFFFFF",
    plate = "#14181C", gold = "#FFC94D", amber = "#FF9A3C", red = "#FF3A24", lamp_off = "#4A3A2A",
}
local F_HEAD, F_TEXT = "Days One", "Play"

-- ---------- geometry ----------
-- Sized for a 1080-tall OSD and scaled to the real one: on 4K and 8K panels
-- the menu has to stay readable from the couch instead of shrinking into a
-- postage stamp in the corner.
local BASE = { pad = 34, bw = 276, bh = 52, gap = 10, cols = 3,
               title_h = 40, fs = 20, fs_small = 18, fs_grp = 14, fs_key = 13,
               radius = 9, head = 66 }
local G = {}
for k, v in pairs(BASE) do G[k] = v end

-- ---------- state readers ----------
local function shaders() return mp.get_property_native("glsl-shaders") or {} end

local function has_shader(pat)
    for _, s in ipairs(shaders()) do if s:find(pat) then return true end end
    return false
end

local function cur_vpy()
    for _, f in ipairs(mp.get_property_native("vf") or {}) do
        if f.name == "vapoursynth" and f.params and f.params.file then
            return f.params.file:match("([^/\\]+)%.vpy$")
        end
    end
    return nil
end

local function deband_level()
    if not mp.get_property_bool("deband", false) then return nil end
    local th = mp.get_property_number("deband-threshold", 0)
    if th >= 80 then return "xtreme" elseif th >= 60 then return "strong"
    elseif th >= 40 then return (mp.get_property_number("deband-grain",0) <= 8) and "HDR" or "medium"
    else return "light" end
end

-- ---------- button table ----------
-- on() = is it active right now; act() = what a click does; ru = the Russian caption
local BUTTONS = {
  { grp = "FRAME", ru = "КАДР" },
  { label = "NLS: fill the screen", ru = "NLS: во весь экран", key = "n",
    on  = function() return has_shader("nls%-") end,
    act = function() mp.commandv("script-binding", "nls-toggle") end },
  { label = "more zoom", ru = "больше зума", key = "Alt+n", small = true,
    act = function() mp.commandv("script-binding", "nls-more-zoom") end },
  { label = "more stretch", ru = "больше растяжки", key = "Alt+N", small = true,
    act = function() mp.commandv("script-binding", "nls-less-zoom") end },

  { grp = "AGAINST HALOS", ru = "ПРОТИВ ОРЕОЛОВ" },
  { label = "anti-bloom", ru = "анти-блуминг", key = "A", note = "peak 600", note_ru = "пик 600",
    on  = function() local p = mp.get_property("target-peak"); return p and p ~= "auto" end,
    act = function()
        local p = mp.get_property("target-peak")
        if p and p ~= "auto" then mp.commandv("apply-profile","hdr-antibloom","restore")
        else mp.commandv("apply-profile","hdr-antibloom") end
    end },
  { label = "dark film in SDR", ru = "тёмное кино в SDR", key = "S",
    on  = function() return mp.get_property("target-trc") == "gamma2.2" end,
    act = function()
        if mp.get_property("target-trc") == "gamma2.2" then
            mp.commandv("apply-profile","sdr-dark-cinema","restore")
        else mp.commandv("apply-profile","sdr-dark-cinema") end
    end },
  { label = "cycle peak cap", ru = "срез пика по кругу", key = "k",
    act = function() mp.commandv("cycle-values","profile","peak-1000","peak-600","peak-400") end },

  { grp = "DEBAND", ru = "ДЕБАНД" },
  { label = "light", ru = "лёгкий", key = "1", on = function() return deband_level()=="light"  end,
    act = function() mp.commandv("apply-profile","deband-light") end },
  { label = "medium", ru = "средний", key = "2", on = function() return deband_level()=="medium" end,
    act = function() mp.commandv("apply-profile","deband-medium") end },
  { label = "strong", ru = "сильный", key = "3", on = function() return deband_level()=="strong" end,
    act = function() mp.commandv("apply-profile","deband-strong") end },
  { label = "for HDR", ru = "для HDR", key = "5", on = function() return deband_level()=="HDR" end,
    act = function() mp.commandv("apply-profile","deband-hdr") end },
  { label = "off", ru = "выключен", key = "0", on = function() return deband_level()==nil end,
    act = function() mp.set_property_bool("deband", false) end },

  { grp = "NEURAL", ru = "НЕЙРОСЕТИ" },
  { label = "RIFE: smoothness", ru = "RIFE: плавность", key = "r", on = function() return cur_vpy()=="rife" end,
    act = function() mp.commandv("script-binding","smart-rife") end },
  { label = "anime upscale", ru = "апскейл аниме", key = "u", on = function() return cur_vpy()=="janai" end,
    act = function() mp.commandv("script-binding","smart-upscale") end },
  { label = "Envy: all in one", ru = "Envy: всё сразу", key = "e", on = function() return cur_vpy()=="envy" end,
    act = function() mp.commandv("script-binding","smart-envy") end },
  { label = "live-action upscale", ru = "апскейл кино", key = "L", on = function() return cur_vpy()=="liveaction" end,
    act = function() mp.commandv("script-binding","smart-liveaction") end },
  { label = "upscale to 8K", ru = "апскейл до 8K", key = "8", on = function() return cur_vpy()=="janai8k" end,
    act = function() mp.commandv("script-binding","smart-8k") end },
}

if o.panel then
    local add = {
      { grp = "PANEL (manual)", ru = "ПАНЕЛЬ (вручную)" },
      { label = "HDR", ru = "HDR", key = "Ctrl+h", note = "auto off", note_ru = "авто выкл",
        on  = function() return mp.get_property("user-data/panel/hdr") == "on" end,
        act = function() mp.commandv("script-message", "panel-hdr-toggle") end },
      { label = "4K 120", key = "", small = true,
        act = function() mp.commandv("script-message", "panel-res-4k120") end },
      { label = "4K 60", key = "", small = true,
        act = function() mp.commandv("script-message", "panel-res-4k60") end },
      { label = "8K 60", key = "", small = true,
        act = function() mp.commandv("script-message", "panel-res-8k60") end },
      { label = "4K 165", key = "", small = true,
        act = function() mp.commandv("script-message", "panel-res-4k165") end },
    }
    for _, b in ipairs(add) do BUTTONS[#BUTTONS + 1] = b end
end

-- the light package has no neural stack next to the player: its group would be five dead buttons
if FE and not FE.has_neural() then
    local keep, skip = {}, false
    for _, b in ipairs(BUTTONS) do
        if b.grp then skip = (b.grp == "NEURAL" or b.grp == "NEURAL NETWORKS" or (b.ru or ""):find("НЕЙРО") ~= nil) end
        if not skip then keep[#keep + 1] = b end
    end
    BUTTONS = keep
end

do
    local add = {
      { grp = "PLAYER", ru = "ПЛЕЕР" },
      { label = "open a file", ru = "открыть файл", key = "o",
        act = function() mp.commandv("script-binding", "gui-toggle"); mp.commandv("script-message", "fe-open-file") end },
      { label = "all keys", ru = "все клавиши", key = "F2",
        act = function() mp.commandv("script-binding", "gui-toggle"); mp.commandv("script-binding", "help-toggle") end },
    }
    if HAS_Q then
        add[#add + 1] = { label = "quality: fast", ru = "качество: быстро", key = "", small = true,
            on = function() return quality_is("fast") end, act = function() quality_set("fast") end }
        add[#add + 1] = { label = "quality: standard", ru = "качество: стандарт", key = "", small = true,
            on = function() return quality_is("standard") end, act = function() quality_set("standard") end }
        add[#add + 1] = { label = "quality: high", ru = "качество: высокое", key = "", small = true,
            on = function() return quality_is("high") end, act = function() quality_set("high") end }
    end
    for _, b in ipairs(add) do BUTTONS[#BUTTONS + 1] = b end
end

-- the look of the music screen: three skins, remembered by music.lua
local function skin_is(name)
    local cur = mp.get_property_native("user-data/music/skin") or mp.get_property_native("user-data/music-skin")
    return cur == name
end
for _, b in ipairs({
  { grp = "LOOK OF THE MUSIC SCREEN", ru = "ОБЛИК ЭКРАНА МУЗЫКИ" },
  { label = "ENVY-001: the device", ru = "ЭНВИ-001: прибор", key = "",
    on = function() return skin_is("device") end, act = function() mp.commandv("script-message", "music-skin", "device") end },
  { label = "AERO: glass and gel", ru = "АЭРО: стекло и гель", key = "",
    on = function() return skin_is("aero") end, act = function() mp.commandv("script-message", "music-skin", "aero") end },
  { label = "QUIET: almost nothing", ru = "ТИШИНА: почти ничего", key = "",
    on = function() return skin_is("quiet") end, act = function() mp.commandv("script-message", "music-skin", "quiet") end },
  { label = "TIER: megastructure", ru = "ЯРУС: мегаструктура", key = "",
    on = function() return skin_is("tier") end, act = function() mp.commandv("script-message", "music-skin", "tier") end },
}) do BUTTONS[#BUTTONS + 1] = b end

for _, b in ipairs({
  { grp = "MUSIC", ru = "МУЗЫКА" },
  { label = "stage: full view", ru = "сцена: полный вид", key = "",
    on  = function() return mp.get_property_native("user-data/music/stage/want") == true end,
    act = function() mp.commandv("script-message", "music-stage", "toggle") end },
  { label = "intro scan 10 s", ru = "обзор по 10 с", key = "",
    on  = function() return mp.get_property_native("user-data/music/intro") == true end,
    act = function() mp.commandv("script-binding", "music/music-intro") end },
  { label = "A-B repeat", ru = "повтор A-B", key = "",
    on  = function() return mp.get_property_number("ab-loop-a") ~= nil end,
    act = function() mp.commandv("script-binding", "music/music-ab") end },
  { label = "rescan library", ru = "обновить фонотеку", key = "", small = true,
    act = function() mp.commandv("script-message", "music-rescan") end },
  { grp = "DIAGNOSTICS", ru = "ДИАГНОСТИКА" },
  { label = "metrics console", ru = "измеритель кадра", key = "F1",
    act = function() mp.commandv("script-binding","console-toggle") end },
  { label = "mpv stats", ru = "статистика mpv", key = "TAB",
    act = function() mp.commandv("script-binding","stats/display-stats-toggle") end },
}) do BUTTONS[#BUTTONS + 1] = b end

-- ---------- drawing primitives ----------
-- ⚠ Оплачено отладкой: assdraw МАСШТАБИРУЕТ координаты (на 2^(scale-1), по
-- умолчанию это ×8). Писать "m x y l x y" руками через append нельзя — фигура
-- схлопнется в угол экрана. Только через методы move_to / line_to /
-- round_rect_cw, они умножают сами.
local function bgr(hex)
    local r, g, b = hex:match("#(%x%x)(%x%x)(%x%x)")
    return b .. g .. r
end

local function fill(hex, alpha) return ("\\1c&H%s&\\1a&H%02X&"):format(bgr(hex), alpha or 0) end

local function mix_hex(h1, h2, t)
    local function rgb(h) local r, g, b = h:match("#(%x%x)(%x%x)(%x%x)"); return tonumber(r, 16), tonumber(g, 16), tonumber(b, 16) end
    local r1, g1, b1 = rgb(h1)
    local r2, g2, b2 = rgb(h2)
    return ("#%02X%02X%02X"):format(math.floor(r1 + (r2 - r1) * t + 0.5), math.floor(g1 + (g2 - g1) * t + 0.5),
        math.floor(b1 + (b2 - b1) * t + 0.5))
end

local function rrect(a, x0, y0, x1, y1, r, hex, alpha, extra)
    a:new_event()
    a:append(("{\\an7\\pos(0,0)\\bord0\\shad0%s%s}"):format(fill(hex, alpha), extra or ""))
    a:draw_start(); a:round_rect_cw(x0, y0, x1, y1, math.min(r, (x1 - x0) / 2, (y1 - y0) / 2)); a:draw_stop()
end

local function rframe(a, x0, y0, x1, y1, r, hex, alpha, width)
    a:new_event()
    a:append(("{\\an7\\pos(0,0)\\shad0\\bord%.1f\\1a&HFF&\\3c&H%s&\\3a&H%02X&}"):format(width, bgr(hex), alpha or 0))
    a:draw_start(); a:round_rect_cw(x0, y0, x1, y1, math.min(r, (x1 - x0) / 2, (y1 - y0) / 2)); a:draw_stop()
end

-- vertical gradient in a rounded rectangle, built from bands (edges on whole pixels, or seams show)
local function gradient(a, x0, y0, x1, y1, r, c_top, c_bot, a_top, a_bot, n)
    r = math.min(r, (x1 - x0) / 2, (y1 - y0) / 2)
    local function inset(y)
        if y < y0 + r then local d = y0 + r - y; return r - math.sqrt(math.max(0, r * r - d * d))
        elseif y > y1 - r then local d = y - (y1 - r); return r - math.sqrt(math.max(0, r * r - d * d)) end
        return 0
    end
    local ys = {}
    for k = 0, n do ys[#ys + 1] = y0 + (y1 - y0) * k / n end
    if r > 2 then
        local steps = math.max(3, math.min(8, math.floor(r / 2)))
        for k = 1, steps - 1 do
            local d = r * (1 - math.cos(k / steps * math.pi / 2))
            ys[#ys + 1] = y0 + d; ys[#ys + 1] = y1 - d
        end
    end
    table.sort(ys)
    for k = 1, #ys - 1 do
        local ya, yb = math.floor(ys[k] + 0.5), math.floor(ys[k + 1] + 0.5)
        if yb > ya then
            local t = math.max(0, math.min(1, ((ys[k] + ys[k + 1]) / 2 - y0) / (y1 - y0)))
            local ia, ib = inset(ya), inset(yb)
            a:new_event()
            a:append(("{\\an7\\pos(0,0)\\bord0\\shad0%s}"):format(fill(mix_hex(c_top, c_bot, t), math.floor(a_top + (a_bot - a_top) * t + 0.5))))
            a:draw_start()
            a:move_to(x0 + ia, ya); a:line_to(x1 - ia, ya); a:line_to(x1 - ib, yb); a:line_to(x0 + ib, yb)
            a:draw_stop()
        end
    end
end

local function text(a, x, y, an, font, weight, size, hex, str, alpha)
    a:new_event()
    a:append(("{\\an%d\\pos(%.1f,%.1f)\\bord0\\shad0\\q2\\fn%s\\b%d\\fs%.1f%s}"):format(an, x, y, font, weight, size, fill(hex, alpha or 0)))
    a:append((str:gsub("\\", "\\\226\129\160"):gsub("{", "\\{")))
end

-- engraved: the dark cut and the lit lower edge under it
local function engrave(a, x, y, an, font, weight, size, str, alpha, u)
    text(a, x, y + u, an, font, weight, size, P.white, str, 0x70)
    text(a, x, y, an, font, weight, size, P.ink, str, alpha or 0x10)
end

local function lamp(a, cx, cy, r, on)
    if on then rrect(a, cx - r * 2, cy - r * 2, cx + r * 2, cy + r * 2, r * 2, P.amber, 0xA0, ("\\blur%.1f"):format(r * 0.9)) end
    rrect(a, cx - r * 1.35, cy - r * 1.35, cx + r * 1.35, cy + r * 1.35, r * 1.35, P.ink, 0x50)
    gradient(a, cx - r, cy - r, cx + r, cy + r, r, on and P.gold or P.lamp_off, on and P.amber or P.ink, 0, 0, 6)
    rrect(a, cx - r * 0.55, cy - r * 0.7, cx + r * 0.2, cy - r * 0.15, r * 0.3, P.white, on and 0x50 or 0xB0)
end

-- brushed aluminium: a light-to-dark body and a few hundred hairlines across it
local function brushed(a, x0, y0, x1, y1, r, u)
    rrect(a, x0 + 2 * u, y0 + 10 * u, x1 + 2 * u, y1 + 14 * u, r, P.ink, 0x70, ("\\blur%.1f"):format(12 * u))
    gradient(a, x0, y0, x1, y1, r, P.chrome, P.steel, 0, 0, 24)
    for pass = 1, 2 do
        a:new_event()
        a:append(("{\\an7\\pos(0,0)\\bord0\\shad0%s}"):format(fill(pass == 1 and P.white or P.ink, pass == 1 and 0xD4 or 0xE2)))
        a:draw_start()
        local seed = pass * 7919
        local y = y0 + r * 0.4
        while y < y1 - r * 0.4 do
            seed = (seed * 1103515245 + 12345) % 2147483648
            local step = (1 + seed % 4) * math.max(1, math.floor(u + 0.5))
            local len = (x1 - x0) * (0.25 + (seed % 700) / 1000)
            local xs = x0 + r * 0.5 + ((seed / 7) % 1000) / 1000 * math.max(1, (x1 - x0 - r - len))
            a:rect_cw(xs, y, xs + len, y + math.max(1, math.floor(u + 0.5)))
            y = y + step
        end
        a:draw_stop()
    end
    rframe(a, x0, y0, x1, y1, r, P.ink, 0x70, math.max(1, 1.2 * u))
    a:new_event()
    a:append(("{\\an7\\pos(0,0)\\bord0\\shad0%s\\clip(%d,%d,%d,%d)}"):format(fill(P.white, 0x50), math.floor(x0), math.floor(y0), math.ceil(x1), math.floor(y0 + 2.5 * u)))
    a:draw_start(); a:round_rect_cw(x0, y0, x1, y1, r); a:draw_stop()
end

local function screw(a, cx, cy, r, u)
    rrect(a, cx - r * 1.2, cy - r * 1.2, cx + r * 1.2, cy + r * 1.2, r * 1.2, P.ink, 0x70)
    gradient(a, cx - r, cy - r, cx + r, cy + r, r, P.chrome, P.dark, 0, 0, 6)
    rrect(a, cx - r * 0.75, cy - math.max(1, u), cx + r * 0.75, cy + math.max(1, u), u, P.ink, 0x30)
end

-- ---------- layout ----------
local function osd_size()
    local d = mp.get_property_native("osd-dimensions")
    local W = (d and d.w and d.w > 0) and d.w or mp.get_property_number("osd-width", 0)
    local H = (d and d.h and d.h > 0) and d.h or mp.get_property_number("osd-height", 0)
    if not W or W <= 0 then W = 1920 end
    if not H or H <= 0 then H = 1080 end
    return W, H
end

local function rescale(H)
    local s = math.max(0.6, math.min(4, H / 1080))
    for k, v in pairs(BASE) do
        G[k] = (k == "cols") and v or math.floor(v * s + 0.5)
    end
    G.u = s
end

local function layout()
    local W, H = osd_size()
    rescale(H)
    local col, items, y = 0, {}, G.head
    for _, b in ipairs(BUTTONS) do
        if b.grp then
            if col > 0 then y = y + G.bh + G.gap; col = 0 end
            y = y + G.title_h
            items[#items+1] = { grp = RU and b.ru or b.grp, y = y - math.floor(G.title_h * 0.50) }
        else
            items[#items+1] = { btn = b, x = col * (G.bw + G.gap), y = y, w = G.bw, h = G.bh }
            col = col + 1
            if col >= G.cols then col = 0; y = y + G.bh + G.gap end
        end
    end
    if col > 0 then y = y + G.bh + G.gap end
    local pw = G.cols * G.bw + (G.cols - 1) * G.gap + G.pad * 2
    local ph = y + G.pad - G.gap
    return items, math.floor((W - pw) / 2), math.floor((H - ph) / 2), pw, ph, W, H
end

local function hit(items, ox, oy, mx, my)
    for _, it in ipairs(items) do
        if it.btn then
            local x, y = ox + G.pad + it.x, oy + it.y
            if mx >= x and mx <= x + it.w and my >= y and my <= y + it.h then return it end
        end
    end
    return nil
end

-- ---------- drawing ----------
local function draw()
    if not open then return end
    local items, ox, oy, pw, ph, W, H = layout()
    local a = assdraw.ass_new()
    local u = G.u

    -- the plate, its screws and the nameplate
    brushed(a, ox, oy, ox + pw, oy + ph, G.radius * 1.6, u)
    for _, c in ipairs({ { ox + 16 * u, oy + 16 * u }, { ox + pw - 16 * u, oy + 16 * u }, { ox + 16 * u, oy + ph - 16 * u }, { ox + pw - 16 * u, oy + ph - 16 * u } }) do
        screw(a, c[1], c[2], 6 * u, u)
    end
    local nx0, ny0, nx1, ny1 = ox + G.pad, oy + 14 * u, ox + pw - G.pad, oy + G.head - 12 * u
    rrect(a, nx0, ny0, nx1, ny1, 5 * u, P.plate, 0)
    rframe(a, nx0, ny0, nx1, ny1, 5 * u, P.white, 0xA0, math.max(1, u))
    lamp(a, nx0 + 20 * u, (ny0 + ny1) / 2, 6 * u, true)
    text(a, nx0 + 40 * u, (ny0 + ny1) / 2, 4, F_HEAD, 400, G.fs, P.white, RU and "ЭНВИ-001   ·   ПУЛЬТ РЕЖИМОВ" or "ENVY-001   ·   MODE PANEL", 0x08)
    text(a, nx1 - 16 * u, (ny0 + ny1) / 2, 6, F_TEXT, 400, G.fs_key + 2 * u, P.white,
        RU and "правый клик или m: закрыть" or "right-click or m to close", 0x70)

    for _, it in ipairs(items) do
        if it.grp then
            engrave(a, ox + G.pad, oy + it.y, 4, F_HEAD, 400, G.fs_grp, it.grp, 0x18, u)
            local tw = (#it.grp:gsub("[\128-\191]", "")) * G.fs_grp * 0.78 + 14 * u
            a:new_event()
            a:append(("{\\an7\\pos(0,0)\\bord0\\shad0%s}"):format(fill(P.ink, 0x90)))
            a:draw_start(); a:rect_cw(ox + G.pad + tw, oy + it.y, ox + pw - G.pad, oy + it.y + math.max(1, u)); a:draw_stop()
            a:new_event()
            a:append(("{\\an7\\pos(0,0)\\bord0\\shad0%s}"):format(fill(P.white, 0x70)))
            a:draw_start(); a:rect_cw(ox + G.pad + tw, oy + it.y + math.max(1, u), ox + pw - G.pad, oy + it.y + 2 * math.max(1, u)); a:draw_stop()
        else
            local b = it.btn
            local x, y = ox + G.pad + it.x, oy + it.y
            local active = b.on and b.on() or false
            local hot = (hover == it)
            local push = active and 1.5 * u or 0          -- a key that is on sits a little lower

            -- the well, then the key
            rrect(a, x - 2 * u, y - 2 * u, x + it.w + 2 * u, y + it.h + 3 * u, G.radius + 2 * u, P.ink, 0x40)
            gradient(a, x, y + push, x + it.w, y + it.h + push, G.radius,
                hot and P.white or (active and mix_hex(P.chrome, P.steel, 0.25) or P.chrome),
                active and mix_hex(P.steel, P.dark, 0.35) or P.steel, 0, 0, 10)
            gradient(a, x + 3 * u, y + 2 * u + push, x + it.w - 3 * u, y + it.h * 0.45 + push, G.radius * 0.7, P.white, P.white, 0x98, 0xF0, 3)
            rframe(a, x, y + push, x + it.w, y + it.h + push, G.radius, P.ink, 0x80, math.max(1, 1.1 * u))

            local tx = x + 16 * u
            if b.on then
                lamp(a, x + 18 * u, y + it.h / 2 + push, 6 * u, active)
                tx = x + 36 * u
            end
            local lbl = RU and b.ru or b.label
            local note = RU and b.note_ru or b.note
            local ly = y + it.h / 2 + push - ((note and not b.small) and 7 * u or 0)
            engrave(a, tx, ly, 4, F_TEXT, 700, b.small and G.fs_small or G.fs, lbl, hot and 0 or 0x18, u)
            if note and not b.small then
                engrave(a, tx, ly + G.fs * 0.86, 4, F_TEXT, 400, G.fs_key, note, 0x40, u)
            end
            if b.key and b.key ~= "" then
                engrave(a, x + it.w - 12 * u, y + it.h / 2 + push, 6, F_HEAD, 400, G.fs_key, b.key, 0x48, u)
            end
        end
    end

    mp.set_osd_ass(W, H, a.text)
end

-- ---------- input ----------
local function on_mouse()
    if not open then return end
    local pos = mp.get_property_native("mouse-pos")
    if not pos then return end
    local items, ox, oy = layout()
    local h = hit(items, ox, oy, pos.x, pos.y)
    if h ~= hover then hover = h; draw() end
end

local function click()
    if not open then return end
    local pos = mp.get_property_native("mouse-pos")
    if not pos then return end
    local items, ox, oy, pw, ph = layout()
    local h = hit(items, ox, oy, pos.x, pos.y)
    if h then
        h.btn.act()
        mp.add_timeout(0.05, draw)          -- let the change settle
    elseif pos.x < ox or pos.x > ox + pw or pos.y < oy or pos.y > oy + ph then
        mp.commandv("script-binding", "gui-toggle")
    end
end

local BINDS = {
    { "MBTN_LEFT",  "gui-click", click },
    { "MBTN_RIGHT", "gui-close", function() mp.commandv("script-binding", "gui-toggle") end },
    { "ESC",        "gui-esc",   function() mp.commandv("script-binding", "gui-toggle") end },
}

local function toggle()
    open = not open
    if open then
        for _, b in ipairs(BINDS) do mp.add_forced_key_binding(b[1], b[2], b[3]) end
        mp.observe_property("mouse-pos", "native", on_mouse)
        draw()
        timer = mp.add_periodic_timer(0.5, draw)   -- keys can change state too
    else
        for _, b in ipairs(BINDS) do mp.remove_key_binding(b[2]) end
        mp.unobserve_property(on_mouse)
        if timer then timer:kill(); timer = nil end
        hover = nil
        mp.set_osd_ass(0, 0, "")
    end
    local _, _, _, _, ph, _, H = layout()
    mp.set_property_native("user-data/gui", { open = open, buttons = #BUTTONS, height = ph, osd_h = H, quality = QUALITY or "",
                                              lang = RU and "ru" or "en" })
end

mp.add_key_binding(nil, "gui-toggle", toggle)
mp.register_event("shutdown", function() mp.set_osd_ass(0, 0, "") end)
