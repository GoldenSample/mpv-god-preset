-- Free Envy: the things a first-time user needs and a bare mpv does not give.
--
--   F2          the key sheet: every key of the preset on one plate
--   o           "Open file" dialog of Windows (several files become a queue)
--   empty window: a start card instead of a bare logo (drop a file, o, Enter, m, F2)
--   Enter on the empty window: play the whole music library, shuffled
--
-- Also: when Windows speaks Russian and the config names no languages, Russian
-- audio and subtitles are preferred, then English.
--
-- LOOK: the same instrument plate as the menu and the console.
-- script-opts/help.conf:  lang=auto|ru|en   start_card=yes|no

local mp = require 'mp'
local assdraw = require 'mp.assdraw'
local utils = require 'mp.utils'
local options = require 'mp.options'

local o = { lang = "auto", start_card = true }
options.read_options(o, "help")

local okfe, FE = pcall(dofile, mp.command_native({ "expand-path", "~~/lib/fe_common.lua" }))
if not okfe then FE = nil end
local RU = (FE and FE.lang(o.lang) or ((o.lang == "ru") and "ru" or "en")) == "ru"
local NEURAL = (not FE) or FE.has_neural()

local P = { plate = "#14181C", chrome = "#E6E8EA", steel = "#8C9299", white = "#FFFFFF", gold = "#FFC94D",
            amber = "#FF9A3C", ink = "#03101C", sky = "#8FD3FF" }
local F_HEAD, F_TEXT = "Days One", "Play"

-- ---------- the sheet ----------
-- keys = what has to be bound for the row to be true (the acceptance test
-- reads this list and checks every key against the player's real bindings);
-- cap = what is printed on the key cap; music = bound only on the music screen.
local SHEET = {
  { en = "PLAYER", ru = "ПЛЕЕР", rows = {
    { keys = { "SPACE" }, cap = "SPACE", en = "pause and play", ru = "пауза и пуск" },
    { keys = { "LEFT", "RIGHT" }, cap = "←  →", en = "5 seconds back, forward", ru = "на 5 секунд назад, вперёд" },
    { keys = { "UP", "DOWN" }, cap = "↑  ↓", en = "1 minute forward, back", ru = "на минуту вперёд, назад" },
    { keys = { "f" }, cap = "f", en = "full screen (also a double click)", ru = "во весь экран (и двойной клик)" },
    { keys = { "o" }, cap = "o", en = "open a file", ru = "открыть файл" },
    { keys = { "m" }, cap = "m", en = "the menu (also a right click)", ru = "меню (и правый клик)" },
    { keys = { "F2" }, cap = "F2", en = "this sheet", ru = "этот лист" },
    { keys = { "F1" }, cap = "F1", en = "frame meter: is the picture keeping up", ru = "измеритель кадра: успевает ли картинка" },
    { keys = { "TAB" }, cap = "TAB", en = "mpv statistics", ru = "статистика mpv" },
    { keys = { "s" }, cap = "s", en = "screenshot to the desktop", ru = "снимок кадра на рабочий стол" },
    { keys = { "q" }, cap = "q", en = "quit", ru = "выход" },
    { mouse = true, cap = RU and "колесо" or "wheel", en = "volume", ru = "громкость" },
  } },
  { en = "PICTURE", ru = "КАРТИНКА", rows = {
    { keys = { "n", "N" }, cap = "n  N", en = "wide film fills the screen, off", ru = "широкий фильм во весь экран, выкл" },
    { keys = { "1", "2", "3", "4" }, cap = "1 2 3 4", en = "deband: light to extreme", ru = "дебанд: от лёгкого до крайнего" },
    { keys = { "5" }, cap = "5", en = "deband for HDR", ru = "дебанд для HDR" },
    { keys = { "0" }, cap = "0", en = "deband off", ru = "дебанд выключить" },
    { keys = { "A", "Alt+a" }, cap = "A  Alt+a", en = "anti-bloom for dark HDR films, off", ru = "против ореолов в тёмном HDR, выкл" },
    { keys = { "S", "Alt+s" }, cap = "S  Alt+s", en = "dark film in SDR, off", ru = "тёмное кино в SDR, выкл" },
    { keys = { "k", "K" }, cap = "k  K", en = "cap the HDR peak, back to auto", ru = "срез пика HDR, вернуть авто" },
    { keys = { "p" }, cap = "p", en = "dynamic tone mapping on, off", ru = "динамический тонмаппинг вкл, выкл" },
  } },
  { en = "MUSIC", ru = "МУЗЫКА", rows = {
    { mouse = true, cap = RU and "клик" or "click", en = "a row: play it. A star: rate. A lyric line: jump", ru = "строка: играть. Звезда: оценка. Строка текста: перемотка" },
    { mouse = true, cap = RU and "правый" or "right", en = "a track: play it next", ru = "по треку: играть следующим" },
    { keys = { "/" }, music = true, cap = "/", en = "search the library, Esc clears", ru = "поиск по фонотеке, Esc сброс" },
    { keys = { "x" }, music = true, cap = "x", en = "shuffle", ru = "вперемешку" },
    { keys = { "R" }, music = true, cap = "R", en = "repeat: all, one, off", ru = "повтор: всё, один, выкл" },
    { keys = { "v" }, music = true, cap = "v", en = "spectrum analyser on, off", ru = "анализатор спектра вкл, выкл" },
    { keys = { "M" }, cap = "M", en = "just the cover, and back", ru = "только обложка, и обратно" },
    { keys = { "ENTER" }, idle = true, cap = "ENTER", en = "on the empty window: play the library", ru = "на пустом окне: играть фонотеку" },
  } },
}
if NEURAL then
    SHEET[#SHEET + 1] = { en = "NEURAL NETWORKS", ru = "НЕЙРОСЕТИ", rows = {
      { keys = { "r" }, cap = "r", en = "RIFE: smooth motion for films", ru = "RIFE: плавность для кино" },
      { keys = { "u" }, cap = "u", en = "anime upscale 2x", ru = "апскейл аниме 2x" },
      { keys = { "e" }, cap = "e", en = "Envy: upscale + smooth motion", ru = "Envy: апскейл и плавность" },
      { keys = { "8" }, cap = "8", en = "8K upscale", ru = "8K-апскейл" },
      { keys = { "L" }, cap = "L", en = "live-action upscale", ru = "апскейл живого кино" },
    } }
