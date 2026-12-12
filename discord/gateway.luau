--[[
	gateway.luau
	discord gateway connection (one shard).

	handles hello / heartbeat / heartbeat ack, identify, resume, reconnect
	requests, invalid sessions, zombie connections and close codes.
	dispatch events are passed to `on_dispatch(name, data, payload)`.
]]

local constants = require("./constants")
local json = require("./json")
local platform_module = require("./platform")

type platform = platform_module.platform
type websocket = platform_module.websocket

local opcodes = constants.gateway_opcodes

export type gateway_options = {
	token: string,
	intents: number,
	platform: platform,
	url: string?,
	shard: { number }?,
	presence: { [string]: any }?,
	large_threshold: number?,
	-- called for every dispatch (op 0) payload
	on_dispatch: ((name: string, data: any, payload: any) -> ())?,
	-- called with (event_name, ...) for library events:
	-- "debug", "error", "connect", "disconnect", "reconnect", "fatal", "raw"
	on_event: ((name: string, ...any) -> ())?,
	-- seconds before giving up on reconnecting, nil = forever
	max_reconnect_attempts: number?,
}

local gateway = {}
gateway.__index = gateway

export type gateway = typeof(setmetatable(
	{} :: {
		token: string,
		intents: number,
		platform: platform,
		url: string,
		shard: { number }?,
		presence: { [string]: any }?,
		large_threshold: number,
		on_dispatch: ((name: string, data: any, payload: any) -> ())?,
		on_event: ((name: string, ...any) -> ())?,
		max_reconnect_attempts: number?,

		session_id: string?,
		sequence: number?,
		resume_url: string?,
		heartbeat_interval: number?,
		latency: number?,
		running: boolean,
		connected: boolean,
		ready: boolean,

		_socket: websocket?,
		_heartbeat_generation: number,
		_heartbeat_thread: thread?,
		_last_heartbeat_sent: number?,
		_heartbeat_acked: boolean,
		_resume_on_close: boolean,
		_run_thread: thread?,
	},
	gateway
))

local function strip_token(token: string): string
	local trimmed = string.match(token, "^%s*(.-)%s*$") or token
	local without_prefix = string.match(trimmed, "^Bot%s+(.+)$")
	return without_prefix or trimmed
end

function gateway.new(options: gateway_options): gateway
	assert(type(options.token) == "string", "gateway.new: token is required")
	assert(type(options.intents) == "number", "gateway.new: intents must be a number")
	assert(options.platform, "gateway.new: platform is required")

	return setmetatable({
		token = strip_token(options.token),
		intents = options.intents,
		platform = options.platform,
		url = options.url or constants.gateway_url,
		shard = options.shard,
		presence = options.presence,
		large_threshold = options.large_threshold or 50,
		on_dispatch = options.on_dispatch,
		on_event = options.on_event,
		max_reconnect_attempts = options.max_reconnect_attempts,

		session_id = nil,
		sequence = nil,
		resume_url = nil,
		heartbeat_interval = nil,
		latency = nil,
		running = false,
		connected = false,
		ready = false,

		_socket = nil,
		_heartbeat_generation = 0,
		_heartbeat_thread = nil,
		_last_heartbeat_sent = nil,
		_heartbeat_acked = true,
		_resume_on_close = false,
		_run_thread = nil,
	}, gateway)
end

local function emit(self: gateway, name: string, ...: any)
	if self.on_event then
		self.on_event(name, ...)
	end
end

local function debug_log(self: gateway, message: string)
	emit(self, "debug", `[gateway] {message}`)
end

-- builds the websocket url with version and encoding
function gateway.build_url(base: string): string
	local trimmed = string.gsub(base, "/+$", "")
	trimmed = string.gsub(trimmed, "%?.*$", "")
	return `{trimmed}/?v={constants.api_version}&encoding=json`
end

-- sends a raw gateway payload
function gateway.send(self: gateway, op: number, data: any)
	local socket = self._socket
	if socket == nil then
		error("gateway is not connected", 2)
	end
	local payload = json.encode({ op = op, d = if data == nil then json.null else data })
	socket.send(payload)
end

