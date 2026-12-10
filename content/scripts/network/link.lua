-- The network sample (projects/network): a server and a client exchange
-- reliable and unreliable messages on the engine's network transport under
-- the network the project simulates (50 ms latency, 10 ms jitter, 10% of
-- the packets lost and 2% duplicated, each way: its networking settings).
--
-- The server moves the orange ball round a circle and sends its position
-- to the client unreliably every frame; the client moves the blue ghost to
-- the positions that arrive, so it trails the ball by the latency and skips
-- where packets were lost. The server also sends numbered events reliably,
-- a few a frame, and the client answers each with a numbered reply,
-- reliably too, while it pings the server unreliably every frame.
-- Each side checks that the reliable messages it receives arrive once and
-- in order, logging an error at the first that does not, and logs once
-- when every event and every reply is in. A side that is not done within
-- its budget of game time once connected logs an error, so a smoke run with
-- --fail-on-error fails on a reliable message that went missing; a run that
-- ends before the budget is spent fails nothing.
--
-- One process plays both sides by default. ALPHAENGINE_NET_ROLE=server
-- or client runs one side only, on the port below, so two instances of
-- the game talk to each other (start the server first).
local link = {
    properties = {
        role = "", -- "both", "server" or "client"; ALPHAENGINE_NET_ROLE when empty, else "both"
        address = "127.0.0.1",
        port = 40404, -- the server's port when the sides run apart; one process takes a free one
        events = 30, -- the reliable messages each way
        budget = 5, -- seconds of game time a side may take, once connected, before it must be done
        burst = 5, -- the events the server sends a frame, so a short run still sees them all arrive
        radius = 3.0, -- metres: the ball's circle
        speed = 1.2, -- radians per second round it
        font = "engine:/fonts/DejaVuSans-ascii.ttf",
    },
}

