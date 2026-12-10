-- The replication sample (projects/replication): two players and a field of
-- physics crates, replicated from a server to a client under the network
-- the project simulates (40 ms latency, 5 ms jitter, 5% of the packets
-- lost, each way), within the byte budget its settings give each client
-- (networking.replication_bytes_per_second, 6000 bytes a second at 20
-- snapshots a second).
--
-- The server simulates the crates and spawns both players: the orange host,
-- which it drives round a circle, and the blue guest, which it gives the
-- client to own (owner authority): the client drives it and the server
-- takes its moves, so both push the crates about on the server and the
-- client sees the result. The level's lift, a node both sides place, rises
-- and falls on the server. Every second the client asks the server, by a
-- remote call, to shove the crates around its player; the server checks
-- that the caller owns that player, shoves them and answers.
--
-- Each side checks what it should see and logs once when it has it: the
-- client, every crate, both players and the lift made from the server's
-- snapshots and two shoves answered; the server, the guest following its
-- owner and the shoves it took. The server also holds its replication to
-- the budget: no snapshot larger than its share, and no more bytes than
-- the budget allows over the run. A side that is not done within its budget
-- of game time once connected, or a run that goes over the byte budget, logs
-- an error, so a smoke run with --fail-on-error fails on it; a run that ends
-- before the time budget is spent fails nothing.
--
-- One process plays both sides by default: the client's world is loaded
-- beside the server's (scenes/replication_mirror.scene.json, 16 m along
-- +y), and the client makes what the server spawns under it.
-- ALPHAENGINE_NET_ROLE=server or client runs one side only, on the port
-- below, so two instances of the game play each other (start the server
-- first).
local arena = {
    properties = {
        role = "", -- "both", "server" or "client"; ALPHAENGINE_NET_ROLE when empty, else "both"
        address = "127.0.0.1",
        port = 40405, -- the server's port when the sides run apart; one process takes a free one
        client_id = 8,
        columns = 6, -- the crates: a grid of columns by rows
        rows = 5,
        shoves = 2, -- the remote calls each way a run must see answered
        budget = 8, -- seconds of game time a side may take, once connected, before it must be done
        font = "engine:/fonts/DejaVuSans-ascii.ttf",
    },
}

local crate_prefab = "prefabs/replication_crate.prefab.json"
local host_prefab = "prefabs/replication_host.prefab.json"
local guest_prefab = "prefabs/replication_guest.prefab.json"

-- The circle the client drives its guest round, in its world's space (the server's guest spawns off it).
local guest_circle = { centre = vec3(1, -1, 0.8), radius = 2 }

function arena:on_start()
    if self.role == "" then
        local role = engine.environment("ALPHAENGINE_NET_ROLE")
        self.role = (role ~= nil and role ~= "") and role or "both"
    end
    local scene = self.node:scene()
    self.world = scene:find("world")
    self.lift = scene:find("lift")
    self.time = 0
    self.connected_for = 0
    self.done_logged = false
    self.over_budget = false
    if self.role == "server" or self.role == "both" then
        self:start_server(scene)
    end
    if self.role == "client" or self.role == "both" then
        local port = self.server ~= nil and self.server:port() or self.port
        self.client = net.join(self.address .. ":" .. port, { id = self.client_id })
        self.answers = 0
        if self.role == "both" then
            -- The client's own world, beside the server's; replication starts once it is loaded.
            self.listener = events.on("scene_loaded", function(payload)
                if payload.reference == "scenes/replication_mirror.scene.json" then
                    self:start_client(payload.scene)
                end
            end)
            scenes.load("scenes/replication_mirror.scene.json", { additive = true })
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