-- closes the current socket, `resume` decides if the next connection resumes
local function close_socket(self: gateway, code: number, resume: boolean)
	self._resume_on_close = resume
	local socket = self._socket
	if socket then
		local ok, err = pcall(socket.close, code)
		if not ok then
			debug_log(self, `error while closing socket: {err}`)
		end
	end
end

local function stop_heartbeat(self: gateway)
	self._heartbeat_generation += 1
	local thread = self._heartbeat_thread
	self._heartbeat_thread = nil
	if thread and thread ~= coroutine.running() then
		pcall(self.platform.cancel, thread)
	end
end

local function send_heartbeat(self: gateway)
	self._last_heartbeat_sent = self.platform.clock()
	self._heartbeat_acked = false
	local ok, err = pcall(gateway.send, self, opcodes.heartbeat, self.sequence)
	if not ok then
		debug_log(self, `failed to send heartbeat: {err}`)
	end
end

local function start_heartbeat(self: gateway, interval: number)
	stop_heartbeat(self)
	local generation = self._heartbeat_generation
	self._heartbeat_acked = true

	self._heartbeat_thread = self.platform.spawn(function()
		-- the first heartbeat is sent after interval * jitter, as discord asks
		self.platform.wait(interval * math.random())
		while self._heartbeat_generation == generation do
			if not self._heartbeat_acked then
				debug_log(self, "no heartbeat ack received, connection is zombied, reconnecting")
				close_socket(self, 4000, true)
				return
			end
			send_heartbeat(self)
			self.platform.wait(interval)
		end
	end)
end

local function identify(self: gateway)
	local data: { [string]: any } = {
		token = self.token,
		intents = self.intents,
		large_threshold = self.large_threshold,
		properties = {
			os = "linux",
			browser = constants.library_name,
			device = constants.library_name,
		},
	}
	if self.shard then
		data.shard = self.shard
	end
	if self.presence then
		data.presence = self.presence
	end
	debug_log(self, "identifying")
	gateway.send(self, opcodes.identify, data)
end

local function resume(self: gateway)
	debug_log(self, `resuming session {self.session_id} at sequence {self.sequence}`)
	gateway.send(self, opcodes.resume, {
		token = self.token,
		session_id = self.session_id,
		seq = self.sequence,
	})
end

local function reset_session(self: gateway)
	self.session_id = nil
	self.sequence = nil
	self.resume_url = nil
end

-- handles one decoded gateway payload. public so tests and custom transports can feed payloads in.
function gateway.handle_payload(self: gateway, payload: { op: number, d: any, s: number?, t: string? })
	emit(self, "raw", payload)

	if type(payload.s) == "number" then
		self.sequence = payload.s
	end

	local op = payload.op

	if op == opcodes.dispatch then
		local name = payload.t :: string
		local data = payload.d

		if name == "READY" then
			self.session_id = data.session_id
			self.resume_url = data.resume_gateway_url
			self.ready = true
			debug_log(self, `ready, session {self.session_id}`)
		elseif name == "RESUMED" then
			self.ready = true
			debug_log(self, "resumed")
		end

		if self.on_dispatch then
			self.on_dispatch(name, data, payload)
		end
	elseif op == opcodes.hello then
		local interval = payload.d.heartbeat_interval / 1000
		self.heartbeat_interval = interval
		debug_log(self, `hello, heartbeat interval {interval}s`)
		start_heartbeat(self, interval)

		if self.session_id and self.sequence then
			resume(self)
		else
			identify(self)
		end
	elseif op == opcodes.heartbeat_ack then
		self._heartbeat_acked = true
		if self._last_heartbeat_sent then
			self.latency = (self.platform.clock() - self._last_heartbeat_sent) * 1000
		end
	elseif op == opcodes.heartbeat then
		-- discord asked for a heartbeat right now
		send_heartbeat(self)
	elseif op == opcodes.reconnect then
		debug_log(self, "server requested reconnect")
		close_socket(self, 4000, true)
	elseif op == opcodes.invalid_session then
		local resumable = payload.d == true
		debug_log(self, `invalid session (resumable: {resumable})`)
		if not resumable then
			reset_session(self)
		end
		close_socket(self, 4000, resumable)
	end
end