end

-- ---------- drawing ----------
local ov = mp.create_osd_overlay("ass-events")
ov.z = 40
local sheet_open, card_on = false, false

local function bgr(hex)
    local r, g, b = hex:match("#(%x%x)(%x%x)(%x%x)")
    return b .. g .. r
end
local function fill(hex, alpha) return ("\\1c&H%s&\\1a&H%02X&"):format(bgr(hex), alpha or 0) end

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

local function text(a, x, y, an, font, weight, size, hex, str, alpha)
    a:new_event()
    a:append(("{\\an%d\\pos(%.1f,%.1f)\\fn%s\\b%d\\fs%.1f\\bord0\\shad0%s}%s"):format(an, x, y, font, weight, size, fill(hex, alpha),
        (str:gsub("\\", "\\\226\129\160"):gsub("{", "\\{"))))
end

local function char_count(s) return #s:gsub("[\128-\191]", "") end

local function osd_size()
    local d = mp.get_property_native("osd-dimensions")
    local W = (d and d.w and d.w > 0) and d.w or 1920
    local H = (d and d.h and d.h > 0) and d.h or 1080
    return W, H
end

-- a key cap: a small raised plate with the key printed on it; returns its width
local function keycap(a, x, y, u, str)
    local w = math.max(34, char_count(str) * 11 + 22) * u
    rrect(a, x, y - 14 * u, x + w, y + 14 * u, 6 * u, P.chrome, 0x10)
    rrect(a, x + 2 * u, y - 12 * u, x + w - 2 * u, y + 9 * u, 5 * u, P.white, 0x50)
    text(a, x + w / 2, y - 1 * u, 5, F_HEAD, 400, 14 * u, P.ink, str, 0x10)
    return w
end

