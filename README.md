# luau-discord

a discord bot api wrapper for [luau](https://luau.org), with snake_case names everywhere.
it runs on [lune](https://lune-org.github.io) out of the box, and other runtimes can plug in through a small platform table.

- rest client with per-route rate limit buckets, global rate limits, retries and file uploads
- gateway client with heartbeats, identify, resume, reconnect and zombie connection detection
- lowercase events (`message_create`, `interaction_create`, ...)
- slash command, component and modal routing
- embed, command and component builders
- intents and permission helpers (permissions past 32 bits work)
- a pure luau json encoder / decoder, no other dependencies
- tests that run without a network or a token

## install

copy the `discord` folder into your project, then:

```luau
local discord = require("./discord")
```

## quick start

```luau
local process = require("@lune/process")
local discord = require("./discord")

local client = discord.create_client({
	token = process.env.discord_token,
	intents = { "guilds", "guild_messages", "message_content" },
})

client:on("ready", function(ready)
	print(`logged in as {ready.user.username}`)
end)

client:on("message_create", function(message)
	if message.content == "!ping" then
		client:reply(message, "pong")
	end
end)

client:login()
```

```sh
discord_token=your_token lune run bot.luau
```

`message_content` is a privileged intent. turn it on in the developer portal under bot settings.

## slash commands

```luau
local echo = discord.command
	.new("echo", "repeats your text")
	:add_string_option("text", "what to say", { required = true })

client:on("ready", function()
	client:bulk_overwrite_global_application_commands({ echo })
end)

client:on_command("echo", function(interaction)
	client:reply_interaction(interaction, {
		content = discord.command.get_option(interaction, "text"),
		ephemeral = true,
	})
end)
```

global commands can take time to appear. use `bulk_overwrite_guild_application_commands(guild_id, commands)` while testing.

other interaction helpers: `defer_interaction`, `edit_interaction_reply`, `followup_interaction`, `update_interaction_message`, `defer_update`, `show_modal`, `autocomplete_result`.

## components and modals

```luau
local components = discord.components

client:create_message(channel_id, {
	content = "are you sure?",
	components = {
		components.action_row({
			components.button({ label = "yes", custom_id = "confirm_yes", style = "success" }),
			components.button({ label = "no", custom_id = "confirm_no", style = "danger" }),
		}),
	},
})

-- `true` matches every custom_id starting with "confirm_"
client:on_component("confirm_", function(interaction)
	client:update_interaction_message(interaction, { content = "done", components = {} })
end, true)

client:on_command("feedback", function(interaction)
	client:show_modal(interaction, components.modal("feedback_modal", "feedback", {
		components.text_input({ custom_id = "text", label = "your feedback", style = "paragraph" }),
	}))
end)

client:on_modal("feedback_modal", function(interaction)
	local values = components.get_modal_values(interaction)
	client:reply_interaction(interaction, { content = `thanks: {values.text}`, ephemeral = true })
end)
```

## embeds and files

```luau
local embed = discord.embed
	.new()
	:set_title("hello")
	:set_description("world")
	:set_color("#5865f2")
	:add_field("inline field", "value", true)
	:set_timestamp()

client:create_message(channel_id, {
	embeds = { embed },
	files = { { name = "notes.txt", data = "file contents", content_type = "text/plain" } },
})
```

## rest api

every endpoint is a snake_case method on the client. for example:

| area | methods |
| --- | --- |
| messages | `create_message`, `edit_message`, `delete_message`, `bulk_delete_messages`, `get_channel_messages`, `reply`, `send_dm` |
| reactions | `create_reaction`, `delete_own_reaction`, `delete_user_reaction`, `get_reactions`, `delete_all_reactions` |
| channels | `get_channel`, `modify_channel`, `delete_channel`, `edit_channel_permissions`, `trigger_typing_indicator`, `pin_message` |
| threads | `start_thread_from_message`, `start_thread_without_message`, `join_thread`, `add_thread_member` |
| guilds | `get_guild`, `modify_guild`, `get_guild_channels`, `create_guild_channel`, `get_guild_audit_log` |
| members | `get_guild_member`, `list_guild_members`, `search_guild_members`, `modify_guild_member`, `add_guild_member_role`, `kick_member`, `timeout_member` |
| bans | `ban_member`, `unban_member`, `get_guild_bans` |
| roles | `get_guild_roles`, `create_guild_role`, `modify_guild_role`, `delete_guild_role` |
| webhooks | `create_webhook`, `execute_webhook`, `edit_webhook_message`, `delete_webhook` |
| commands | `bulk_overwrite_global_application_commands`, `create_guild_application_command`, ... |
| users | `get_current_user`, `get_user`, `create_dm`, `leave_guild` |

the full list is in [`discord/api.luau`](discord/api.luau). for anything not wrapped, call the rest client directly:

```luau
local result = client.rest:request("GET", "/guilds/123/onboarding")
```

audit log reasons go in the last `reason` argument:

```luau
client:ban_member(guild_id, user_id, { delete_message_seconds = 3600 }, "spam")
```

## errors

failed requests raise a `discord_error` table:

```luau
local ok, err = pcall(function()
	return client:get_channel_message(channel_id, "1")
end)
if not ok and discord.rest.is_discord_error(err) then
	print(err.status, err.code, err.message) -- 404 10008 Unknown Message
end
```

429 responses, 5xx responses and network errors are retried automatically.

## events

gateway events use the lowercase dispatch name: `ready`, `message_create`, `message_update`, `guild_create`, `guild_member_add`, `interaction_create`, `message_reaction_add`, and so on.

library events:

| event | arguments |
| --- | --- |
| `debug` | message |
| `error` | error |
| `fatal` | reason (the gateway stopped, for example an invalid token or disallowed intents) |
| `connect` / `disconnect` / `reconnect` | close code |
| `dispatch` | name, data (every gateway event) |
| `raw` | gateway payload |

```luau
local connection = client:on("message_create", handler)
connection:disconnect()

client:once("ready", function() end)

-- yields until a matching event, errors after the timeout
local reply = client:wait_for("message_create", 30, function(message)
	return message.author.id == user_id
end)
```

## presence

```luau
client:set_activity("with luau", "playing")         -- playing, streaming, listening, watching, custom, competing
client:set_presence({ status = "idle", activities = {} })
```

## intents and permissions

```luau
discord.intents.resolve({ "guilds", "guild_messages" })   --> 513
discord.intents.default                                    -- every non-privileged intent
discord.intents.all

discord.permissions.has(member.permissions, "ban_members")
discord.permissions.resolve({ "send_messages", "embed_links" }) --> "18432"
```

## cache

`client.guilds` and `client.channels` hold guilds and channels from `guild_create` and channel events.
turn the cache off with `cache = false` in the client options. `client.user` and `client.application_id` are set on `ready`.

## other runtimes

everything runtime-specific is in [`discord/platform.luau`](discord/platform.luau).
to use another runtime, or to mock things, pass a table with `http_request`, `websocket_connect`, `spawn`, `delay`, `wait`, `cancel`, `clock` and `time`:

```luau
local client = discord.create_client({ token = token, platform = my_platform })
```

## tests

```sh
lune run tests/run.luau
```

the tests use a fake platform ([`tests/fake_platform.luau`](tests/fake_platform.luau)) with queued http responses, scripted websockets and a manual scheduler, so they need no network access.

## layout

```
discord/
  init.luau          entry point
  client.luau        client, events, cache, interaction routing
  api.luau           rest endpoint methods
  rest.luau          http, rate limits, retries, multipart
  gateway.luau       websocket gateway
  platform.luau      lune adapter
  json.luau          json encoder / decoder
  emitter.luau       event emitter
  intents.luau
  permissions.luau
  constants.luau
  util.luau
  builders/
    embed.luau
    command.luau
    components.luau
examples/
  ping_bot.luau
tests/
  run.luau
  fake_platform.luau
```
