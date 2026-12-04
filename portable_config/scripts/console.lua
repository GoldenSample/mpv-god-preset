-- console.lua — визуальная консоль плеера.
-- Живые метрики, реальный бюджет кадра, самые дорогие проходы рендера,
-- состав цепочки и активные режимы. Вызов: F1 или i.
--
-- ЗАЧЕМ. Когда картинка «тормозит», глазами не понять, где узкое место:
-- декодер, апскейл, шейдер или просто рассинхрон частот. Консоль отвечает
-- цифрами: сколько миллисекунд из отведённых съедает кадр и КАКОЙ проход
-- съедает больше всех.
--
-- ⚠ Ключевая тонкость, ради которой она вообще написана: при
-- video-sync=display-resample с interpolation=yes кадр пересчитывается
-- НА ЧАСТОТЕ ПАНЕЛИ, а не на частоте видео. На 8K это значит, что апскейл
-- 4K->8K крутится, скажем, 60 раз в секунду вместо 24, и бюджет падает
-- с 41.7 мс до 16.7 мс. Строка «считается N раз/с» показывает это явно.
--
-- ⚠ Единицы vo-passes: документация называет микросекунды, но по факту
-- (сумма проходов против реального fps без дропов) это НАНОсекунды.
-- Проверено на 4K HDR: сумма 828000 единиц при 24 fps и нуле дропов, то
-- есть 0.83 мс, а не 828 мс. Делим на 1e6.

local mp = require 'mp'
local assdraw = require 'mp.assdraw'

local visible, timer = false, nil

-- ВИД: измерительный прибор от того же устройства, что музыкальный экран и
-- меню. Алюминиевый корпус с шильдиком и лампой, внутри окно чёрного стекла,
-- цифры светятся как люминесцентный индикатор: зелёный в норме, янтарь на
-- грани, красный при беде. В ASS каналы перевёрнуты: BGR, не RGB.
--  свечение #5CFFE6 · норма #3BF08A · янтарь #FFC94D · красный #FF5A3C
--  тусклый #3F9486 · текст #C8FFEE · стекло #03080A · алюминий #E6E8EA .. #8C9299
local ACCENT = "{\\c&HE6FF5C&}"   -- #5CFFE6, заголовки
local OK     = "{\\c&H8AF03B&}"   -- #3BF08A, «в норме»
local WARN   = "{\\c&H4DC9FF&}"   -- #FFC94D, «на грани»
local ALERT  = "{\\c&H3C5AFF&}"   -- #FF5A3C, «внимание»
local FAINT  = "{\\c&H86943F&}"   -- #3F9486
local R      = "{\\c&HEEFFC8&}"   -- #C8FFEE основной текст
-- прежние имена, чтобы не переписывать всё тело файла
local GREEN, YELLOW, RED, GREY, CYAN = OK, WARN, ALERT, FAINT, ACCENT

local function osd_size()
    local d = mp.get_property_native("osd-dimensions")
    local W = (d and d.w and d.w > 0) and d.w or mp.get_property_number("osd-width", 0)
    local H = (d and d.h and d.h > 0) and d.h or mp.get_property_number("osd-height", 0)
    if not W or W <= 0 then W = 1920 end
    if not H or H <= 0 then H = 1080 end
    return W, H
end

-- ⚠ assdraw МАСШТАБИРУЕТ координаты (×8 по умолчанию). Рисовать только его
-- методами: ручной append команд "m x y l x y" схлопнет фигуру в угол экрана.
local function rrect(a, x, y, w, h, r)
    r = math.min(r, math.floor(w / 2), math.floor(h / 2))
    local x2, y2 = x + w, y + h
    a:move_to(x + r, y); a:line_to(x2 - r, y)
    a:bezier_curve(x2, y, x2, y, x2, y + r)
    a:line_to(x2, y2 - r); a:bezier_curve(x2, y2, x2, y2, x2 - r, y2)
    a:line_to(x + r, y2); a:bezier_curve(x, y2, x, y2, x, y2 - r)
    a:line_to(x, y + r);  a:bezier_curve(x, y, x, y, x + r, y)
end