local function parse_number(data, prefix)
    if data:sub(1, #prefix) ~= prefix then
        return nil
    end
    return tonumber(data:sub(#prefix + 1))
end

function link:on_start()
    if self.role == "" then
        local role = engine.environment("ALPHAENGINE_NET_ROLE")
        self.role = (role ~= nil and role ~= "") and role or "both"
    end
    local scene = self.node:scene()
    self.ball = scene:find("ball")
    self.ghost = scene:find("ghost")
    self.time = 0
    self.frame = 0
    self.done = false
    self.connected_for = 0
    if self.role == "server" or self.role == "both" then
        self.server = net.host({ address = self.address, port = self.role == "both" and 0 or self.port,
                                 max_clients = 1 })
        self.sent_events = 0
        self.replies = 0
        self.pings = 0
        log.info(string.format("network: server listening on %s", self.server:address()))
    end
    if self.role == "client" or self.role == "both" then
        local port = self.server ~= nil and self.server:port() or self.port
        self.client = net.join(self.address .. ":" .. port, { id = 7 })
        self.events_in = 0
        self.positions = 0
        self.sent_pings = 0
    end
    self.status = scene:create_node("status", self.node):add_label({
        font = self.font,
        font_size = 20,
        anchor = "top_left",
        pivot = "top_left",
        position = vec2(24, 24),
    })
end

-- The server: moves the ball, streams its position, sends numbered events and takes the replies and pings.
function link:serve(dt)
    local server = self.server
    local event = server:poll()
    while event do
        log.info(string.format("network: client %d %s (slot %d)", event.id, event.event, event.peer))
        self.peer = event.event == "connected" and event.peer or nil
        event = server:poll()
    end
    local angle = self.time * self.speed
    local position = vec3(math.cos(angle) * self.radius, math.sin(angle) * self.radius, 1)
    if self.ball ~= nil then
        self.ball.position = position
    end
    if self.peer ~= nil then
        self.sent_positions = (self.sent_positions or 0) + 1
        server:send(self.peer, string.format("pos %.3f %.3f %.3f", position.x, position.y, position.z),
                    "unreliable")
        for _ = 1, self.burst do
            if self.sent_events >= self.events then
                break
            end
            self.sent_events = self.sent_events + 1
            server:send(self.peer, "event " .. self.sent_events)
        end
    end
    local message = server:receive()
    while message do
        local reply = parse_number(message.data, "reply ")
        if message.delivery == "reliable" and reply ~= nil then
            if reply ~= self.replies + 1 then
                log.error(string.format("network: the server got reply %d after reply %d", reply, self.replies))
            end
            self.replies = reply
        elseif parse_number(message.data, "ping ") ~= nil then
            self.pings = self.pings + 1
        end
        message = server:receive()
    end
end

-- The client: follows the ball's positions with the ghost, checks the events and answers each, pings.
function link:join()
    local client = self.client
    if client:status() == "failed" and not self.failed then
        self.failed = true
        log.error("network: the client's connection failed: " .. client:failure())
    end
    if client:status() ~= "connected" then
        return
    end
    self.sent_pings = self.sent_pings + 1
    client:send("ping " .. self.sent_pings, "unreliable")
    local message = client:receive()
    while message do
        local event = parse_number(message.data, "event ")
        if message.delivery == "reliable" and event ~= nil then
            if event ~= self.events_in + 1 then
                log.error(string.format("network: the client got event %d after event %d", event, self.events_in))
            end
            self.events_in = event
            client:send("reply " .. event)
        elseif message.data:sub(1, 4) == "pos " then
            local x, y, z = message.data:match("pos (%S+) (%S+) (%S+)")
            if self.ghost ~= nil and x ~= nil then
                self.ghost.position = vec3(tonumber(x), tonumber(y) + 0.0, tonumber(z) + 1.2)
            end
            self.positions = self.positions + 1
        end
        message = client:receive()
    end
end

function link:finished()
    local server_done = self.server == nil or self.replies >= self.events
    local client_done = self.client == nil or self.events_in >= self.events
    return server_done and client_done
end

-- Counts the game time this process has been connected: the client's connection, else the server's peer's.
function link:count_connected(dt)
    local connected
    if self.client ~= nil then
        connected = self.client:status() == "connected"
    else
        connected = self.peer ~= nil
    end
    if connected then
        self.connected_for = self.connected_for + dt
    end
end

function link:on_update(dt)
    self.time = self.time + dt
    self.frame = self.frame + 1
    if self.server ~= nil then
        self:serve(dt)
    end
    if self.client ~= nil then
        self:join()
    end
    self:count_connected(dt)
    local totals = net.totals()
    local lines = { string.format("network sample (%s): %.0f ms round trip, %.1f%% loss, %.1f kbps out, %.1f kbps in",
                                  self.role, totals.rtt_ms, totals.packet_loss_percent, totals.sent_kbps,
                                  totals.received_kbps) }
    if self.server ~= nil then
        lines[#lines + 1] = string.format("server: %d of %d events sent, %d replies, %d pings heard",
                                          self.sent_events, self.events, self.replies, self.pings)
    end
    if self.client ~= nil then
        lines[#lines + 1] = string.format("client (%s): %d events, %d positions heard, %d pings sent",
                                          self.client:status(), self.events_in, self.positions, self.sent_pings)
    end
    self.status.text = table.concat(lines, "\n")
    if not self.done and self:finished() then
        self.done = true
        -- One process knows how many of each the other side sent; two do not.
        local function count(heard, sent, what)
            return sent ~= nil and string.format("%d of %d %s", heard, sent, what)
                or string.format("%d %s", heard, what)
        end
        local heard = {}
        if self.client ~= nil then
            heard[#heard + 1] = "the client heard " .. count(self.positions, self.sent_positions, "positions")
        end
        if self.server ~= nil then
            heard[#heard + 1] = "the server " .. count(self.pings, self.sent_pings, "pings")
        end
        log.info(string.format("network: all %d reliable messages each way arrived once and in order; %s "
                               .. "(%.0f ms round trip, %.1f%% loss)", self.events, table.concat(heard, ", "),
                               totals.rtt_ms, totals.packet_loss_percent))
    end
    if not self.done and not self.late_logged and self.connected_for > self.budget then
        self.late_logged = true
        local missing = {}
        if self.server ~= nil then
            missing[#missing + 1] = string.format("%d of %d replies", self.replies, self.events)
        end
        if self.client ~= nil then
            missing[#missing + 1] = string.format("%d of %d events", self.events_in, self.events)
        end
        log.error(string.format("network: not every reliable message arrived within %.1f s of game time once "
                                .. "connected (%s)", self.budget, table.concat(missing, ", ")))
    end
end

function link:on_destroy()
    if self.client ~= nil then
        self.client:close()
    end
    if self.server ~= nil then
        self.server:close()
    end
end

return link
