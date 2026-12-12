--[[
	run.luau
	test suite, no network or token needed.

		lune run tests/run.luau
	or
		luau tests/run.luau
]]

local discord = require("../discord")
local fake_platform = require("./fake_platform")

local json = discord.json

local passed = 0
local failed = 0
local current_group = ""

local function group(name: string)
	current_group = name
	print(`\n{name}`)
end

local function test(name: string, callback: () -> ())
	local ok, err = pcall(callback)
	if ok then
		passed += 1
		print(`  ok   {name}`)
	else
		failed += 1
		print(`  FAIL {name}\n       {err}`)
	end
end

local function format_value(value: any): string
	if type(value) == "string" then
		return string.format("%q", value)
	end
	return tostring(value)
end

local function expect_equal(actual: any, expected: any, label: string?)
	if actual ~= expected then
		error(`{label or "value"}: expected {format_value(expected)}, got {format_value(actual)}`, 2)
	end
end

local function expect_true(value: any, label: string?)
	if not value then
		error(`{label or "condition"} was not true`, 2)
	end
end

local function expect_error(callback: () -> (), pattern: string?): any
	local ok, err = pcall(callback)
	if ok then
		error("expected an error, got none", 2)
	end
	if pattern and not string.find(tostring(err), pattern, 1, true) then
		error(`error '{err}' does not contain '{pattern}'`, 2)
	end
	return err
end

local function decode_sent(socket: fake_platform.fake_socket, index: number): any
	local message = socket.sent[index]
	if message == nil then
		error(`no message sent at index {index} (sent {#socket.sent})`, 2)
	end
	return json.decode(message)
end

local function payload(op: number, d: any, s: number?, t: string?): string
	return json.encode({ op = op, d = if d == nil then json.null else d, s = s, t = t })
end

local function new_client(extra: { [string]: any }?)
	local fake = fake_platform.new()
	local options = { token = "test_token", platform = fake.platform }
	if extra then
		for key, value in extra do
			options[key] = value
		end
	end
	local client = discord.create_client(options :: any)
	return client, fake
end

-- json

group("json")

test("encodes primitives and sorted objects", function()
	expect_equal(json.encode({ b = 1, a = "x", c = true }), '{"a":"x","b":1,"c":true}')
	expect_equal(json.encode({ 1, 2, 3 }), "[1,2,3]")
	expect_equal(json.encode(1.5), "1.5")
	expect_equal(json.encode(json.null), "null")
end)

test("encodes empty tables as arrays unless marked", function()
	expect_equal(json.encode({}), "[]")
	expect_equal(json.encode(json.object()), "{}")
	expect_equal(json.encode({ list = {} }), '{"list":[]}')
end)

test("escapes strings", function()
	expect_equal(json.encode('a"b\\c\n\t'), '"a\\"b\\\\c\\n\\t"')
	expect_equal(json.encode("\1"), '"\\u0001"')
	expect_equal(json.encode("héllo"), '"héllo"')
end)

test("decodes nested values", function()
	local value = json.decode('{"a":[1,2,{"b":null,"c":false}],"d":"x","e":-1.5e2}')
	expect_equal(value.a[1], 1)
	expect_equal(value.a[3].c, false)
	expect_equal(value.a[3].b, nil)
	expect_equal(value.d, "x")
	expect_equal(value.e, -150)
end)

test("decodes unicode escapes and surrogate pairs", function()
	expect_equal(json.decode('"\\u00e9"'), "é")
	expect_equal(json.decode('"\\ud83d\\ude00"'), "😀")
	expect_equal(json.decode('"a\\/b\\nc"'), "a/b\nc")
end)

test("round trips", function()
	local original = { name = "bot", list = { 1, "two", { three = 3 } }, nested = { deep = { yes = true } } }
	local decoded = json.decode(json.encode(original))
	expect_equal(decoded.name, "bot")
	expect_equal(decoded.list[2], "two")
	expect_equal(decoded.list[3].three, 3)
	expect_equal(decoded.nested.deep.yes, true)
end)

test("rejects invalid json", function()
	expect_error(function()
		json.decode("{")
	end, "json decode error")
	expect_error(function()
		json.decode('{"a":1} x')
	end, "trailing")
	expect_error(function()
		json.decode("[1,]")
	end, "json decode error")
end)

test("rejects circular tables", function()
	local value = {}
	value.self = value
	expect_error(function()
		json.encode(value)
	end, "circular")
end)