local function plate(a, x0, y0, x1, y1, u, title, hint)
    rrect(a, x0 + 4 * u, y0 + 10 * u, x1 + 4 * u, y1 + 12 * u, 22 * u, P.ink, 0x60, ("\\blur%.1f"):format(14 * u))
    rrect(a, x0, y0, x1, y1, 20 * u, P.plate, 0x12)
    rframe(a, x0, y0, x1, y1, 20 * u, P.chrome, 0x90, math.max(1, 1.5 * u))
    for _, c in ipairs({ { x0 + 22 * u, y0 + 22 * u }, { x1 - 22 * u, y0 + 22 * u }, { x0 + 22 * u, y1 - 22 * u }, { x1 - 22 * u, y1 - 22 * u } }) do
        rrect(a, c[1] - 6 * u, c[2] - 6 * u, c[1] + 6 * u, c[2] + 6 * u, 6 * u, P.steel, 0x30)       -- the four screws of the plate
        rrect(a, c[1] - 5 * u, c[2] - 1 * u, c[1] + 5 * u, c[2] + 1 * u, 1 * u, P.ink, 0x40)
    end
    text(a, x0 + 48 * u, y0 + 44 * u, 4, F_HEAD, 400, 22 * u, P.white, title, 0x08)
    if hint then text(a, x1 - 48 * u, y0 + 46 * u, 6, F_TEXT, 400, 17 * u, P.white, hint, 0x70) end
    rrect(a, x0 + 40 * u, y0 + 72 * u, x1 - 40 * u, y0 + 72 * u + math.max(1, 1.5 * u), 0, P.white, 0xB0)
end