function arena:start_server(scene)
    self.server = net.host({ address = self.address, port = self.role == "both" and 0 or self.port, max_clients = 2 })
    self.hosting = net.replicate(self.server, scene)
    self.snapshot_budget = self.hosting:stats().budget
    log.info(string.format("replication: server listening on %s, %d bytes a snapshot", self.server:address(),
                           self.snapshot_budget))
    self.host = prefab.instantiate(host_prefab, self.world)
    self.host.position = vec3(3.5, 0, 0.8)
    self.crates = {}
    for column = 1, self.columns do
        for row = 1, self.rows do
            local crate = prefab.instantiate(crate_prefab, self.world)
            crate.position = vec3((column - (self.columns + 1) / 2) * 1.1, (row - (self.rows + 1) / 2) * 1.1, 0.25)
            self.crates[#self.crates + 1] = crate
        end
    end
    self.guests = {} -- client id -> the guest node it owns
    self.welcomed = {}
    self.shoved = 0
end

function arena:start_client(scene)
    self.mirror_world = scene:find("world")
    self.joining = net.replicate(self.client, scene, { parent = self.mirror_world })
end

-- The server: spawns a guest for each client, drives the host and the lift, takes shove calls, keeps to the budget.
function arena:serve(dt)
    local event = self.server:poll()
    while event do
        log.info(string.format("replication: client %d %s", event.id, event.event))
        if event.event == "connected" then
            local guest = prefab.instantiate(guest_prefab, self.world)
            guest.position = vec3(-2, -3.5, 0.8)
            guest:get_component("replicated").owner = event.id
            self.guests[event.id] = guest
        elseif self.guests[event.id] ~= nil then
            self.node:scene():destroy_node(self.guests[event.id])
            self.guests[event.id] = nil
            self.welcomed[event.id] = nil
        end
        event = self.server:poll()
    end
    -- A guest has a network id from the first snapshot it went in; then its owner learns which node is its own.
    for id, guest in pairs(self.guests) do
        local network_id = self.hosting:id(guest)
        if not self.welcomed[id] and network_id ~= 0 then
            self.welcomed[id] = self.hosting:call(nil, "welcome", { network_id }, { to = id }) > 0
        end
    end

    local angle = self.time * 0.9
    self.host.position = vec3(math.cos(angle) * 3.5, math.sin(angle) * 3.5, 0.8)
    if self.lift ~= nil then
        self.lift.position = vec3(4.5, 4.5, 0.1 + 0.75 * (1 - math.cos(self.time * 1.5)))
    end

    local call = self.hosting:receive()
    while call do
        local guest = call.node
        if call.name == "shove" and guest ~= nil and guest:get_component("replicated").owner == call.sender then
            local count = 0
            for _, crate in ipairs(self.crates) do
                local away = crate.world_position - guest.world_position
                if vec3.length(away) < 2.5 then
                    crate:rigidbody():add_impulse(vec3(away.x, away.y, 2.5) * 3)
                    count = count + 1
                end
            end
            self.shoved = self.shoved + 1
            self.hosting:call(guest, "shoved", { count }, { to = call.sender })
        else
            log.warn(string.format("replication: refused '%s' from client %d", call.name, call.sender))
        end
        call = self.hosting:receive()
    end

    local stats = self.hosting:stats()
    if stats.snapshots > 0 then
        self.replicating = (self.replicating or 0) + dt
    end
    -- Every snapshot within its share; and over the run no more than the budget a second, with a snapshot's
    -- worth of slack for the one sent at the start.
    local allowed = 6000 * (self.replicating or 0) * 1.25 + 2 * self.snapshot_budget
    if not self.over_budget and (stats.largest_snapshot > self.snapshot_budget or stats.snapshot_bytes > allowed) then
        self.over_budget = true
        log.error(string.format("replication: over budget: %d bytes in %.2f s (largest snapshot %d of %d)",
                                stats.snapshot_bytes, self.replicating or 0, stats.largest_snapshot,
                                self.snapshot_budget))
    end
end

-- The client: drives its guest once it knows which node that is, and asks for a shove every second.
function arena:join(dt)
    if self.client:status() == "failed" and not self.failed then
        self.failed = true
        -- Once both sides are done, the server quitting first is how a two-instance run ends.
        if self.done_logged then
            log.info("replication: the server ended the connection: " .. self.client:failure())
        else
            log.error("replication: the client's connection failed: " .. self.client:failure())
        end
    end
    if self.joining == nil or self.client:status() ~= "connected" then
        return
    end
    local call = self.joining:receive()
    while call do
        if call.name == "welcome" then
            self.own_id = call.arguments[1]
        elseif call.name == "shoved" then
            self.answers = self.answers + 1
        end
        call = self.joining:receive()
    end
    local own = self.own_id ~= nil and self.joining:node(self.own_id) or nil
    if own == nil then
        return
    end
    self.own = own
    local angle = -self.time * 1.3
    own.position = guest_circle.centre + vec3(math.cos(angle), math.sin(angle), 0) * guest_circle.radius
    self.since_shove = (self.since_shove or 0) + dt
    if self.since_shove >= 1 then
        self.since_shove = 0
        self.joining:call(own, "shove")
    end
end

function arena:client_done()
    if self.client == nil then
        return true
    end
    if self.joining == nil or self.own == nil then
        return false
    end
    -- Every crate, the two players and the lift.
    local expected = self.columns * self.rows + 3
    return self.joining:stats().nodes >= expected and self.answers >= self.shoves
end

function arena:server_done()
    if self.server == nil then
        return true
    end
    if self.shoved < self.shoves or next(self.guests) == nil then
        return false
    end
    if self.role == "both" and self.own ~= nil then
        -- The guest the server holds follows its owner round the circle the client drives it on. Where it stands
        -- on the circle trails the owner by the latency and the frames between, so only the path is held to.
        local _, guest = next(self.guests)
        return math.abs(vec3.distance(guest.position, guest_circle.centre) - guest_circle.radius) < 0.25
    end
    return true
end

-- What each side of this process is still waiting for.
function arena:missing()
    local parts = {}
    if self.client ~= nil and not self:client_done() then
        local stats = self.joining ~= nil and self.joining:stats() or { nodes = 0 }
        parts[#parts + 1] = string.format("the client has made %d of %d nodes and had %d of %d shoves answered",
                                          stats.nodes, self.columns * self.rows + 3, self.answers, self.shoves)
    end
    if self.server ~= nil and not self:server_done() then
        parts[#parts + 1] = string.format("the server has taken %d of %d shoves", self.shoved, self.shoves)
    end
    return parts
end

function arena:on_update(dt)
    self.time = self.time + dt
    if self.server ~= nil then
        self:serve(dt)
    end
    if self.client ~= nil then
        self:join(dt)
    end
    local connected
    if self.client ~= nil then
        connected = self.client:status() == "connected"
    else
        connected = next(self.guests) ~= nil
    end
    if connected then
        self.connected_for = self.connected_for + dt
    end
    if not self.done_logged and not self.late_logged and self.connected_for > self.budget then
        self.late_logged = true
        log.error(string.format("replication: not done within %.1f s of game time once connected: %s", self.budget,
                                table.concat(self:missing(), "; ")))
    end
    local done = self:client_done() and self:server_done()
    if done and not self.done_logged then
        self.done_logged = true
        local parts = {}
        if self.server ~= nil then
            local stats = self.hosting:stats()
            parts[#parts + 1] = string.format("the server sent %d snapshots, %d bytes in %.2f s (%.0f B/s of 6000; "
                                              .. "largest %d of %d), %d entries deferred", stats.snapshots,
                                              stats.snapshot_bytes, self.replicating, stats.snapshot_bytes
                                              / math.max(self.replicating, 0.001), stats.largest_snapshot,
                                              self.snapshot_budget, stats.deferred_entries)
        end
        if self.client ~= nil then
            local stats = self.joining:stats()
            parts[#parts + 1] = string.format("the client made %d nodes and had %d shoves answered", stats.nodes,
                                              self.answers)
        end
        log.info("replication: done: " .. table.concat(parts, "; "))
    end
    local lines = { "Replication (" .. self.role .. ")" }
    if self.server ~= nil then
        local stats = self.hosting:stats()
        lines[#lines + 1] = string.format("server: %d snapshots, %d bytes, largest %d of %d", stats.snapshots,
                                          stats.snapshot_bytes, stats.largest_snapshot, self.snapshot_budget)
    end
    if self.client ~= nil then
        local stats = self.joining ~= nil and self.joining:stats() or { nodes = 0, snapshots = 0 }
        lines[#lines + 1] = string.format("client %s: %d nodes from %d snapshots, %d shoves answered",
                                          self.client:status(), stats.nodes, stats.snapshots, self.answers)
    end
    self.status.text = table.concat(lines, "\n")
end

function arena:on_destroy()
    if self.listener ~= nil then
        events.off(self.listener)
    end
end

return arena
