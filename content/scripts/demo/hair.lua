-- The strand hair demo (projects/hair): a head of strand hair turns on its
-- neck, its strands simulated on the GPU riding with it and swinging over
-- the shoulders, and a ball of fur rolls away from the camera and back,
-- drawn as its strands near and as cards over its guides past a distance
-- (its hair's card_error). content/hair/ holds the grooms and
-- scripts/hair/make_scalps.py wrote the meshes they grow on. The script
-- turns the head, moves the ball and checks, on its first frames, that both
-- hairs grew and run; a check that fails is an error, so a smoke run with
-- --fail-on-error fails on it.
local hair_demo = {
    properties = {
        turn = 0.9, -- radians the head turns each way
        turn_speed = 0.8, -- radians a second of the head's swing
        near = -2.5, -- where along x the ball comes nearest the camera
        far = -16.0, -- and where it goes furthest
        roll_speed = 0.35, -- radians a second of the ball's journey
        check_frames = 5, -- the frame the checks run on
    },
}

function hair_demo:on_start()
    local scene = self.node:scene()
    self.head = scene:find("head")
    self.hair = scene:find("hair")
    self.ball = scene:find("fur_ball")
    if self.head == nil or self.hair == nil or self.ball == nil then
        log.error("hair demo: the scene has no head, hair or fur ball")
        return
    end
    render.set_atmosphere({})
    self.ball_at = self.ball.position
    self.time = 0
    self.frames = 0
    self.checked = false
end

function hair_demo:on_destroy()
    render.set_atmosphere(nil)
end

function hair_demo:on_update(dt)
    if self.head == nil then
        return
    end
    self.time = self.time + dt
    self.frames = self.frames + 1
    self.head.rotation = quat.from_euler(vec3(0, 0, self.turn * math.sin(self.time * self.turn_speed)))
    local share = 0.5 - 0.5 * math.cos(self.time * self.roll_speed)
    self.ball.position = vec3(self.near + (self.far - self.near) * share, self.ball_at.y, self.ball_at.z)

    if not self.checked and self.frames >= self.check_frames then
        self.checked = true
        for _, name in ipairs({ "hair", "ball" }) do
            local hair = self[name]:hair()
            if hair == nil or hair.strands <= 0 or hair.guides <= 0 then
                log.error("hair demo: the " .. name .. " grew no strands")
            elseif not hair.playing or hair.steps <= 0 then
                log.error("hair demo: the " .. name .. "'s simulation is not running")
            end
        end
        log.info("hair demo: the head's strands and the fur ball are drawn")
    end
end

return hair_demo