local function draw_sheet(a, W, H)
    local u = math.min(W / 1920, H / 1080)
    local cols = #SHEET
    local cw = (cols >= 4) and 440 or 560
    local pw = cols * cw + 96
    local rows = 0
    for _, sec in ipairs(SHEET) do rows = math.max(rows, #sec.rows) end
    local ph = 72 + 60 + rows * 44 + 44
    local x0, y0 = (W - pw * u) / 2, (H - ph * u) / 2
    rrect(a, 0, 0, W, H, 0, P.ink, 0x70)                                           -- dim what is behind
    plate(a, x0, y0, x0 + pw * u, y0 + ph * u, u, RU and "ЭНВИ-001   ·   КЛАВИШИ" or "ENVY-001   ·   KEYS",
        RU and "F2 или Esc: закрыть" or "F2 or Esc to close")
    for c, sec in ipairs(SHEET) do
        local cx = x0 + (48 + (c - 1) * cw) * u
        text(a, cx, y0 + 104 * u, 4, F_HEAD, 400, 15 * u, P.gold, RU and sec.ru or sec.en, 0x10)
        for r, row in ipairs(sec.rows) do
            local y = y0 + (104 + r * 44) * u
            local w = keycap(a, cx, y, u, row.cap)
            a:new_event()
            a:append(("{\\an4\\pos(%.1f,%.1f)\\fn%s\\b0\\fs%.1f\\bord0\\shad0%s\\clip(%d,%d,%d,%d)}%s"):format(
                cx + w + 14 * u, y, F_TEXT, 19 * u, fill(P.white, 0x10),
                math.floor(cx), math.floor(y - 22 * u), math.floor(cx + (cw - 24) * u), math.ceil(y + 22 * u),
                RU and row.ru or row.en))
        end
    end
end

local CARD = {
    { cap = RU and "мышь" or "mouse", en = "drop a film, a song or a folder here", ru = "перетащи сюда фильм, песню или папку" },
    { cap = "o", en = "open a file", ru = "открыть файл" },
    { cap = "ENTER", en = "play the music library, shuffled", ru = "играть фонотеку вперемешку" },
    { cap = "m", en = "the menu", ru = "меню" },
    { cap = "F2", en = "all keys", ru = "все клавиши" },
}

local function draw_card(a, W, H)
    local u = math.min(W / 1920, H / 1080)
    local pw, ph = 760, 72 + 40 + #CARD * 52 + 36
    local x0, y0 = (W - pw * u) / 2, (H - ph * u) / 2
    plate(a, x0, y0, x0 + pw * u, y0 + ph * u, u, "FREE ENVY", RU and "проигрыватель" or "player")
    for r, row in ipairs(CARD) do
        local y = y0 + (72 + 14 + r * 52 - 18) * u
        local w = keycap(a, x0 + 48 * u, y, u, row.cap)
        text(a, x0 + 48 * u + math.max(w, 96 * u) + 18 * u, y, 4, F_TEXT, 400, 22 * u, P.white, RU and row.ru or row.en, 0x08)
    end
end

local function redraw()
    if not sheet_open and not card_on then
        ov:remove()
        return
    end
    local W, H = osd_size()
    local a = assdraw.ass_new()
    if sheet_open then draw_sheet(a, W, H) else draw_card(a, W, H) end
    ov.res_x, ov.res_y, ov.data = W, H, a.text
    ov:update()
end

local function export()
    local keys = {}
    for _, sec in ipairs(SHEET) do
        for _, row in ipairs(sec.rows) do
            for _, k in ipairs(row.keys or {}) do
                keys[#keys + 1] = { key = k, music = row.music or false, idle = row.idle or false }
            end
        end
    end
    mp.set_property_native("user-data/help", { open = sheet_open, card = card_on, keys = keys, lang = RU and "ru" or "en",
                                               neural = NEURAL })
end

-- ---------- the key sheet ----------
local function sheet_toggle()
    sheet_open = not sheet_open
    if sheet_open then
        mp.add_forced_key_binding("ESC", "help-esc", sheet_toggle)
        mp.add_forced_key_binding("MBTN_LEFT", "help-click", sheet_toggle)
    else
        mp.remove_key_binding("help-esc")
        mp.remove_key_binding("help-click")
    end
    redraw()
    export()
end
mp.add_key_binding("F2", "help-toggle", sheet_toggle)

-- ---------- open file ----------
local opening = false
local function open_file()
    if opening then return end
    local fake = os.getenv("FE_OPEN_FAKE")            -- the acceptance test answers the dialog through this
    local function load(list)
        local first = true
        for path in (list or ""):gmatch("[^\r\n]+") do
            if path ~= "" then
                mp.commandv("loadfile", path, first and "replace" or "append")
                first = false
            end
        end
    end
    if fake and fake ~= "" then load(fake); return end
    opening = true
    -- the dialog is owned by a top-most helper window, or it opens behind a full-screen player
    local ps = "Add-Type -AssemblyName System.Windows.Forms; "
        .. "$f = New-Object System.Windows.Forms.Form; $f.TopMost = $true; $f.ShowInTaskbar = $false; $f.Opacity = 0; "
        .. "$d = New-Object System.Windows.Forms.OpenFileDialog; $d.Multiselect = $true; $d.Title = 'Free Envy'; "
        .. "if ($d.ShowDialog($f) -eq 'OK') { [Console]::OutputEncoding = [Text.Encoding]::UTF8; $d.FileNames }"
    mp.command_native_async({ name = "subprocess", playback_only = false, capture_stdout = true, capture_stderr = true,
                              args = { "powershell", "-NoProfile", "-STA", "-Command", ps } },
        function(ok, res)
            opening = false
            if ok and res and res.status == 0 then load(res.stdout) end
        end)
end
mp.add_key_binding("o", "fe-open", open_file)
mp.register_script_message("fe-open-file", open_file)

-- ---------- the start card on an empty window ----------
local function idle_changed(_, idle)
    local show = (idle == true) and o.start_card
    if show == card_on then return end
    card_on = show
    if card_on then
        mp.add_forced_key_binding("ENTER", "help-play-library", function() mp.commandv("script-message", "music-play-library") end)
    else
        mp.remove_key_binding("help-play-library")
    end
    redraw()
    export()
end
mp.observe_property("idle-active", "bool", idle_changed)
mp.observe_property("osd-dimensions", "native", function() redraw() end)

-- ---------- languages of audio and subtitles ----------
-- only when the config left them empty: a line in mpv.conf always wins
if RU then
    for _, name in ipairs({ "alang", "slang" }) do
        local cur = mp.get_property_native(name)
        if type(cur) ~= "table" or #cur == 0 then mp.set_property(name, "ru,rus,en,eng") end
    end
end

export()
mp.register_event("shutdown", function() ov:remove() end)
