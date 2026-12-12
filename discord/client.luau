--[[
	client.luau
	the main bot client: rest + gateway + events + a small cache.

		local client = discord.create_client({
			token = "...",
			intents = { "guilds", "guild_messages", "message_content" },
		})

		client:on("message_create", function(message)
			if message.content == "!ping" then
				client:reply(message, "pong")
			end
		end)

		client:login()

	every rest endpoint from api.luau is available as a method, for example
	`client:create_message(channel_id, "hi")` or `client:get_guild(guild_id)`.
]]

local api = require("./api")
local constants = require("./constants")
local emitter_module = require("./emitter")
local gateway_module = require("./gateway")
local intents_module = require("./intents")
local platform_module = require("./platform")
local rest_module = require("./rest")
local util = require("./util")

type platform = platform_module.platform

export type client_options = {
	token: string,
	-- number, intent name, or list of intent names. defaults to every non-privileged intent
	intents: (number | string | { string | number })?,
	platform: platform?,
	-- initial presence: { status = "online", activities = { { name = "...", type = 0 } } }
	presence: { [string]: any }?,
	-- { shard_id, shard_count }
	shard: { number }?,
	-- keep guilds and channels in `client.guilds` / `client.channels` (default true)
	cache: boolean?,
	api_base: string?,
	gateway_url: string?,
	max_retries: number?,
	max_reconnect_attempts: number?,
	large_threshold: number?,
}

type handler = (...any) -> ()

local client = {}
client.__index = client

-- install every endpoint as a method
for name, fn in api do
	if string.sub(name, 1, 1) ~= "_" then
		client[name] = fn
	end
end

export type client = typeof(setmetatable(
	{} :: {
		token: string,
		intents: number,
		platform: platform,
		rest: rest_module.rest,
		gateway: gateway_module.gateway,
		events: emitter_module.emitter,
		cache_enabled: boolean,
		user: any?,
		application_id: string?,
		guilds: { [string]: any },
		channels: { [string]: any },
		_command_handlers: { [string]: handler },
		_component_handlers: { { key: string, prefix: boolean, callback: handler } },
		_modal_handlers: { { key: string, prefix: boolean, callback: handler } },
	},
	client
)) & typeof(api)

local function log_unhandled(kind: string, message: any)
	print(`[{constants.library_name}] {kind}: {message}`)
end

local function emit(self: any, name: string, ...: any)
	self.events:emit(name, ...)
end

local function cache_channel(self: any, channel: any, guild_id: string?)
	if not self.cache_enabled or type(channel) ~= "table" or channel.id == nil then
		return
	end
	if guild_id and channel.guild_id == nil then
		channel.guild_id = guild_id
	end
	self.channels[channel.id] = channel
end

local function update_cache(self: any, name: string, data: any)
	if name == "READY" then
		self.user = data.user
		if data.application then
			self.application_id = data.application.id
		end
		if self.cache_enabled then
			for _, guild in data.guilds or {} do
				self.guilds[guild.id] = guild
			end
		end
		return
	elseif name == "USER_UPDATE" then
		self.user = data
		return
	end

	if not self.cache_enabled then
		return
	end

	if name == "GUILD_CREATE" then
		self.guilds[data.id] = data
		for _, channel in data.channels or {} do
			cache_channel(self, channel, data.id)
		end
		for _, thread in data.threads or {} do
			cache_channel(self, thread, data.id)
		end
	elseif name == "GUILD_UPDATE" then
		local existing = self.guilds[data.id]
		if existing then
			for key, value in data do
				existing[key] = value
			end
		else
			self.guilds[data.id] = data
		end
	elseif name == "GUILD_DELETE" then
		if data.unavailable then
			local existing = self.guilds[data.id]
			if existing then
				existing.unavailable = true
			end
		else
			self.guilds[data.id] = nil
			for channel_id, channel in self.channels do
				if channel.guild_id == data.id then
					self.channels[channel_id] = nil
				end
			end
		end
	elseif name == "CHANNEL_CREATE" or name == "CHANNEL_UPDATE" or name == "THREAD_CREATE" or name == "THREAD_UPDATE" then
		cache_channel(self, data, data.guild_id)
	elseif name == "CHANNEL_DELETE" or name == "THREAD_DELETE" then
		self.channels[data.id] = nil
	end
