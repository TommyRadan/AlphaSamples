-- The accessibility demo (projects/accessibility): a settings menu whose
-- every widget a screen reader would read (ui/accessibility.ui.json). The
-- script reads the engine's accessibility tree (ui.accessibility_tree())
-- and checks, frame by frame, that each widget is there with its role, its
-- name and its value, that a decorative panel is not, that the focus walks
-- the controls in the tree's focus order as the navigation moves it, and
-- that the tree follows a toggle clicked, a widget disabled and a dropdown
-- opened. A failed check is an error, which fails a smoke run with
-- --fail-on-error. A change of the subtitles setting is announced to the
-- screen reader (accessibility.announce), as the focus's moves are by the
-- engine; a run with --accessibility-log writes what a reader was told.
local demo = {
    properties = {
        layout = "ui/accessibility.ui.json",
        font = "engine:/fonts/DejaVuSans-ascii.ttf",
    },
}

local function fail(message)
    log.error("accessibility demo: " .. message)
end

local function expect(tree, widget, role, name)
    local node = tree.by_widget[widget]
    if node == nil then
        fail("the tree has no node of '" .. widget .. "'")
        return nil
    end
    if node.role ~= role or node.name ~= name then
        fail(string.format("'%s' reads as %s '%s', not %s '%s'", widget, node.role, node.name, role, name))
    end
    return node
end

function demo:on_start()
    self.ui = self.node:load_ui(self.layout, { font = self.font })
    -- A setting changed is said out loud, not only shown.
    self.ui:widget("subtitles"):on("value_changed", function(value)
        local said = value >= 0.5 and "Subtitles on" or "Subtitles off"
        accessibility.announce(said)
        log.info("accessibility demo: announced '" .. said .. "'")
    end)
    self.stage = "read"
    self.step = 0
end

function demo:on_update()
    local tree = ui.accessibility_tree()
    if self.stage == "read" then
        -- Every widget that means something, by its role, name and value; the decorative panel left out.
        expect(tree, "title", "text", "Settings")
        local play = expect(tree, "play", "button", "Play")
        if play ~= nil and play.description ~= "Start a new game" then
            fail("the play button's description is '" .. play.description .. "'")
        end
        expect(tree, "subtitles", "checkbox", "Subtitles")
        local volume = expect(tree, "volume", "slider", "Volume")
        if volume ~= nil and (volume.number ~= 7 or volume.min ~= 0 or volume.max ~= 10 or volume.step ~= 1) then
            fail("the volume reads " .. tostring(volume.number) .. ", not 7 from 0 to 10 in steps of 1")
        end
        local quality = expect(tree, "quality", "combo_box", "Quality")
        if quality ~= nil and quality.value ~= "Medium" then
            fail("the quality reads '" .. quality.value .. "'")
        end
        expect(tree, "player", "text_field", "Name")
        expect(tree, "loading", "progress_bar", "Loading")
        if tree.by_widget.ornament ~= nil then
            fail("the decorative panel is in the tree")
        end
        if #tree.focus_order ~= 5 then
            fail("the focus order holds " .. #tree.focus_order .. " controls, not 5")
        end
        self.order = tree.focus_order
        log.info(string.format("accessibility demo: %d nodes, %d of them in the focus order", #tree.nodes,
            #tree.focus_order))
        self.stage = "walk"
        ui.navigate("next")
    elseif self.stage == "walk" then
        -- The navigation walks the controls in the tree's focus order, the tree following the focus.
        self.step = self.step + 1
        local expected = self.order[self.step]
        if tree.focused ~= expected then
            local at = tree.by_id[tree.focused]
            fail(string.format("step %d focused '%s', not the tree's next control '%s'", self.step,
                at and at.widget or "nothing", tree.by_id[expected].widget))
        elseif not tree.by_id[expected].focused then
            fail("the focused node does not say it is focused")
        end
        if self.step < #self.order then
            ui.navigate("next")
        else
            log.info("accessibility demo: the focus walked the " .. #self.order .. " controls in the tree's order")
            ui.cancel()
            self.revision = tree.revision
            self.ui:widget("subtitles"):click()
            self.ui:widget("play").disabled = true
            self.ui:widget("quality"):open()
            self.stage = "changes"
        end
    elseif self.stage == "changes" then
        -- A toggle clicked reads checked, a disabled button leaves the focus order, an open dropdown lists its
        -- options, the one shown selected, and the tree's revision moves.
        if not tree.by_widget.subtitles.checked then
            fail("the subtitles toggle does not read checked once clicked")
        end
        if not tree.by_widget.play.disabled then
            fail("the play button does not read disabled")
        end
        for _, id in ipairs(tree.focus_order) do
            if id == tree.by_widget.play.id then
                fail("the disabled play button is still in the focus order")
            end
        end
        local quality = tree.by_widget.quality
        if not quality.expanded or #quality.children ~= 3 then
            fail("the open dropdown reads " .. (quality.expanded and "expanded" or "closed") .. " with " ..
                #quality.children .. " options")
        else
            local shown = tree.by_id[quality.children[2]]
            if shown.role ~= "option" or shown.name ~= "Medium" or not shown.selected then
                fail("the dropdown's second option reads " .. shown.role .. " '" .. shown.name .. "'")
            end
        end
        if tree.revision == self.revision then
            fail("the tree's revision did not move with the changes")
        end
        self.ui:widget("quality"):close()
        log.info("accessibility demo: the tree's checks passed")
        self.stage = "done"
    end
end

return demo
