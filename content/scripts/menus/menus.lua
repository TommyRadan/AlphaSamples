-- The menus sample's game (projects/menus): the screens a game ships with, as UI documents pushed on the engine's
-- screen stack (ui.push_screen), every one bound to one view model and styled by one stylesheet with a light theme
-- (content/ui/menus/). The main menu opens with an animation; play starts the game, under a HUD (a health bar, a
-- stamina ring, a prompt that follows the device and the spoken lines' subtitles); Escape or the gamepad's start
-- button pauses it at time scale 0 under the pause menu, I or the north button opens the inventory (a grid bound to
-- a collection, sorted by a dropdown, its items dropped after a confirm dialog), and settings changes the bus
-- volumes, the level of detail, the theme, the controls (rebound through the next input) and the language, the
-- Arabic screens laid out right to left. Apply keeps the settings for the next start (audio.save_settings,
-- settings.save, input.save_bindings); back puts them back as they were. The director script
-- (content/scripts/menus/director.lua) drives all of it by key, pointer and gamepad and checks each step.
local menus = {
    properties = {
        light = false, -- the light theme in place of the dark one
    },
}

local THEME = "ui/menus/menus_light.uistyle"
local LOCALES = { "en", "de", "ja", "ar" }
local RIGHT_TO_LEFT = { ar = true }
-- Each screen's root, which takes the class rtl while the locale reads right to left.
local ROOTS = {
    main_menu = "main",
    settings = "settings_card",
    pause = "pause_card",
    hud = "hud_top",
    inventory = "inventory_card",
}
local ITEMS = {
    { id = "sword", name = "menus.sword", tip = "menus.sword_tip", weight = 3.5 },
    { id = "shield", name = "menus.shield", tip = "menus.shield_tip", weight = 6.0 },
    { id = "potion", name = "menus.potion", tip = "menus.potion_tip", weight = 0.5 },
    { id = "map", name = "menus.map", tip = "menus.map_tip", weight = 0.2 },
    { id = "key", name = "menus.key", tip = "menus.key_tip", weight = 0.1 },
    { id = "bow", name = "menus.bow", tip = "menus.bow_tip", weight = 1.5 },
}

local function copy_items(items)
    local out = {}
    for index, item in ipairs(items) do
        out[index] = { id = item.id, name = item.name, tip = item.tip, weight = item.weight }
    end
    return out
end

function menus:on_start()
    render.set_environment(render.create_sky())
    assets.set_fallback_fonts({ "fonts/NotoSansJP-Regular-subset.ttf", "fonts/NotoSansArabic-Regular-subset.ttf" })
    input.bind_action("menus_pause", { "key:escape", "gamepad_button:start" })
    input.bind_action("menus_inventory", { "key:i", "gamepad_button:north" })
    input.bind_action("menus_jump", { "key:space", "gamepad_button:south" })
    input.bind_action("menus_interact", { "key:e", "gamepad_button:west" })
    self.model = ui.view_model({
        audio = { music = audio.bus("music").volume, effects = audio.bus("effects").volume },
        graphics = { detail = settings.get("graphics.lod_error_pixels"), light = self.light },
        hud = { health = 0.8, stamina = 0.6, subtitle = "" },
        inventory = { items = copy_items(ITEMS), details = "" },
    })
    self.screens = {}
    self.held = {}
    self.subscriptions = {
        events.on("locale_changed", function()
            self:apply_locale()
        end),
        events.on("dialogue_line_started", function(event)
            self.model.hud.subtitle = event.speaker .. ": " .. event.text
        end),
        events.on("dialogue_line_finished", function()
            self.model.hud.subtitle = ""
        end),
    }
    self:open_main()
end

-- The screen stack -------------------------------------------------------------------------------------------------

function menus:push(name, modal)
    local document = ui.push_screen("ui/menus/" .. name .. ".ui.json", { modal = modal ~= false })
    document:set_view_model(self.model)
    document:set_theme(self.model.graphics.light and THEME or nil)
    local entry = { name = name, document = document }
    self.screens[#self.screens + 1] = entry
    self:apply_direction(entry)
    return document
end

function menus:pop()
    ui.pop_screen()
    self.screens[#self.screens] = nil
end

--- The name of the top screen, or nil.
function menus:top()
    local entry = self.screens[#self.screens]
    return entry and entry.name
end

--- The document of the screen named name, or nil when it is not up.
function menus:screen(name)
    for _, entry in ipairs(self.screens) do
        if entry.name == name then
            return entry.document
        end
    end
    return nil
end

function menus:apply_direction(entry)
    local root = entry.document:widget(ROOTS[entry.name])
    if root == nil then
        return
    end
    if RIGHT_TO_LEFT[localization.locale()] then
        root:add_class("rtl")
    else
        root:remove_class("rtl")
    end
end

function menus:apply_locale()
    for _, entry in ipairs(self.screens) do
        self:apply_direction(entry)
    end
    self:update_prompts()
end

function menus:set_light(light)
    for _, entry in ipairs(self.screens) do
        entry.document:set_theme(light and THEME or nil)
    end
end

-- A cancel (Escape, the east button) from the focused widget that no open dropdown or dialog takes backs out of
-- the screen; an open dialog closes.
function menus:on_cancel(document, root, back, dropdowns, dialogs)
    document:widget(root):on("cancel", function(event)
        for _, name in ipairs(dropdowns or {}) do
            if document:widget(name).is_open then
                return
            end
        end
        event:prevent_default()
        for _, name in ipairs(dialogs or {}) do
            if document:widget(name).is_open then
                document:widget(name):close()
                return
            end
        end
        back()
    end)
end

-- The main menu ----------------------------------------------------------------------------------------------------

function menus:open_main()
    local document = self:push("main_menu")
    self.opened = false
    document:play("open", {
        on_event = function(name)
            if name == "opened" then
                self.opened = true
            end
        end,
    })
    document:widget("play"):on("click", function()
        self:start_game()
    end)
    document:widget("settings"):on("click", function()
        self:open_settings()
    end)
    document:widget("quit"):on("click", function()
        document:widget("quit_dialog"):open()
        self:focus_later(document, "quit_no")
    end)
    document:widget("quit_no"):on("click", function()
        document:widget("quit_dialog"):close()
        document:widget("quit"):focus()
    end)
    document:widget("quit_yes"):on("click", function()
        engine.quit()
    end)
    self:on_cancel(document, "main", function() end, {}, { "quit_dialog" })
end

function menus:start_game()
    self:pop()
    self:push("hud", false)
    self.playing = true
    self:update_prompts()
    dialogue.say("traveller_greet")
end

function menus:back_to_main()
    while #self.screens > 0 do
        self:pop()
    end
    time.scale = 1
    self.playing = false
    self.model.hud.subtitle = ""
    self:open_main()
end

-- Settings ---------------------------------------------------------------------------------------------------------

function menus:open_settings()
    local document = self:push("settings")
    -- What back puts back.
    self.before = {
        music = self.model.audio.music,
        effects = self.model.audio.effects,
        detail = self.model.graphics.detail,
        light = self.model.graphics.light,
        locale = localization.locale(),
    }
    -- A tab's button and a dropdown option show their page's or option's text: given as text keys, they follow the
    -- locale.
    for index, key in ipairs({ "audio", "graphics", "controls", "language" }) do
        document:widget("tabs/tab_" .. (index - 1) .. "/text").text_key = "menus." .. key
    end
    for index, locale in ipairs(LOCALES) do
        if locale == localization.locale() then
            document:widget("language").value = index - 1
        end
    end
    document:widget("music"):on("value_changed", function(value)
        audio.bus("music").volume = value
    end)
    document:widget("effects"):on("value_changed", function(value)
        audio.bus("effects").volume = value
    end)
    document:widget("detail"):on("value_changed", function(value)
        settings.set("graphics.lod_error_pixels", value)
    end)
    document:widget("light"):on("value_changed", function(value)
        self:set_light(value == 1)
    end)
    document:widget("language"):on("value_changed", function(value)
        localization.set_locale(LOCALES[value + 1])
    end)
    for _, action in ipairs({ "jump", "interact" }) do
        document:widget("rebind_" .. action):on("click", function()
            input.player(0):listen("menus_" .. action, false)
            self.listening = action
            self:update_prompts()
        end)
    end
    document:widget("apply"):on("click", function()
        self:apply_settings()
    end)
    document:widget("back"):on("click", function()
        self:revert_settings()
    end)
    self:on_cancel(document, "settings_card", function()
        self:revert_settings()
    end, { "language" })
    document:widget("music"):focus()
    self:update_prompts()
end

function menus:apply_settings()
    audio.save_settings()
    settings.set("localization.locale", localization.locale())
    settings.save("graphics")
    settings.save("localization")
    input.save_bindings()
    self:close_settings()
end

function menus:revert_settings()
    local before = self.before
    self.model.audio.music = before.music
    self.model.audio.effects = before.effects
    audio.bus("music").volume = before.music
    audio.bus("effects").volume = before.effects
    self.model.graphics.detail = before.detail
    settings.set("graphics.lod_error_pixels", before.detail)
    self.model.graphics.light = before.light
    self:set_light(before.light)
    input.player(0):cancel_listen()
    input.player(0):reset_bindings()
    if localization.locale() ~= before.locale then
        localization.set_locale(before.locale)
    end
    self:close_settings()
end

function menus:close_settings()
    self.listening = nil
    self:pop()
    local top = self.screens[#self.screens]
    if top ~= nil then
        top.document:widget(top.name == "pause" and "pause_settings" or "settings"):focus()
    end
end

-- Pause ------------------------------------------------------------------------------------------------------------

function menus:open_pause()
    local document = self:push("pause")
    time.scale = 0
    document:widget("resume"):focus()
    document:widget("resume"):on("click", function()
        self:resume()
    end)
    document:widget("pause_settings"):on("click", function()
        self:open_settings()
    end)
    document:widget("main_menu"):on("click", function()
        self:back_to_main()
    end)
    self:on_cancel(document, "pause_card", function()
        self:resume()
    end)
end

function menus:resume()
    self:pop()
    time.scale = 1
end

-- Inventory --------------------------------------------------------------------------------------------------------

function menus:open_inventory()
    local document = self:push("inventory")
    self.selected = nil
    self.model.inventory.details = ""
    local function row_of(event)
        return event.target:match("^grid/([^/]+)")
    end
    document:widget("grid"):on("submit", function(event)
        self:select_item(row_of(event))
    end)
    document:widget("grid"):on("pointer_up", function(event)
        self:select_item(row_of(event))
    end)
    for index, key in ipairs({ "by_name", "by_weight" }) do
        document:widget("sort/option_" .. (index - 1) .. "/text").text_key = "menus." .. key
    end
    document:widget("sort"):on("value_changed", function(value)
        self:sort_items(value == 1 and "weight" or "name")
    end)
    document:widget("drop"):on("click", function()
        if self.selected ~= nil then
            document:widget("drop_dialog"):open()
            self:focus_later(document, "drop_no")
        end
    end)
    document:widget("drop_yes"):on("click", function()
        document:widget("drop_dialog"):close()
        self:drop_selected()
        document:widget("drop"):focus()
    end)
    document:widget("drop_no"):on("click", function()
        document:widget("drop_dialog"):close()
        document:widget("drop"):focus()
    end)
    document:widget("inventory_back"):on("click", function()
        self:pop()
    end)
    self:on_cancel(document, "inventory_card", function()
        self:pop()
    end, { "sort" }, { "drop_dialog" })
    document:widget("sort"):focus()
end

function menus:items()
    local out = {}
    local items = self.model.inventory.items
    for index = 1, #items do
        local item = items[index]
        out[index] = { id = item.id, name = item.name, tip = item.tip, weight = item.weight }
    end
    return out
end

function menus:select_item(id)
    local document = self:screen("inventory")
    if id == nil or document == nil then
        return
    end
    if self.selected ~= nil and document:widget("grid/" .. self.selected) ~= nil then
        document:widget("grid/" .. self.selected):set_state("selected", false)
    end
    self.selected = id
    document:widget("grid/" .. id):set_state("selected", true)
    for _, item in ipairs(self:items()) do
        if item.id == id then
            self.model.inventory.details = item.tip
        end
    end
end

function menus:sort_items(by)
    local items = self:items()
    table.sort(items, function(a, b)
        if by == "weight" then
            return a.weight < b.weight
        end
        return localization.text(a.name) < localization.text(b.name)
    end)
    self.model.inventory.items = items
end

function menus:drop_selected()
    local kept = {}
    for _, item in ipairs(self:items()) do
        if item.id ~= self.selected then
            kept[#kept + 1] = item
        end
    end
    self.model.inventory.items = kept
    self.model.inventory.details = ""
    self.selected = nil
end

-- A widget that shows from the next layout on (a dialog's button) takes the focus then.
function menus:focus_later(document, name)
    self.pending_focus = { document = document, name = name, frames = 0 }
end

function menus:apply_pending_focus()
    local pending = self.pending_focus
    if pending == nil then
        return
    end
    local widget = pending.document:widget(pending.name)
    pending.frames = pending.frames + 1
    if widget ~= nil and pcall(widget.focus, widget) then
        self.pending_focus = nil
    elseif pending.frames > 10 then
        log.warn("menus: " .. pending.name .. " did not take the focus")
        self.pending_focus = nil
    end
end

-- Prompts and gameplay ---------------------------------------------------------------------------------------------

-- A prompt names the control of the device used last ("key_e", "xbox_west"); it follows a change of device and a
-- rebind.
function menus:update_prompts()
    local hud = self:screen("hud")
    if hud ~= nil then
        local prompt = ""
        if self:top() == "hud" then
            prompt = input.prompt("menus_interact") .. "   " .. localization.text("menus.open_chest")
        end
        if hud:widget("prompt").text ~= prompt then
            hud:widget("prompt").text = prompt
        end
    end
    -- The sort dropdown shows its option's text, by key so that it follows the locale.
    local inventory = self:screen("inventory")
    if inventory ~= nil then
        local key = inventory:widget("sort").value == 1 and "menus.by_weight" or "menus.by_name"
        local shown = inventory:widget("sort/text")
        if shown.text_key ~= key then
            shown.text_key = key
        end
    end
    local options = self:screen("settings")
    if options ~= nil then
        for _, action in ipairs({ "jump", "interact" }) do
            local text = self.listening == action and localization.text("menus.rebind") or input.prompt("menus_" .. action)
            local label = options:widget(action .. "_prompt")
            if label.text ~= text then
                label.text = text
            end
        end
    end
end

-- An action pressed since the last update, read where the scripts update: on_update does not run while paused.
function menus:pressed(name)
    local down = input.is_action_down(name)
    local was = self.held[name]
    self.held[name] = down
    return down and not was
end

function menus:on_update(dt)
    self:apply_pending_focus()
    if self.listening ~= nil and not input.player(0):listening() then
        self.listening = nil
    end
    self:update_prompts()
    local pause = self:pressed("menus_pause")
    local inventory = self:pressed("menus_inventory")
    if not self.playing or self:top() ~= "hud" then
        return
    end
    self.model.hud.stamina = 0.5 + 0.5 * math.sin(time.total)
    if pause then
        self:open_pause()
    elseif inventory then
        self:open_inventory()
    end
end

function menus:on_destroy()
    for _, id in ipairs(self.subscriptions or {}) do
        events.off(id)
    end
end

return menus