-- intents and permissions

group("intents / permissions")

test("resolves intent names", function()
	local value = discord.intents.resolve({ "guilds", "guild_messages", "message_content" })
	expect_equal(value, 1 + 512 + 32768)
	expect_true(discord.intents.has(value, "guild_messages"))
	expect_true(not discord.intents.has(value, "guild_members"))
end)

test("default intents exclude privileged ones", function()
	local value = discord.intents.default
	expect_true(not discord.intents.has(value, "message_content"))
	expect_true(not discord.intents.has(value, "guild_members"))
	expect_true(discord.intents.has(value, "guilds"))
	expect_true(discord.intents.has(discord.intents.all, "message_content"))
end)

test("unknown intent errors", function()
	expect_error(function()
		discord.intents.resolve({ "not_real" })
	end, "unknown intent")
end)

test("resolves permissions past 32 bits", function()
	local permissions = discord.permissions
	expect_equal(permissions.resolve({ "send_messages", "embed_links" }), "18432")
	expect_equal(permissions.resolve({ "use_external_apps" }), "1125899906842624")
	expect_true(permissions.has("1125899906842624", "use_external_apps"))
	expect_true(not permissions.has("18432", "ban_members"))
	expect_true(permissions.has("8", "ban_members"), "administrator implies all")
	expect_true(not permissions.has("8", "ban_members", true))
end)