end

local function find_handler(list: { { key: string, prefix: boolean, callback: handler } }, custom_id: string): handler?
	for _, entry in list do
		if entry.key == custom_id then
			return entry.callback
		end
	end
	for _, entry in list do
		if entry.prefix and string.sub(custom_id, 1, #entry.key) == entry.key then
			return entry.callback
		end
	end
	return nil
end

local function route_interaction(self: any, interaction: any)
	local kind = interaction.type
	local interaction_type = constants.interaction_type
	local callback: handler? = nil

	if kind == interaction_type.application_command or kind == interaction_type.application_command_autocomplete then
		local data = interaction.data or {}
		callback = self._command_handlers[data.name or ""]
	elseif kind == interaction_type.message_component then
		callback = find_handler(self._component_handlers, (interaction.data or {}).custom_id or "")
	elseif kind == interaction_type.modal_submit then
		callback = find_handler(self._modal_handlers, (interaction.data or {}).custom_id or "")
	end

	if callback then
		self.platform.spawn(function()
			local ok, err = pcall(callback, interaction)
			if not ok then
				if self.events:listener_count("error") > 0 then
					emit(self, "error", err)
				else
					log_unhandled("interaction handler error", err)
				end
			end
		end)
	end
end

local function on_dispatch(self: any, name: string, data: any)
	update_cache(self, name, data)

	if name == "INTERACTION_CREATE" then
		route_interaction(self, data)
	end

	emit(self, "dispatch", name, data)
	emit(self, string.lower(name), data)
end

local function on_gateway_event(self: any, name: string, ...: any)
	if name == "error" or name == "fatal" then
		if self.events:listener_count(name) == 0 then
			log_unhandled(name, (...))
		end
	end
	emit(self, name, ...)
end

-- creates a new client, see `client_options`
function client.new(options: client_options): client
	assert(type(options) == "table", "create_client: options table is required")
	assert(type(options.token) == "string" and #options.token > 0, "create_client: token is required")

	local resolved_platform = platform_module.resolve(options.platform)
	local resolved_intents = if options.intents ~= nil
		then intents_module.resolve(options.intents :: any)
		else intents_module.default

	local self: any = setmetatable({
		token = options.token,
		intents = resolved_intents,
		platform = resolved_platform,
		events = emitter_module.new(function(callback, ...)
			resolved_platform.spawn(callback, ...)
		end),
		cache_enabled = options.cache ~= false,
		user = nil,
		application_id = nil,
		guilds = {},
		channels = {},
		_command_handlers = {},
		_component_handlers = {},
		_modal_handlers = {},
	}, client)

	self.rest = rest_module.new({
		token = options.token,
		platform = resolved_platform,
		api_base = options.api_base,
		max_retries = options.max_retries,
		on_debug = function(message)
			emit(self, "debug", message)
		end,
	})

	self.gateway = gateway_module.new({
		token = options.token,
		intents = resolved_intents,
		platform = resolved_platform,
		url = options.gateway_url,
		shard = options.shard,
		presence = options.presence,
		large_threshold = options.large_threshold,
		max_reconnect_attempts = options.max_reconnect_attempts,
		on_dispatch = function(name, data)
			on_dispatch(self, name, data)
		end,
		on_event = function(name, ...)
			on_gateway_event(self, name, ...)
		end,
	})

	return self
end

-- events

-- listens for an event. gateway events use lowercase names: "ready",
-- "message_create", "interaction_create", "guild_create", ...
-- library events: "debug", "error", "fatal", "connect", "disconnect", "reconnect", "raw", "dispatch"
function client.on(self: client, event: string, callback: handler): emitter_module.connection
	return self.events:on(string.lower(event), callback)
end

function client.once(self: client, event: string, callback: handler): emitter_module.connection
	return self.events:once(string.lower(event), callback)
end

function client.off(self: client, event: string, callback: handler?)
	self.events:off(string.lower(event), callback)
end

-- yields until `event` fires and returns its arguments. `timeout` in seconds.
function client.wait_for(self: client, event: string, timeout: number?, filter: ((...any) -> boolean)?): ...any
	local thread = coroutine.running()
	local done = false
	local connection: emitter_module.connection
	local timeout_thread: thread? = nil

	connection = self.events:on(string.lower(event), function(...)
		if done then
			return
		end
		if filter and not filter(...) then
			return
		end
		done = true
		connection:disconnect()
		if timeout_thread then
			pcall(self.platform.cancel, timeout_thread)
		end
		self.platform.spawn(thread, true, ...)
	end)

	if timeout then
		timeout_thread = self.platform.delay(timeout, function()
			if done then
				return
			end
			done = true
			connection:disconnect()
			self.platform.spawn(thread, false)
		end)
	end

	local results = table.pack(coroutine.yield())
	if not results[1] then
		error(`timed out waiting for '{event}'`, 2)
	end
	return table.unpack(results, 2, results.n)
end

-- interaction routing

-- runs `callback(interaction)` for the slash / context menu command `name`
-- (autocomplete interactions for that command are routed here too)
function client.on_command(self: client, name: string, callback: handler)
	self._command_handlers[name] = callback
end

-- runs `callback(interaction)` for components whose custom_id is `custom_id`,
-- or starts with it when `prefix` is true
function client.on_component(self: client, custom_id: string, callback: handler, prefix: boolean?)
	table.insert(self._component_handlers, { key = custom_id, prefix = prefix == true, callback = callback })
end

-- runs `callback(interaction)` for submitted modals, same matching as on_component
function client.on_modal(self: client, custom_id: string, callback: handler, prefix: boolean?)
	table.insert(self._modal_handlers, { key = custom_id, prefix = prefix == true, callback = callback })
end

-- connection

-- checks the token, then connects to the gateway in the background.
-- in lune the script keeps running while the bot is connected.
function client.login(self: client)
	local ok, info = pcall(api.get_gateway_bot, self)
	if ok then
		if type(info) == "table" and type(info.url) == "string" then
			self.gateway.url = info.url
		end
	else
		if rest_module.is_discord_error(info) and (info :: any).status == 401 then
			error("login failed: invalid bot token", 2)
		end
		emit(self, "debug", `could not fetch gateway url, using default: {info}`)
	end
	self.gateway:connect()
end

-- disconnects from the gateway and stops reconnecting
function client.disconnect(self: client)
	self.gateway:disconnect()
end

-- presence

-- presence: { status = "online" | "idle" | "dnd" | "invisible", activities = {...}, afk = false }
function client.set_presence(self: client, presence: { [string]: any })
	self.gateway:update_presence(presence)
end

-- kind: "playing" | "streaming" | "listening" | "watching" | "custom" | "competing" or a number
function client.set_activity(self: client, name: string, kind: (string | number)?, status: string?, url: string?)
	local activity_type = constants.activity_type.playing
	if type(kind) == "number" then
		activity_type = kind
	elseif type(kind) == "string" then
		activity_type = constants.activity_type[kind] or error(`unknown activity type '{kind}'`, 2)
	end

	local activity: { [string]: any } = { name = name, type = activity_type, url = url }
	if activity_type == constants.activity_type.custom then
		activity.state = name
	end

	self.gateway:update_presence({
		status = status or "online",
		activities = { activity },
	})
end

-- gateway heartbeat latency in milliseconds (nil before the first ack)
function client.get_latency(self: client): number?
	return self.gateway.latency
end

-- cache helpers

function client.get_cached_guild(self: client, guild_id: string): any?
	return self.guilds[guild_id]
end

function client.get_cached_channel(self: client, channel_id: string): any?
	return self.channels[channel_id]
end

-- utility

-- url for a user's avatar (falls back to the default avatar)
function client.avatar_url(self: client, user: { id: string, avatar: string?, discriminator: string? }, size: number?): string
	local size_query = if size then `?size={size}` else ""
	if user.avatar then
		local extension = if string.sub(user.avatar, 1, 2) == "a_" then "gif" else "png"
		return `{constants.cdn_base}/avatars/{user.id}/{user.avatar}.{extension}{size_query}`
	end
	local index
	if user.discriminator and user.discriminator ~= "0" then
		index = (tonumber(user.discriminator) or 0) % 5
	else
		index = math.floor(util.snowflake_timestamp_ms(user.id) - 1420070400000) % 6
	end
	return `{constants.cdn_base}/embed/avatars/{index}.png`
end

return client