local function read_loop(self: gateway, socket: websocket)
	while self.running do
		local ok, message = pcall(socket.receive)
		if not ok then
			debug_log(self, `socket receive error: {message}`)
			break
		end
		if message == nil then
			break
		end

		local decoded_ok, payload = pcall(json.decode, message)
		if decoded_ok and type(payload) == "table" then
			local handled, err = pcall(gateway.handle_payload, self, payload)
			if not handled then
				emit(self, "error", `error while handling gateway payload: {err}`)
			end
		else
			debug_log(self, `could not decode gateway message: {payload}`)
		end
	end
end

-- connects and keeps the connection alive until `disconnect` is called or a
-- fatal close code is received. yields for as long as the bot runs.
function gateway.run(self: gateway)
	if self.running then
		error("gateway is already running", 2)
	end
	self.running = true
	local failures = 0

	while self.running do
		local resuming = self.session_id ~= nil and self.sequence ~= nil
		local base = if resuming and self.resume_url then self.resume_url else self.url
		local url = gateway.build_url(base)

		debug_log(self, `connecting to {url}`)
		local ok, socket_or_error = pcall(self.platform.websocket_connect, url)

		if not ok then
			failures += 1
			emit(self, "error", `failed to connect to gateway: {socket_or_error}`)
			if self.max_reconnect_attempts and failures > self.max_reconnect_attempts then
				self.running = false
				emit(self, "fatal", "too many failed reconnect attempts")
				break
			end
			-- exponential backoff capped at 60 seconds
			self.platform.wait(math.min(60, 2 ^ math.min(failures, 6)))
			continue
		end

		local socket = socket_or_error :: websocket
		failures = 0
		self._socket = socket
		self._resume_on_close = true
		self.connected = true
		self.ready = false
		emit(self, "connect")

		read_loop(self, socket)

		stop_heartbeat(self)
		self.connected = false
		self.ready = false
		self._socket = nil

		local close_code_ok, close_code = pcall(socket.close_code)
		local code = if close_code_ok then close_code else nil
		-- make sure the socket is really closed when the loop exited for another reason
		pcall(socket.close, 1000)

		emit(self, "disconnect", code)

		if not self.running then
			break
		end

		if code and constants.fatal_close_codes[code] then
			self.running = false
			local reason = constants.fatal_close_codes[code]
			emit(self, "fatal", `gateway closed with {code}: {reason}`)
			break
		end

		-- start a fresh session when we chose not to resume, or discord says the session is gone
		if not self._resume_on_close or (code and constants.session_reset_close_codes[code]) then
			reset_session(self)
		end

		emit(self, "reconnect", code)
		-- short random delay before reconnecting, also covers invalid session waits (1-5s)
		self.platform.wait(1 + math.random() * 4)
	end

	self.running = false
	self._run_thread = nil
end

-- starts `run` on a new thread and returns right away
function gateway.connect(self: gateway)
	if self.running then
		return
	end
	self._run_thread = self.platform.spawn(function()
		local ok, err = pcall(gateway.run, self)
		if not ok then
			emit(self, "error", `gateway run loop crashed: {err}`)
		end
	end)
end

-- closes the connection and stops reconnecting. the session is discarded.
function gateway.disconnect(self: gateway)
	self.running = false
	stop_heartbeat(self)
	close_socket(self, 1000, false)
	reset_session(self)
end

-- updates the bot presence. `presence` is { status, activities, afk, since }
function gateway.update_presence(self: gateway, presence: { [string]: any })
	local data = {
		since = presence.since or json.null,
		activities = presence.activities or {},
		status = presence.status or "online",
		afk = presence.afk or false,
	}
	self.presence = data
	if self._socket then
		gateway.send(self, opcodes.presence_update, data)
	end
end

-- asks for guild members, results arrive as guild_members_chunk events
function gateway.request_guild_members(self: gateway, data: { [string]: any })
	gateway.send(self, opcodes.request_guild_members, data)
end

-- joins, moves or leaves a voice channel (channel_id = nil leaves)
function gateway.update_voice_state(
	self: gateway,
	guild_id: string,
	channel_id: string?,
	self_mute: boolean?,
	self_deaf: boolean?
)
	gateway.send(self, opcodes.voice_state_update, {
		guild_id = guild_id,
		channel_id = if channel_id then channel_id else json.null,
		self_mute = self_mute or false,
		self_deaf = self_deaf or false,
	})
end

return gateway
