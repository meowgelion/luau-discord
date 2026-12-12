--[[
	ping_bot.luau
	a small example bot with a prefix command, a slash command, a button and an embed.

		discord_token=your_token lune run examples/ping_bot.luau

	enable the "message content" privileged intent in the developer portal for
	the `!ping` prefix command to see message text.
]]

local process = require("@lune/process")

local discord = require("../discord")

local token = process.env.discord_token or process.env.DISCORD_TOKEN
if token == nil or token == "" then
	error("set the discord_token environment variable")
end

local client = discord.create_client({
	token = token,
	intents = { "guilds", "guild_messages", "message_content" },
})

client:on("ready", function(ready)
	print(`logged in as {ready.user.username} ({ready.user.id}) in {#ready.guilds} guild(s)`)
	client:set_activity("with luau", "playing")

	local ping = discord.command.new("ping", "check the bot latency")
	local echo = discord.command
		.new("echo", "repeats your text")
		:add_string_option("text", "what to say", { required = true, max_length = 200 })
		:add_boolean_option("hidden", "only you can see the reply")

	-- global commands can take a while to show up, use
	-- bulk_overwrite_guild_application_commands(guild_id, ...) while testing
	local ok, err = pcall(function()
		client:bulk_overwrite_global_application_commands({ ping, echo })
	end)
	if not ok then
		print(`could not register commands: {err}`)
	end
end)

client:on("message_create", function(message)
	if message.author.bot then
		return
	end

	if message.content == "!ping" then
		local latency = client:get_latency()
		client:reply(message, `pong! heartbeat latency: {if latency then math.floor(latency) else "?"}ms`)
	elseif message.content == "!info" then
		local guild_count = 0
		for _ in client.guilds do
			guild_count += 1
		end

		local embed = discord.embed
			.new()
			:set_title("luau-discord")
			:set_description("a snake_case discord api wrapper for luau")
			:set_color("#5865f2")
			:add_field("guilds cached", tostring(guild_count), true)
			:set_timestamp()

		client:create_message(message.channel_id, {
			embeds = { embed },
			components = {
				discord.components.action_row({
					discord.components.button({ label = "click me", custom_id = "hello_button", style = "success" }),
				}),
			},
		})
	end
end)

client:on_command("ping", function(interaction)
	local latency = client:get_latency()
	client:reply_interaction(interaction, {
		content = `pong! {if latency then math.floor(latency) else "?"}ms`,
		ephemeral = true,
	})
end)

client:on_command("echo", function(interaction)
	local text = discord.command.get_option(interaction, "text")
	local hidden = discord.command.get_option(interaction, "hidden") == true
	client:reply_interaction(interaction, {
		content = text,
		ephemeral = hidden,
		allowed_mentions = { parse = {} },
	})
end)

client:on_component("hello_button", function(interaction)
	local user = interaction.member and interaction.member.user or interaction.user
	client:reply_interaction(interaction, {
		content = `hello {discord.util.user_mention(user.id)}!`,
		ephemeral = true,
	})
end)

client:on("error", function(err)
	print(`error: {err}`)
end)

client:on("fatal", function(reason)
	print(`fatal: {reason}`)
end)

client:on("reconnect", function(code)
	print(`reconnecting (close code {code})`)
end)

client:login()
