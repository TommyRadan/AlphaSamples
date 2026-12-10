-- The prediction sample (projects/prediction): a client's player and a
-- shooting gallery at 150 ms of simulated latency each way (10 ms jitter,
-- 2% loss: the project's networking settings), played with client-side
-- prediction and lag compensation.
--
-- The client owns the blue player, a node of "predicted" authority: it
-- hands each frame's input (a strafe along x) to its replicator, which
-- moves the player through the simulation below at once and sends the
-- input to the server; the server runs the same simulation on the inputs
-- as they arrive and sends back the state with the last input it ran, which
-- the client reconciles to. The server sweeps three red targets left and
-- right; the client shows them as they were at its view time, a little in
-- the past, and four times a second shoots at the nearest one it sees,
-- sending the server where it aimed and its view time. The server tests
-- each shot against the targets as they were at that time (its lag-
-- compensated hit test) and answers the hits.
--
-- The client checks that every input moved its player the moment it gave
-- it, and that the server's state never corrected it (the simulation gives
-- the same result on both sides); the server checks that the shots it took
-- hit (at least 9 in 10), and logs how many would have hit without the
-- rewind. Each side logs once when it is done, and an error if it is not
-- done within its budget of game time once connected, so a smoke run with
-- --fail-on-error fails on it; a run that ends before the budget is spent
-- fails nothing.
--
-- One process plays both sides by default, the client's world beside the
-- server's (scenes/prediction_mirror.scene.json, 16 m along +y).
-- ALPHAENGINE_NET_ROLE=server or client runs one side only, on the port
-- below, so two instances of the game play each other (start the server
-- first).
local duel = {
    properties = {
        role = "", -- "both", "server" or "client"; ALPHAENGINE_NET_ROLE when empty, else "both"
        address = "127.0.0.1",
        port = 40406, -- the server's port when the sides run apart; one process takes a free one
        client_id = 9,
        speed = 3.0, -- metres a second the player strafes
        shots = 8, -- the shots a run must see land
        budget = 8, -- seconds of game time a side may take, once connected, before it must be done
        font = "engine:/fonts/DejaVuSans-ascii.ttf",
    },
}

local player_prefab = "prefabs/prediction_player.prefab.json"
local target_prefab = "prefabs/prediction_target.prefab.json"

-- The simulation both sides run on the player: input[1], -1 to 1, strafes it along x within the ground.
local function strafe(speed)
    return function(node, input, delta)
        local p = node.position
        local x = math.max(-6, math.min(6, p.x + input[1] * speed * delta))
        node.position = vec3(x, p.y, p.z)
    end
end

function duel:on_start()
    if self.role == "" then
        local role = engine.environment("ALPHAENGINE_NET_ROLE")
        self.role = (role ~= nil and role ~= "") and role or "both"
    end
    local scene = self.node:scene()
    self.world = scene:find("world")
    self.time = 0
    self.connected_for = 0
    self.done_logged = false
    if self.role == "server" or self.role == "both" then
        self:start_server(scene)
    end
    if self.role == "client" or self.role == "both" then
        local port = self.server ~= nil and self.server:port() or self.port
        self.client = net.join(self.address .. ":" .. port, { id = self.client_id })
        self.inputs = 0
        self.responsive = 0
        self.fired = 0
        self.hits_heard = 0
        if self.role == "both" then
            self.listener = events.on("scene_loaded", function(payload)
                if payload.reference == "scenes/prediction_mirror.scene.json" then
                    self:start_client(payload.scene)
                end
            end)
            scenes.load("scenes/prediction_mirror.scene.json", { additive = true })
        else
            self:start_client(scene)
        end
    end
    self.status = scene:create_node("status", self.node):add_label({
        font = self.font,
        font_size = 20,
        anchor = "top_left",
        pivot = "top_left",
        position = vec2(24, 24),
    })
end

function duel:start_server(scene)
    self.server = net.host({ address = self.address, port = self.role == "both" and 0 or self.port, max_clients = 1 })
    self.hosting = net.replicate(self.server, scene)
    self.hosting:simulate(strafe(self.speed))
    log.info("prediction: server listening on " .. self.server:address())
    self.targets = {}
    for i = 1, 3 do
        local target = prefab.instantiate(target_prefab, self.world)
        target.position = vec3(0, 1 + i * 1.5, 1)
        self.targets[i] = target
    end
    self.players = {}
    self.welcomed = {}
    self.shots_taken = 0
    self.hits = 0
    self.unrewound_hits = 0
