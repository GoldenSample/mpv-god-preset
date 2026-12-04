-- Smart mode keys: exclusivity plus an HDR gate for networks trained on SDR.
-- The vapoursynth bridge does not hand the frame's transfer to scripts (checked
-- by dumping the props), so the HDR gate lives here, where mpv knows the gamma
-- before the filter. The keys are exclusive: turning a mode on takes the other
-- one off, they do not stack.
--
-- script-opts/smart-modes.conf:  lang=auto|ru|en

local options = require 'mp.options'
local o = { lang = "auto" }
options.read_options(o, "smart-modes")

local okfe, FE = pcall(dofile, mp.command_native({ "expand-path", "~~/lib/fe_common.lua" }))
if not okfe then FE = nil end
local RU = (FE and FE.lang(o.lang) or ((o.lang == "ru") and "ru" or "en")) == "ru"
local function t(ru, en) return RU and ru or en end

local VPYS = { "rife.vpy", "janai.vpy", "envy.vpy", "janai8k.vpy", "liveaction.vpy" }

local function is_hdr()
    local g = mp.get_property("video-params/gamma", "")
    return g == "pq" or g == "hlg"
end

local function active_vpy()
    local vf = mp.get_property_native("vf", {})
    for _, f in ipairs(vf) do
        if f.name == "vapoursynth" and f.params and f.params.file then
            local file = f.params.file:match("([^/\\]+%.vpy)$")
            if file then return file end
        end
    end
    return nil
end

-- Music: the file has no real picture (album art does not count), there is
-- nothing to hang a network on. Without this check r or e put a filter on one
-- still image.
local function no_video()
    local v = mp.get_property_native("current-tracks/video")
    return v == nil or v.albumart == true
end

-- The light package ships without the neural stack (VapourSynth, TensorRT and
-- the models are several gigabytes). The keys then say so instead of throwing
-- a filter error at the viewer.
local function neural_ready()
    return (not FE) or FE.has_neural()
end

local function graph_exists(target)
    local p = mp.command_native({ "expand-path", "~~/" .. target })
    local f = p and io.open(p, "r")
    if f then f:close(); return true end
    return false
end

local function switch_to(target, label)
    if no_video() then
        mp.msg.info(label .. ": нет видео, пропуск")
        mp.osd_message(label .. t(": у файла нет видео, включать нечего", ": this file has no picture, nothing to turn on"))
        return
    end
    if not neural_ready(target) or not graph_exists(target) then
        mp.msg.info(label .. ": neural stack is not installed, skipped")
        mp.osd_message(label .. t(": в лёгком пакете нейросетей нет. Нужен полный набор (VapourSynth, TensorRT, модели): см. README",
            ": the light package has no neural networks. This needs the full stack (VapourSynth, TensorRT, models): see the README"), 6)
        return
    end
    local current = active_vpy()
    if current == target then
        mp.command("vf remove vapoursynth=~~/" .. target)
        mp.osd_message(label .. t(": выкл", ": off"))
        return
    end
    if current then
        mp.command("vf remove vapoursynth=~~/" .. current)
    end
    mp.command("vf append vapoursynth=~~/" .. target)
    mp.osd_message(label .. t(": вкл", ": on"))
end

-- The gate against pointless interpolation (measured 08-06 on a 4K HDR film).
-- When the panel rate nearly equals the video rate (panel 24.000 against a
-- 23.976 film) the RIFE multiplier comes out as ~1.001: the network runs on
-- EVERY 4K frame for one thousandth of extra frames. Measured: 41 dropped
-- frames in 22 seconds at 3 % GPU render load, so it is the vapoursynth bridge
-- that chokes, not the card. Smoothness gained: none.
-- Same threshold as rife.vpy: MIN_GAIN = 1.15.
local function pointless_interp()
    local dfps = mp.get_property_number("display-fps") or 0
    local cfps = mp.get_property_number("container-fps") or 0
    if dfps <= 0 or cfps <= 0 then return false end
    -- the highest output that makes sense: the panel rate, or half of it
    local target = dfps
    local px = (mp.get_property_number("video-params/w") or 0)
             * (mp.get_property_number("video-params/h") or 0)
    if px > 2560 * 1440 and dfps >= 56 and dfps <= 62 then target = dfps / 2 end
    return (target / cfps) < 1.15
end

mp.add_key_binding("r", "smart-rife", function()
    if pointless_interp() then
        mp.osd_message(t("Уплавнение бессмысленно: панель %.3f Гц почти равна видео %.3f fps. Сеть гоняла бы кадры впустую и роняла их.",
            "Interpolation is pointless: the panel at %.3f Hz nearly equals the video at %.3f fps. The network would only drop frames."):format(
            mp.get_property_number("display-fps") or 0,
            mp.get_property_number("container-fps") or 0), 5)
        return
    end
    switch_to("rife.vpy", t("RIFE-уплавнялка", "RIFE interpolation"))
end)

mp.add_key_binding("u", "smart-upscale", function()
    if is_hdr() then
        mp.osd_message(t("HDR-контент: аниме-сеть обучена на SDR, апскейл пропущен", "HDR content: the anime network is trained on SDR, upscale skipped"))
        return
    end
    switch_to("janai.vpy", t("Апскейл AnimeJaNai", "AnimeJaNai upscale"))
end)

mp.add_key_binding("L", "smart-liveaction", function()
    if is_hdr() then
        mp.osd_message(t("HDR-контент: модель live-action обучена на SDR, апскейл пропущен", "HDR content: the live-action model is trained on SDR, upscale skipped"))
        return
    end
    switch_to("liveaction.vpy", t("Апскейл live-action", "Live-action upscale"))
end)

mp.add_key_binding("e", "smart-envy", function()
    if is_hdr() then
        if pointless_interp() then
            mp.osd_message(t("HDR + уплавнение бессмысленно на этой частоте: включать нечего", "HDR plus interpolation is pointless at this rate: nothing to turn on"), 4)
            return
        end
        mp.osd_message(t("HDR-контент: апскейл пропущен, включаю только RIFE", "HDR content: upscale skipped, RIFE only"))
        switch_to("rife.vpy", t("RIFE-уплавнялка", "RIFE interpolation"))
        return
    end
    switch_to("envy.vpy", t("Режим Envy (апскейл + RIFE)", "Envy mode (upscale + RIFE)"))
end)

mp.add_key_binding("8", "smart-8k", function()
    if is_hdr() then
        mp.osd_message(t("HDR-контент: аниме-сеть обучена на SDR, 8K-апскейл пропущен", "HDR content: the anime network is trained on SDR, 8K upscale skipped"))
        return
    end
    switch_to("janai8k.vpy", t("8K-апскейл (без уплавнялки)", "8K upscale (no interpolation)"))

    -- A 4K source on a 60 Hz panel is 24 frames on 60 Hz = 3:2 judder. The 8K
    -- inference and interpolation together do not fit the budget (measured 17 Hz).
    local w = mp.get_property_number("video-params/w", 0)
    local dfps = mp.get_property_number("display-fps", 0)
    if w > 2560 and dfps > 50 and dfps < 70 and active_vpy() == "janai8k.vpy" then
        mp.osd_message(t("8K-апскейл: для ровной каденции переключи панель в 8K 24 Гц", "8K upscale: for an even cadence switch the panel to 8K 24 Hz"), 5)
    end
end)
