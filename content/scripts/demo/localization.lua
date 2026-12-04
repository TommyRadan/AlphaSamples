-- The localisation demo (projects/localization): labels whose text comes
-- from the string tables under localization/ by key, switching between
-- English, German, Japanese and Arabic every few seconds or on Space. The
-- labels are set in Noto Sans, which falls back to Noto Sans JP and Noto
-- Sans Arabic for the scripts it lacks (fonts/, subsets of the demo's
-- text); Arabic is shaped and read right to left, with the Latin name and
-- the number inside it left to right. The last line mixes all four scripts
-- in one label.
local localization_demo = {
    properties = {
        font = "fonts/NotoSans-Regular-subset.ttf",
        interval = 2.5, -- seconds each locale shows
    },
}

local locales = { "en", "de", "ja", "ar" }

-- The labels, top to bottom: the key each shows (nil for fixed text), its size and its offset from the top.
local lines = {
    { name = "title", key = "localization.title", size = 48, y = 60 },
    { name = "greeting", key = "localization.greeting", size = 32, y = 150 },
    { name = "version", key = "localization.version", size = 24, y = 210 },
    { name = "language", key = "localization.language", size = 24, y = 270 },
    { name = "hint", key = "localization.hint", size = 18, y = 330 },
    { name = "languages", text = "English · Deutsch · 日本語 · العربية", size = 18, y = 390 },
}

function localization_demo:on_start()
    assets.set_fallback_fonts({ "fonts/NotoSansJP-Regular-subset.ttf", "fonts/NotoSansArabic-Regular-subset.ttf" })
    local scene = self.node:scene()
    for _, line in ipairs(lines) do
        local node = scene:create_node(line.name, self.node)
        node:add_label({
            font = self.font,
            font_size = line.size,
            text = line.text,
            text_key = line.key,
            anchor = "top",
            pivot = "top",
            position = vec2(0, line.y),
        })
    end
    -- Each locale once, so the first frame has shaped the text of all four; then the one the settings name
    -- (--locale, localization.locale), English unless it is one of the four.
    local start = localization.locale()
    self.index = 1
    for index, locale in ipairs(locales) do
        localization.set_locale(locale)
        if locale == start then
            self.index = index
        end
    end
    localization.set_locale(locales[self.index])
    self.time = 0
    events.on("key_down", function(event)
        if event.key == "space" and not event["repeat"] then
            self:next_locale()
        end
    end)
    events.on("locale_changed", function(event)
        log.info("localization demo: " .. event.previous .. " -> " .. event.locale)
    end)
end

function localization_demo:next_locale()
    self.index = self.index % #locales + 1
    localization.set_locale(locales[self.index])
    self.time = 0
end

function localization_demo:on_update(dt)
    self.time = self.time + dt
    if self.time >= self.interval then
        self:next_locale()
    end
end

return localization_demo