end

function duel:start_client(scene)
    self.mirror_world = scene:find("world")
    self.joining = net.replicate(self.client, scene, { parent = self.mirror_world })
    self.joining:simulate(strafe(self.speed))
end

function duel:serve(dt)
    local event = self.server:poll()
    while event do
        log.info(string.format("prediction: client %d %s", event.id, event.event))
        if event.event == "connected" then
            local player = prefab.instantiate(player_prefab, self.world)
            player.position = vec3(0, 0, 0.8)
            player:get_component("replicated").owner = event.id
            self.players[event.id] = player
        elseif self.players[event.id] ~= nil then
            self.node:scene():destroy_node(self.players[event.id])
            self.players[event.id] = nil
            self.welcomed[event.id] = nil
        end
        event = self.server:poll()
    end
    for id, player in pairs(self.players) do
        local network_id = self.hosting:id(player)
        if not self.welcomed[id] and network_id ~= 0 then
            self.welcomed[id] = self.hosting:call(nil, "welcome", { network_id }, { to = id }) > 0
        end
    end
    -- The targets sweep across at 4, 5 and 6 m/s.
    for i, target in ipairs(self.targets) do
        local p = target.position
        target.position = vec3(5 * math.sin(self.time * (3 + i) / 5), p.y, p.z)
    end

    local call = self.hosting:receive()
    while call do
        local shooter = call.node
        if call.name == "shoot" and shooter ~= nil and shooter:get_component("replicated").owner == call.sender then
            local view_time, origin, direction = call.arguments[1], call.arguments[2], call.arguments[3]
            self.shots_taken = self.shots_taken + 1
            local hit = self.hosting:raycast_at(view_time, origin, direction, 40, shooter)
            if hit ~= nil then
                self.hits = self.hits + 1
                self.hosting:call(hit.node, "hit", {}, { to = call.sender })
            end
            if self.hosting:raycast_at(self.hosting:time(), origin, direction, 40, shooter) ~= nil then
                self.unrewound_hits = self.unrewound_hits + 1
            end
        else
            log.warn(string.format("prediction: refused '%s' from client %d", call.name, call.sender))
        end
        call = self.hosting:receive()
    end
end

function duel:join(dt)
    if self.client:status() == "failed" and not self.failed then
        self.failed = true
        if self.done_logged then
            log.info("prediction: the server ended the connection: " .. self.client:failure())
        else
            log.error("prediction: the client's connection failed: " .. self.client:failure())
        end
    end
    if self.joining == nil or self.client:status() ~= "connected" then
        return
    end
    local call = self.joining:receive()
    while call do
        if call.name == "welcome" then
            self.own_id = call.arguments[1]
        elseif call.name == "hit" then
            self.hits_heard = self.hits_heard + 1
        end
        call = self.joining:receive()
    end
    local player = self.own_id ~= nil and self.joining:node(self.own_id) or nil
    if player == nil then
        return
    end
    self.player = player
    -- Strafe right and left, two seconds each way; the input moves the player now, not a round trip later.
    local step = math.min(dt, 0.25)
    if step > 0 then
        local direction = (math.floor(self.time / 2) % 2 == 0) and 1 or -1
        local before = player.position.x
        local expected = math.max(-6, math.min(6, before + direction * self.speed * step))
        if self.joining:input(player, { direction }, step) then
            self.inputs = self.inputs + 1
            if math.abs(player.position.x - expected) < 1e-4 then
                self.responsive = self.responsive + 1
            end
        end
    end
    -- Four shots a second at the nearest target as this client sees it, with the time it sees it at.
    self.since_shot = (self.since_shot or 0) + dt
    if self.since_shot >= 0.25 then
        self.since_shot = 0
        local origin = player.position + vec3(0, 0, 0.5)
        local nearest, best = nil, math.huge
        for _, target in ipairs(self.mirror_world:children()) do
            local replicated = target:get_component("replicated")
            if target ~= player and replicated ~= nil and replicated.hit_radius > 0 then
                local distance = vec3.distance(target.position, origin)
                if distance < best then
                    nearest, best = target, distance
                end
            end
        end
        if nearest ~= nil then
            self.fired = self.fired + 1
            self.joining:call(player, "shoot", { self.joining:view_time(), origin, nearest.position - origin })
        end
    end
