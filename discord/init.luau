--[[
	luau-discord
	a snake_case discord bot api wrapper for luau (runs on lune by default).

		local discord = require("./discord")

		local client = discord.create_client({
			token = process.env.discord_token,
			intents = { "guilds", "guild_messages", "message_content" },
		})

		client:on("ready", function(ready)
			print(`logged in as {ready.user.username}`)
		end)

		client:login()
]]

local client = require("@self/client")

local discord = {}

discord.version = require("@self/constants").library_version

discord.client = client
discord.rest = require("@self/rest")
discord.gateway = require("@self/gateway")
discord.platform = require("@self/platform")
discord.emitter = require("@self/emitter")

discord.constants = require("@self/constants")
discord.intents = require("@self/intents")
discord.permissions = require("@self/permissions")
discord.json = require("@self/json")
discord.util = require("@self/util")

discord.embed = require("@self/builders/embed")
discord.command = require("@self/builders/command")
discord.components = require("@self/builders/components")

export type client = client.client
export type client_options = client.client_options

-- creates a bot client, see client.luau for every option
function discord.create_client(options: client.client_options): client.client
	return client.new(options)
end

return discord