local function num(p, d) local v = mp.get_property_number(p); return v == nil and d or v end
local function str(p, d) local v = mp.get_property(p); return (v == nil or v == "") and d or v end

local function col(frac)
    return frac < 0.6 and GREEN or (frac < 0.85 and YELLOW or RED)
end

local function bar(frac, w)
    w = w or 16
    local f = math.max(0, math.min(w, math.floor(frac * w + 0.5)))
    return col(frac) .. string.rep("|", f) .. GREY .. string.rep(".", w - f) .. R
end

-- суммарное и самое дорогое время рендера
local function passes()
    local vp = mp.get_property_native("vo-passes")
    if not vp then return nil, {} end
    local total, list = 0, {}
    for _, group in pairs(vp) do
        for _, p in ipairs(group) do
            local ns = p.avg or 0
            total = total + ns
            list[#list+1] = { desc = p.desc or "?", ms = ns / 1e6 }
        end
    end
    table.sort(list, function(a, b) return a.ms > b.ms end)
    return total / 1e6, list
end

local function build()
    local a = assdraw.ass_new()

    -- Корпус прибора: алюминий полосами (градиентов в ASS нет), шильдик с
    -- лампой, окно чёрного стекла. Цифры читаются на любом кадре. Крупнее,
    -- чем раньше: 15 вместо 12, с дивана на 8K мелкое не разобрать.
    local _, oh = osd_size()
    local s   = math.max(0.7, math.min(4, oh / 1080))
    local fs  = math.floor(15 * s + 0.5)
    local m   = math.floor(20 * s + 0.5)     -- отступ корпуса от края
    local pad = math.floor(18 * s + 0.5)     -- поля внутри стекла
    local head = math.floor(46 * s + 0.5)    -- высота шильдика
    local pw, ph = math.floor(720 * s), math.floor(462 * s)
    local function shape(color, alpha, x, y, w, h, r, extra)
        a:new_event()
        a:append(string.format("{\\an7\\pos(0,0)\\bord0\\shad0\\1c&H%s&\\1a&H%s&%s}", color, alpha, extra or ""))
        a:draw_start(); rrect(a, x, y, w, h, r); a:draw_stop()
    end
    shape("1C1003", "70", m + 2 * s, m + 10 * s, pw, ph, math.floor(12 * s), string.format("\\blur%d", math.floor(10 * s)))  -- тень
    local bands = 16
    for k = 0, bands - 1 do                    -- алюминий: от светлого #E6E8EA к #8C9299
        local t = (k + 0.5) / bands
        local c = string.format("%02X%02X%02X", math.floor(0xEA + (0x99 - 0xEA) * t), math.floor(0xE8 + (0x92 - 0xE8) * t),
            math.floor(0xE6 + (0x8C - 0xE6) * t))
        local y0 = m + math.floor(ph * k / bands)
        local y1 = m + math.floor(ph * (k + 1) / bands)
        a:new_event()
        a:append(string.format("{\\an7\\pos(0,0)\\bord0\\shad0\\1c&H%s&\\clip(%d,%d,%d,%d)}", c, m, y0, m + pw, y1))
        a:draw_start(); rrect(a, m, m, pw, ph, math.floor(12 * s)); a:draw_stop()
    end
    a:new_event()                              -- шлифовка: редкие волоски поперёк
    a:append("{\\an7\\pos(0,0)\\bord0\\shad0\\1c&HFFFFFF&\\1a&HD6&}")
    a:draw_start()
    local seed = 4099
    local yy = m + 10 * s
    while yy < m + ph - 10 * s do
        seed = (seed * 1103515245 + 12345) % 2147483648
        local len = pw * (0.2 + (seed % 600) / 1000)
        local xs = m + 8 * s + ((seed / 13) % 1000) / 1000 * math.max(1, pw - 16 * s - len)
        a:move_to(xs, yy); a:line_to(xs + len, yy); a:line_to(xs + len, yy + math.max(1, s)); a:line_to(xs, yy + math.max(1, s))
        yy = yy + (2 + seed % 5) * math.max(1, s)
    end
    a:draw_stop()
    -- шильдик: лампа, название, подсказка
    shape("3C9AFF", "90", m + 14 * s, m + head / 2 - 11 * s, 22 * s, 22 * s, 11 * s, string.format("\\blur%d", math.floor(5 * s)))
    shape("4DC9FF", "00", m + 19 * s, m + head / 2 - 6 * s, 12 * s, 12 * s, 6 * s)
    a:new_event()
    a:append(string.format("{\\an4\\pos(%d,%d)\\fnDays One\\fs%d\\bord0\\shad0\\1c&HFFFFFF&\\1a&H70&}", m + 44 * s, m + head / 2 + s, math.floor(15 * s)))
    a:append("ИЗМЕРИТЕЛЬ КАДРА   ·   ЭНВИ-001")
    a:new_event()
    a:append(string.format("{\\an4\\pos(%d,%d)\\fnDays One\\fs%d\\bord0\\shad0\\1c&H1C1003&\\1a&H10&}", m + 44 * s, m + head / 2, math.floor(15 * s)))
    a:append("ИЗМЕРИТЕЛЬ КАДРА   ·   ЭНВИ-001")
    a:new_event()
    a:append(string.format("{\\an6\\pos(%d,%d)\\fnDays One\\fs%d\\bord0\\shad0\\1c&H1C1003&\\1a&H40&}", m + pw - 16 * s, m + head / 2, math.floor(13 * s)))
    a:append("F1")
    -- окно чёрного стекла с кромкой
    local gx, gy, gw, gh = m + 12 * s, m + head, pw - 24 * s, ph - head - 12 * s
    shape("1C1003", "40", gx - 2 * s, gy - 2 * s, gw + 4 * s, gh + 4 * s, math.floor(9 * s))
    shape("0A0803", "08", gx, gy, gw, gh, math.floor(7 * s))
    shape("FFFFFF", "F6", gx, gy, gw, gh * 0.22, math.floor(7 * s))                      -- блик комнаты на стекле

    a:new_event()
    a:append(string.format("{\\an7\\pos(%d,%d)\\fs%d\\bord0\\shad0\\fnConsolas\\b1}",
        gx + pad, gy + pad, fs))

    local dw, dh   = num("display-width", 0), num("display-height", 0)
    local dfps     = num("display-fps", 0)
    local sw, sh   = num("video-params/w", 0), num("video-params/h", 0)
    local cfps     = num("container-fps", 0)
    local gamma    = str("video-params/gamma", "")
    local hdr      = (gamma == "pq" or gamma == "hlg") and (CYAN .. "HDR " .. gamma:upper() .. R) or "SDR"
    local interp   = mp.get_property_bool("interpolation", false)
    local vsync    = str("video-sync", "?")

    a:append(CYAN .. "ПАНЕЛЬ И ИСТОЧНИК" .. R .. "\\N")
    a:append(string.format("панель    %dx%d @ %.3f Гц\\N", dw, dh, dfps))
    a:append(string.format("исходник  %dx%d @ %.3f  %s %s  %s\\N",
        sw, sh, cfps, str("video-format", "?"):upper(),
        str("video-params/pixelformat", "?"), hdr))
    a:append(string.format("декодер   %s\\N", str("hwdec-current", "нет")))

    -- ---------- бюджет: главное ----------
    local rt, top = passes()
    local render_hz = (interp and vsync:find("display") and dfps > 0) and dfps or cfps
    if render_hz <= 0 then render_hz = dfps > 0 and dfps or 24 end
    local budget = 1000 / render_hz

    a:append("\\N" .. CYAN .. "БЮДЖЕТ КАДРА" .. R .. "\\N")
    if rt then
        local frac = rt / budget
        a:append(string.format("рендер    %s%.2f мс%s из %.1f  %s %d%%\\N",
            col(frac), rt, R, budget, bar(frac), math.floor(frac * 100 + 0.5)))
    else
        a:append(GREY .. "рендер    нет данных (нужен vo=gpu-next)\\N" .. R)
    end
    if interp and render_hz > cfps + 1 then
        a:append(string.format("%sсчитается %.0f раз/с вместо %.0f (интерполяция)%s\\N",
            YELLOW, render_hz, cfps, R))
    else
        a:append(string.format("%sсчитается %.0f раз/с (по частоте видео)%s\\N", GREY, render_hz, R))
    end

    if rt and #top > 0 then
        a:append(GREY .. "самое дорогое:" .. R .. "\\N")
        for i = 1, math.min(3, #top) do
            if top[i].ms > 0.01 then
                a:append(string.format("  %s%5.2f мс%s  %s\\N",
                    col(top[i].ms / budget), top[i].ms, R, top[i].desc:sub(1, 40)))
            end
        end
    end

    -- ---------- поток ----------
    local drop    = num("frame-drop-count", 0)
    local ddrop   = num("decoder-frame-drop-count", 0)
    local delayed = num("vo-delayed-frame-count", 0)

    a:append("\\N" .. CYAN .. "ПОТОК" .. R .. "\\N")
    a:append(string.format("fps %.2f · %.1f Мбит/с · рассинхр %.3f с\\N",
        num("estimated-vf-fps", 0), num("video-bitrate", 0) / 1e6, num("avsync", 0)))
    a:append(string.format("дропы %s%d%s VO · %s%d%s декодер · задержки %s%d%s\\N",
        drop > 0 and RED or GREEN, drop, R,
        ddrop > 0 and RED or GREEN, ddrop, R,
        delayed > 60 and YELLOW or GREY, delayed, R))

    -- ---------- цепочка ----------
    a:append("\\N" .. CYAN .. "ЦЕПОЧКА" .. R .. "\\N")
    local line = {}
    for _, k in ipairs({ "scale", "cscale", "dscale", "tscale" }) do
        local v = str(k, "?")
        line[#line+1] = string.format("%s%s %s%s", GREY, k, v:find("ewa") and YELLOW or R, v)
    end
    a:append(table.concat(line, GREY .. " · " .. R) .. R .. "\\N")

    local deband = mp.get_property_bool("deband", false)
    local shaders = mp.get_property_native("glsl-shaders") or {}
    local sh, nls = {}, false
    for _, s in ipairs(shaders) do
        sh[#sh+1] = s:match("([^/\\]+)%.glsl$") or s
        if s:find("nls%-") then nls = true end
    end
    local vf, vfn = mp.get_property_native("vf") or {}, {}
    for _, f in ipairs(vf) do vfn[#vfn+1] = f.label or f.name end

    a:append(string.format("дебанд %s · интерп. %s · шейдеры %s · фильтры %s\\N",
        deband and (GREEN .. "вкл" .. R) or (GREY .. "выкл" .. R),
        interp and (YELLOW .. "вкл " .. str("tscale", "") .. R) or (GREY .. "выкл" .. R),
        #sh > 0 and (GREEN .. table.concat(sh, ",") .. R) or (GREY .. "нет" .. R),
        #vfn > 0 and (GREEN .. table.concat(vfn, ",") .. R) or (GREY .. "нет" .. R)))

    -- ---------- режимы ----------
    local tp = mp.get_property("target-peak")
    local anti = tp and tp ~= "auto"
    a:append("\\N" .. CYAN .. "РЕЖИМЫ" .. R .. "  "
        .. (nls and GREEN or GREY) .. "NLS" .. R .. "  "
        .. (anti and GREEN or GREY) .. "антиблум" .. R
        .. (anti and string.format(" (пик %s, контраст %s)", tp, str("target-contrast", "auto")) or "")
        .. "\\N")
    a:append(GREY .. "n NLS · A антиблум · S в SDR · 1-5 дебанд · r/u/e/8 нейро" .. R)

    return a.text
end

local function render()
    if not visible then return end
    local W, H = osd_size()
    mp.set_osd_ass(W, H, build())
end

local function toggle()
    visible = not visible
    if visible then
        render()
        timer = mp.add_periodic_timer(0.3, render)
    else
        if timer then timer:kill(); timer = nil end
        mp.set_osd_ass(0, 0, "")
    end
end

mp.add_key_binding(nil, "console-toggle", toggle)
mp.register_event("shutdown", function() mp.set_osd_ass(0, 0, "") end)