end

function duel:client_done()
    if self.client == nil then
        return true
    end
    if self.joining == nil or self.player == nil then
        return false
    end
    local stats = self.joining:stats()
    return self.inputs >= 30 and self.hits_heard >= self.shots and stats.corrections == 0
end

function duel:server_done()
    if self.server == nil then
        return true
    end
    return self.shots_taken >= self.shots
end

-- What each side of this process is still waiting for.
function duel:missing()
    local parts = {}
    if self.client ~= nil and not self:client_done() then
        local stats = self.joining ~= nil and self.joining:stats() or { corrections = 0 }
        parts[#parts + 1] = string.format("the client has %d inputs and %d of %d hits heard, %d corrections",
                                          self.inputs, self.hits_heard, self.shots, stats.corrections)
    end
    if self.server ~= nil and not self:server_done() then
        parts[#parts + 1] = string.format("the server has taken %d of %d shots", self.shots_taken, self.shots)
    end
    return parts
end

function duel:on_update(dt)
    self.time = self.time + dt
    if self.server ~= nil then
        self:serve(dt)
    end
    if self.client ~= nil then
        self:join(dt)
        if self.inputs > 0 and self.responsive < self.inputs and not self.slow_logged then
            self.slow_logged = true
            log.error(string.format("prediction: an input did not move the player at once (%d of %d did)",
                                    self.responsive, self.inputs))
        end
        if self.joining ~= nil and self.joining:stats().corrections > 0 and not self.corrected_logged then
            self.corrected_logged = true
            log.error(string.format("prediction: the server corrected the predicted player by %.3f m",
                                    self.joining:stats().largest_correction))
        end
    end
    if self.server ~= nil and self.shots_taken >= self.shots and self.hits < self.shots_taken * 0.9
       and not self.unfair_logged then
        self.unfair_logged = true
        log.error(string.format("prediction: only %d of %d shots at what the client saw hit", self.hits,
                                self.shots_taken))
    end
    local connected
    if self.client ~= nil then
        connected = self.client:status() == "connected"
    else
        connected = next(self.players) ~= nil
    end
    if connected then
        self.connected_for = self.connected_for + dt
    end
    if not self.done_logged and not self.late_logged and self.connected_for > self.budget then
        self.late_logged = true
        log.error(string.format("prediction: not done within %.1f s of game time once connected: %s", self.budget,
                                table.concat(self:missing(), "; ")))
    end
    if self:client_done() and self:server_done() and not self.done_logged then
        self.done_logged = true
        local parts = {}
        if self.client ~= nil then
            local stats = self.joining:stats()
            parts[#parts + 1] = string.format("the client predicted %d inputs, every one at once, with %d "
                                              .. "corrections, and heard %d hits of %d shots", self.inputs,
                                              stats.corrections, self.hits_heard, self.fired)
        end
        if self.server ~= nil then
            parts[#parts + 1] = string.format("the server ran %d inputs and took %d shots: %d hit after the "
                                              .. "rewind, %d would have without it",
                                              self.hosting:stats().inputs_applied, self.shots_taken, self.hits,
                                              self.unrewound_hits)
        end
        log.info("prediction: done: " .. table.concat(parts, "; "))
    end
    local lines = { "Prediction (" .. self.role .. ", 150 ms each way)" }
    if self.client ~= nil then
        lines[#lines + 1] = string.format("client %s: %d inputs predicted, %d hits heard", self.client:status(),
                                          self.inputs, self.hits_heard)
    end
    if self.server ~= nil then
        lines[#lines + 1] = string.format("server: %d shots, %d hits (%d without rewind)", self.shots_taken,
                                          self.hits, self.unrewound_hits)
    end
    self.status.text = table.concat(lines, "\n")
end

function duel:on_destroy()
    if self.listener ~= nil then
        events.off(self.listener)
    end
end

return duel