test("adds, removes and lists permissions", function()
	local permissions = discord.permissions
	local value = permissions.add("0", { "kick_members", "ban_members" })
	expect_equal(value, "6")
	expect_equal(permissions.remove(value, { "kick_members" }), "4")
	local names = permissions.to_names("6")
	expect_equal(#names, 2)
	expect_equal(names[1], "ban_members")
end)

-- util

group("util")

test("url encodes", function()
	expect_equal(discord.util.url_encode("a b/é~"), "a%20b%2F%C3%A9~")
end)

test("builds query strings", function()
	expect_equal(discord.util.build_query({ limit = 10, after = "5" }), "?after=5&limit=10")
	expect_equal(discord.util.build_query({}), "")
	expect_equal(discord.util.build_query(nil), "")
	expect_equal(discord.util.build_query({ a = true, b = nil }), "?a=true")
end)

test("reads snowflake timestamps", function()
	expect_equal(discord.util.snowflake_timestamp_ms("175928847299117063"), 1462015105796)
end)

test("encodes emojis", function()
	expect_equal(discord.util.encode_emoji("<:blob:123>"), "blob%3A123")
	expect_equal(discord.util.encode_emoji("👍"), "%F0%9F%91%8D")
	expect_equal(discord.util.encode_emoji({ name = "x", id = "1" }), "x%3A1")
end)

test("formats mentions and colors", function()
	expect_equal(discord.util.user_mention("1"), "<@1>")
	expect_equal(discord.util.timestamp(10.7, "R"), "<t:10:R>")
	expect_equal(discord.util.parse_color("#ff0000"), 16711680)
	expect_equal(discord.util.escape_markdown("*hi*"), "\\*hi\\*")
end)

-- builders

group("builders")

test("embed builder", function()
	local embed = discord.embed
		.new()
		:set_title("title")
		:set_description("desc")
		:set_color("#00ff00")
		:add_field("a", "b", true)
		:set_footer("foot")
	local data = embed:to_table()
	expect_equal(data.title, "title")
	expect_equal(data.color, 65280)
	expect_equal(data.fields[1].inline, true)
	expect_equal(data.footer.text, "foot")
end)

test("embed timestamp is iso 8601", function()
	local data = discord.embed.new():set_timestamp(0):to_table()
	expect_equal(data.timestamp, "1970-01-01T00:00:00Z")
end)

test("command builder", function()
	local command = discord.command
		.new("echo", "repeats text")
		:add_string_option("text", "what to say", { required = true })
		:add_boolean_option("hidden", "hide it")
	local data = command:to_table()
	expect_equal(data.name, "echo")
	expect_equal(data.type, 1)
	expect_equal(#data.options, 2)
	expect_equal(data.options[1].type, 3)
	expect_equal(data.options[1].required, true)
	expect_equal(data.options[2].type, 5)
end)

test("command builder sub commands", function()
	local command = discord.command.new("config", "settings"):add_sub_command("set", "set a value", function(sub)
		sub:add_string_option("key", "the key")
	end)
	local data = command:to_table()
	expect_equal(data.options[1].type, 1)
	expect_equal(data.options[1].options[1].name, "key")
end)

test("command names are validated", function()
	expect_error(function()
		discord.command.new("Bad Name", "x")
	end, "invalid command")
end)

test("reads interaction options", function()
	local interaction = {
		data = {
			options = {
				{ type = 1, name = "set", options = { { type = 3, name = "key", value = "color" } } },
			},
		},
	}
	expect_equal(discord.command.get_option(interaction, "key"), "color")
	expect_equal(discord.command.get_option(interaction, "missing"), nil)
	local sub = discord.command.get_sub_command(interaction)
	expect_equal(sub, "set")
end)

test("components", function()
	local components = discord.components
	local link = components.button({ label = "docs", url = "https://example.com" })
	expect_equal(link.style, 5)
	local danger = components.button({ label = "no", custom_id = "no", style = "danger", emoji = "👎" })
	expect_equal(danger.style, 4)
	expect_equal(danger.emoji.name, "👎")
	local row = components.action_row({ link, danger })
	expect_equal(row.type, 1)
	local modal = components.modal("m", "title", { components.text_input({ custom_id = "t", label = "l" }) })
	expect_equal(modal.components[1].type, 1)
	expect_equal(modal.components[1].components[1].style, 1)
end)

test("reads modal values", function()
	local values = discord.components.get_modal_values({
		data = { components = { { type = 1, components = { { type = 4, custom_id = "name", value = "meow" } } } } },
	})
	expect_equal(values.name, "meow")
end)

-- rest

group("rest")

test("route keys keep the major parameter", function()
	local route_key = discord.rest.route_key
	expect_equal(
		route_key("GET", "/channels/123/messages/456"),
		"GET /channels/:id/messages/:id [channels/123]"
	)
	expect_equal(route_key("POST", "/webhooks/1/secret_token?wait=true"), "POST /webhooks/:id/:token [webhooks/1]")
	expect_equal(
		route_key("PUT", "/channels/1/messages/2/reactions/%F0%9F%91%8D/@me"),
		"PUT /channels/:id/messages/:id/reactions/:reaction [channels/1]"
	)
	expect_equal(
		route_key("DELETE", "/channels/1/messages/2"),
		"DELETE /channels/:id/messages/:id [channels/1] delete"
	)
end)

test("sends json with auth headers", function()
	local client, fake = new_client()
	fake.queue_response(200, '{"id":"99","content":"hi"}')
	local message = client:create_message("123", "hi")
	expect_equal(message.id, "99")

	local request = fake.requests[1]
	expect_equal(request.method, "POST")
	expect_equal(request.url, "https://discord.com/api/v10/channels/123/messages")
	expect_equal(request.headers["Authorization"], "Bot test_token")
	expect_equal(request.headers["Content-Type"], "application/json")
	expect_true(string.find(request.headers["User-Agent"], "DiscordBot", 1, true) ~= nil, "user agent")
	expect_equal(request.body, '{"content":"hi"}')
end)

test("does not double the bot prefix", function()
	local fake = fake_platform.new()
	local client = discord.create_client({ token = "Bot abc", platform = fake.platform } :: any)
	fake.queue_response(200, '{"id":"1"}')
	client:get_current_user()
	expect_equal(fake.requests[1].headers["Authorization"], "Bot abc")
end)

test("returns nil for 204", function()
	local client, fake = new_client()
	fake.queue_response(204)
	expect_equal(client:delete_message("1", "2", "cleanup"), nil)
	expect_equal(fake.requests[1].headers["X-Audit-Log-Reason"], "cleanup")
end)

test("encodes audit log reasons", function()
	local client, fake = new_client()
	fake.queue_response(204)
	client:remove_guild_member("1", "2", "spam & ads")
	expect_equal(fake.requests[1].headers["X-Audit-Log-Reason"], "spam%20%26%20ads")
end)

test("raises discord errors", function()
	local client, fake = new_client()
	fake.queue_response(404, '{"message":"Unknown Message","code":10008}')
	local err = expect_error(function()
		client:get_channel_message("1", "2")
	end)
	expect_true(discord.rest.is_discord_error(err), "is discord error")
	expect_equal(err.status, 404)
	expect_equal(err.code, 10008)
	expect_true(string.find(tostring(err), "Unknown Message", 1, true) ~= nil, "readable message")
end)

test("retries after 429", function()
	local client, fake = new_client()
	fake.queue_response(429, '{"message":"rate limited","retry_after":1.5,"global":false}')
	fake.queue_response(200, '{"id":"1"}')
	local result = client:get_channel("1")
	expect_equal(result.id, "1")
	expect_equal(#fake.requests, 2)
	expect_true(fake.waits[1] >= 1.5 and fake.waits[1] < 1.7, `waited {fake.waits[1]}`)
end)

test("global 429 blocks every route", function()
	local client, fake = new_client()
	fake.queue_response(429, '{"message":"global","retry_after":3,"global":true}', { ["x-ratelimit-global"] = "true" })
	fake.queue_response(200, '{"id":"1"}')
	client:get_channel("1")
	expect_true(client.rest._global_reset_at > fake.now - 0.01, "global reset recorded")
end)

test("waits for an exhausted bucket", function()
	local client, fake = new_client()
	fake.queue_response(200, '{"id":"1"}', {
		["x-ratelimit-bucket"] = "abc",
		["x-ratelimit-remaining"] = "0",
		["x-ratelimit-reset-after"] = "2",
	})
	fake.queue_response(200, '{"id":"2"}')
	client:create_message("1", "a")
	expect_equal(#fake.waits, 0)
	client:create_message("1", "b")
	expect_equal(#fake.waits, 1)
	expect_true(fake.waits[1] > 1.9 and fake.waits[1] < 2.2, `waited {fake.waits[1]}`)
end)

test("retries server errors", function()
	local client, fake = new_client()
	fake.queue_response(502, "bad gateway", { ["content-type"] = "text/plain" })
	fake.queue_response(200, '{"id":"1"}')
	local result = client:get_guild("1")
	expect_equal(result.id, "1")
	expect_equal(#fake.requests, 2)
end)

test("gives up after max retries", function()
	local client, fake = new_client({ max_retries = 1 })
	fake.queue_response(500, '{"message":"oops"}')
	fake.queue_response(500, '{"message":"oops"}')
	local err = expect_error(function()
		client:get_guild("1")
	end)
	expect_equal(err.status, 500)
	expect_equal(#fake.requests, 2)
end)

test("sends files as multipart", function()
	local client, fake = new_client()
	fake.queue_response(200, '{"id":"1"}')
	client:create_message("1", {
		content = "file",
		files = { { name = "hello.txt", data = "hello world", content_type = "text/plain" } },
	})
	local request = fake.requests[1]
	local content_type = request.headers["Content-Type"]
	expect_true(string.find(content_type, "multipart/form-data; boundary=", 1, true) ~= nil, "multipart header")
	expect_true(string.find(request.body, 'name="payload_json"', 1, true) ~= nil, "payload_json part")
	expect_true(string.find(request.body, 'name="files[0]"; filename="hello.txt"', 1, true) ~= nil, "file part")
	expect_true(string.find(request.body, "hello world", 1, true) ~= nil, "file data")
	expect_true(string.find(request.body, '"filename":"hello.txt"', 1, true) ~= nil, "attachments metadata")
end)

test("converts embed builders in messages", function()
	local client, fake = new_client()
	fake.queue_response(200, '{"id":"1"}')
	client:create_message("1", { embeds = { discord.embed.new():set_title("t") } })
	local body = json.decode(fake.requests[1].body)
	expect_equal(body.embeds[1].title, "t")
end)

test("replies with a message reference", function()
	local client, fake = new_client()
	fake.queue_response(200, '{"id":"2"}')
	client:reply({ id = "10", channel_id = "20" }, "pong", false)
	local request = fake.requests[1]
	expect_equal(request.url, "https://discord.com/api/v10/channels/20/messages")
	local body = json.decode(request.body)
	expect_equal(body.message_reference.message_id, "10")
	expect_equal(body.allowed_mentions.replied_user, false)
end)

test("reaction urls encode the emoji", function()
	local client, fake = new_client()
	fake.queue_response(204)
	client:create_reaction("1", "2", "👍")
	expect_equal(fake.requests[1].url, "https://discord.com/api/v10/channels/1/messages/2/reactions/%F0%9F%91%8D/@me")
	expect_equal(fake.requests[1].method, "PUT")
end)

test("interaction replies skip bot auth", function()
	local client, fake = new_client()
	fake.queue_response(204)
	client:reply_interaction({ id = "5", token = "tok" }, { content = "hi", ephemeral = true })
	local request = fake.requests[1]
	expect_equal(request.url, "https://discord.com/api/v10/interactions/5/tok/callback")
	expect_equal(request.headers["Authorization"], nil)
	local body = json.decode(request.body)
	expect_equal(body.type, 4)
	expect_equal(body.data.content, "hi")
	expect_equal(body.data.flags, 64)
	expect_equal(body.data.ephemeral, nil)
end)

test("execute webhook waits by default", function()
	local client, fake = new_client()
	fake.queue_response(200, '{"id":"1"}')
	client:execute_webhook("1", "tok", "hello")
	expect_equal(fake.requests[1].url, "https://discord.com/api/v10/webhooks/1/tok?wait=true")
end)

test("application commands need an application id", function()
	local client, fake = new_client()
	expect_error(function()
		client:get_global_application_commands()
	end, "application id unknown")
	client.application_id = "777"
	fake.queue_response(200, "[]")
	client:bulk_overwrite_global_application_commands({ discord.command.new("ping", "pong") })
	local request = fake.requests[1]
	expect_equal(request.method, "PUT")
	expect_equal(request.url, "https://discord.com/api/v10/applications/777/commands")
	local body = json.decode(request.body)
	expect_equal(body[1].name, "ping")
end)

-- gateway

group("gateway")

local function new_gateway(fake: any, dispatched: { any }?, events: { any }?)
	return discord.gateway.new({
		token = "Bot test_token",
		intents = 513,
		platform = fake.platform,
		on_dispatch = function(name, data)
			if dispatched then
				table.insert(dispatched, { name = name, data = data })
			end
		end,
		on_event = function(name, ...)
			if events then
				table.insert(events, { name = name, args = { ... } })
			end
		end,
	})
end

test("builds gateway urls", function()
	expect_equal(discord.gateway.build_url("wss://gateway.discord.gg"), "wss://gateway.discord.gg/?v=10&encoding=json")
	expect_equal(discord.gateway.build_url("wss://a.discord.gg/"), "wss://a.discord.gg/?v=10&encoding=json")
end)

test("identifies after hello and heartbeats", function()
	local fake = fake_platform.new()
	local socket = fake.queue_socket({})
	local gateway = new_gateway(fake)
	gateway._socket = fake.platform.websocket_connect("wss://x")

	gateway:handle_payload({ op = 10, d = { heartbeat_interval = 41250 } })
	expect_equal(gateway.heartbeat_interval, 41.25)

	local identify = decode_sent(socket, 1)
	expect_equal(identify.op, 2)
	expect_equal(identify.d.token, "test_token")
	expect_equal(identify.d.intents, 513)
	expect_equal(identify.d.properties.browser, "luau-discord")

	-- heartbeat thread is parked on its jittered first wait
	expect_equal(#fake.parked, 1)
	fake.step()
	local heartbeat = decode_sent(socket, 2)
	expect_equal(heartbeat.op, 1)

	-- ack measures latency
	fake.now += 0.05
	gateway:handle_payload({ op = 11 })
	expect_true(gateway.latency ~= nil and gateway.latency >= 0, "latency recorded")
end)

test("closes zombie connections", function()
	local fake = fake_platform.new()
	local socket = fake.queue_socket({})
	local gateway = new_gateway(fake)
	gateway._socket = fake.platform.websocket_connect("wss://x")
	gateway:handle_payload({ op = 10, d = { heartbeat_interval = 1000 } })
	fake.step() -- first heartbeat
	fake.step() -- no ack arrived
	expect_true(socket.closed, "socket closed")
	expect_equal(socket.client_close_code, 4000)
end)

test("tracks ready and sequence, resumes on next hello", function()
	local fake = fake_platform.new()
	local socket = fake.queue_socket({})
	local dispatched = {}
	local gateway = new_gateway(fake, dispatched)
	gateway._socket = fake.platform.websocket_connect("wss://x")

	gateway:handle_payload({
		op = 0,
		s = 1,
		t = "READY",
		d = { session_id = "abc", resume_gateway_url = "wss://resume.discord.gg", user = { id = "1" } },
	})
	gateway:handle_payload({ op = 0, s = 2, t = "MESSAGE_CREATE", d = { id = "m" } })

	expect_equal(gateway.session_id, "abc")
	expect_equal(gateway.sequence, 2)
	expect_equal(gateway.resume_url, "wss://resume.discord.gg")
	expect_equal(#dispatched, 2)
	expect_equal(dispatched[2].name, "MESSAGE_CREATE")

	gateway:handle_payload({ op = 10, d = { heartbeat_interval = 1000 } })
	local resume = decode_sent(socket, 1)
	expect_equal(resume.op, 6)
	expect_equal(resume.d.session_id, "abc")
	expect_equal(resume.d.seq, 2)
end)

test("answers heartbeat requests and reconnect requests", function()
	local fake = fake_platform.new()
	local socket = fake.queue_socket({})
	local gateway = new_gateway(fake)
	gateway._socket = fake.platform.websocket_connect("wss://x")
	gateway.sequence = 5

	gateway:handle_payload({ op = 1 })
	local heartbeat = decode_sent(socket, 1)
	expect_equal(heartbeat.op, 1)
	expect_equal(heartbeat.d, 5)

	gateway:handle_payload({ op = 7 })
	expect_equal(socket.client_close_code, 4000)
	expect_equal(gateway._resume_on_close, true)
end)

test("invalid session resets the session", function()
	local fake = fake_platform.new()
	fake.queue_socket({})
	local gateway = new_gateway(fake)
	gateway._socket = fake.platform.websocket_connect("wss://x")
	gateway.session_id = "abc"
	gateway.sequence = 3
	gateway:handle_payload({ op = 9, d = false })
	expect_equal(gateway.session_id, nil)
	expect_equal(gateway.sequence, nil)
end)

test("run loop resumes after a drop and stops on fatal codes", function()
	local fake = fake_platform.new()
	local first = fake.queue_socket({
		payload(10, { heartbeat_interval = 1000 }),
		payload(0, { session_id = "s1", resume_gateway_url = "wss://resume.discord.gg" }, 1, "READY"),
	}, 1006)
	local second = fake.queue_socket({ payload(10, { heartbeat_interval = 1000 }) }, 4004)

	local events = {}
	local gateway = new_gateway(fake, nil, events)
	gateway:run()

	expect_equal(#fake.connected_urls, 2)
	expect_equal(fake.connected_urls[1], "wss://gateway.discord.gg/?v=10&encoding=json")
	expect_equal(fake.connected_urls[2], "wss://resume.discord.gg/?v=10&encoding=json")
	expect_equal(decode_sent(first, 1).op, 2, "identify on first socket")
	expect_equal(decode_sent(second, 1).op, 6, "resume on second socket")
	expect_equal(gateway.running, false)

	local fatal = nil
	for _, event in events do
		if event.name == "fatal" then
			fatal = event.args[1]
		end
	end
	expect_true(fatal ~= nil and string.find(fatal, "4004", 1, true) ~= nil, "fatal event for 4004")
end)

test("session timeout codes force a fresh identify", function()
	local fake = fake_platform.new()
	fake.queue_socket({
		payload(10, { heartbeat_interval = 1000 }),
		payload(0, { session_id = "s1", resume_gateway_url = "wss://resume.discord.gg" }, 1, "READY"),
	}, 4009)
	local second = fake.queue_socket({ payload(10, { heartbeat_interval = 1000 }) }, 4004)
	local gateway = new_gateway(fake)
	gateway:run()
	expect_equal(fake.connected_urls[2], "wss://gateway.discord.gg/?v=10&encoding=json")
	expect_equal(decode_sent(second, 1).op, 2, "identify again")
end)

test("presence updates are sent", function()
	local fake = fake_platform.new()
	local socket = fake.queue_socket({})
	local gateway = new_gateway(fake)
	gateway._socket = fake.platform.websocket_connect("wss://x")
	gateway:update_presence({ status = "idle", activities = { { name = "luau", type = 0 } } })
	local sent = decode_sent(socket, 1)
	expect_equal(sent.op, 3)
	expect_equal(sent.d.status, "idle")
	expect_equal(sent.d.since, nil)
	expect_equal(sent.d.activities[1].name, "luau")
end)

-- client

group("client")

test("caches ready, guilds and channels", function()
	local client = new_client()
	client.gateway:handle_payload({
		op = 0,
		s = 1,
		t = "READY",
		d = { session_id = "s", user = { id = "1", username = "bot" }, application = { id = "app" }, guilds = { { id = "g", unavailable = true } } },
	})
	expect_equal(client.user.username, "bot")
	expect_equal(client.application_id, "app")
	expect_equal(client.guilds.g.unavailable, true)

	client.gateway:handle_payload({
		op = 0,
		s = 2,
		t = "GUILD_CREATE",
		d = { id = "g", name = "server", channels = { { id = "c", name = "general" } } },
	})
	expect_equal(client:get_cached_guild("g").name, "server")
	expect_equal(client:get_cached_channel("c").guild_id, "g")

	client.gateway:handle_payload({ op = 0, s = 3, t = "CHANNEL_DELETE", d = { id = "c", guild_id = "g" } })
	expect_equal(client:get_cached_channel("c"), nil)

	client.gateway:handle_payload({ op = 0, s = 4, t = "GUILD_DELETE", d = { id = "g" } })
	expect_equal(client:get_cached_guild("g"), nil)
end)

test("emits lowercase events", function()
	local client = new_client()
	local received = nil
	local count = 0
	client:on("message_create", function(message)
		received = message
	end)
	client:once("MESSAGE_CREATE", function()
		count += 1
	end)
	for index = 1, 2 do
		client.gateway:handle_payload({ op = 0, s = index, t = "MESSAGE_CREATE", d = { id = tostring(index), content = "hi" } })
	end
	expect_equal(received.id, "2")
	expect_equal(count, 1, "once fires once")
end)

test("off removes listeners", function()
	local client = new_client()
	local count = 0
	local function listener()
		count += 1
	end
	client:on("typing_start", listener)
	client:off("typing_start", listener)
	client.gateway:handle_payload({ op = 0, s = 1, t = "TYPING_START", d = {} })
	expect_equal(count, 0)
end)

test("routes commands, components and modals", function()
	local client = new_client()
	local seen = {}
	client:on_command("ping", function(interaction)
		table.insert(seen, "command:" .. interaction.id)
	end)
	client:on_component("vote_", function(interaction)
		table.insert(seen, "component:" .. interaction.data.custom_id)
	end, true)
	client:on_modal("feedback", function()
		table.insert(seen, "modal")
	end)

	local function interaction(kind, data, id)
		client.gateway:handle_payload({ op = 0, s = 1, t = "INTERACTION_CREATE", d = { id = id, type = kind, data = data } })
	end
	interaction(2, { name = "ping" }, "1")
	interaction(3, { custom_id = "vote_yes" }, "2")
	interaction(5, { custom_id = "feedback" }, "3")
	interaction(2, { name = "unknown" }, "4")

	expect_equal(#seen, 3)
	expect_equal(seen[1], "command:1")
	expect_equal(seen[2], "component:vote_yes")
	expect_equal(seen[3], "modal")
end)

test("wait_for resumes with event data", function()
	local client, fake = new_client()
	local result = nil
	fake.platform.spawn(function()
		result = client:wait_for("message_create", nil, function(message)
			return message.content == "yes"
		end)
	end)
	client.gateway:handle_payload({ op = 0, s = 1, t = "MESSAGE_CREATE", d = { content = "no" } })
	expect_equal(result, nil)
	client.gateway:handle_payload({ op = 0, s = 2, t = "MESSAGE_CREATE", d = { content = "yes" } })
	expect_equal(result and result.content, "yes")
end)

test("login fetches the gateway url and connects", function()
	local client, fake = new_client()
	fake.queue_response(200, '{"url":"wss://custom.discord.gg","shards":1}')
	fake.queue_socket({}, 4004)
	local fatal = nil
	client:on("fatal", function(message)
		fatal = message
	end)
	client:login()
	expect_equal(fake.connected_urls[1], "wss://custom.discord.gg/?v=10&encoding=json")
	expect_true(fatal ~= nil, "fatal emitted for 4004")
end)

test("login rejects bad tokens", function()
	local client, fake = new_client()
	fake.queue_response(401, '{"message":"401: Unauthorized","code":0}')
	expect_error(function()
		client:login()
	end, "invalid bot token")
end)

test("avatar urls", function()
	local client = new_client()
	expect_equal(
		client:avatar_url({ id = "1", avatar = "a_abc" }, 64),
		"https://cdn.discordapp.com/avatars/1/a_abc.gif?size=64"
	)
	local default = client:avatar_url({ id = "175928847299117063" })
	expect_true(string.find(default, "/embed/avatars/", 1, true) ~= nil, "default avatar")
end)

print(`\n{passed} passed, {failed} failed`)
if failed > 0 then
	error(`{failed} test(s) failed`, 0)
end
