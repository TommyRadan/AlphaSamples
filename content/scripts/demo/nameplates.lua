-- The nameplates demo (projects/nameplates): characters walking about with a
-- name and a health bar over each head, each a UI document
-- (ui/nameplate.ui.json) anchored to its node by a ui_anchor, which follows
-- it on the screen, shrinks it with distance and fades it behind the pillar;
-- an objective marker far off to the side is held at the screen's edge. The
-- script names each plate, drains its health as it walks, and a second in
-- checks that the plates ahead show, the one behind the camera hides and the
-- marker is held at the edge. A failed check is an error, which fails a
-- smoke run with --fail-on-error.
local nameplates = {
    properties = {
        walkers = "Ada,Bram,Cleo",
        behind = "Dov",
        objective = "objective",
        check_after = 1.0, -- seconds before the script checks the plates
    },
}

local function split(list)
    local names = {}
    for name in string.gmatch(list, "[^,]+") do
        names[#names + 1] = name
    end
    return names
end

function nameplates:on_start()
    local scene = self.node:scene()
    self.walking = {}
    for index, name in ipairs(split(self.walkers)) do
        local node = scene:find(name)
        assert(node ~= nil, "the scene has a walker named " .. name)
        local anchor = node:ui_anchor()
        assert(anchor ~= nil, name .. " has a ui_anchor")
        anchor:ui():widget("name").text = name
        local position = node.position
        self.walking[#self.walking + 1] = {
            node = node,
            anchor = anchor,
            health = anchor:ui():widget("health"),
            centre = vec3(position.x, position.y, position.z),
            phase = index * 2.1,
        }
    end
    local behind = scene:find(self.behind)
    assert(behind ~= nil and behind:ui_anchor() ~= nil, "the scene has a plated node behind the camera")
    behind:ui_anchor():ui():widget("name").text = self.behind
    self.behind_anchor = behind:ui_anchor()
    self.objective_anchor = scene:find(self.objective):ui_anchor()
    assert(self.objective_anchor ~= nil, "the objective has a ui_anchor")
    self.elapsed = 0.0
    self.checked = false
end

function nameplates:on_update(dt)
    self.elapsed = self.elapsed + dt
    for _, walker in ipairs(self.walking) do
        local angle = walker.phase + self.elapsed * 0.6
        walker.node.position = vec3(walker.centre.x + math.cos(angle) * 1.5, walker.centre.y + math.sin(angle) * 1.5,
            walker.centre.z)
        walker.health.value = 0.5 + 0.5 * math.cos(angle * 0.5)
    end
    if self.elapsed >= self.check_after and not self.checked then
        self.checked = true
        for _, walker in ipairs(self.walking) do
            assert(walker.anchor.visible, walker.node.name .. "'s plate shows")
            local point = walker.anchor.screen_point
            assert(point.x > 0 and point.y > 0, walker.node.name .. "'s plate is on the screen")
        end
        assert(not self.behind_anchor.visible, "the plate behind the camera hides")
        assert(self.objective_anchor.visible and self.objective_anchor.clamped, "the objective is held at the edge")
        log.info("nameplates: the plates follow their characters, and the objective waits at the edge")
    end
end

return nameplates
