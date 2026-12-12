--[[
	constants.luau
	discord api constants, all keys snake_case.
]]

local constants = {}

constants.library_name = "luau-discord"
constants.library_version = "0.1.0"
constants.library_url = "https://github.com/meowgelion/luau-discord"

constants.api_version = 10
constants.api_base = `https://discord.com/api/v{constants.api_version}`
constants.cdn_base = "https://cdn.discordapp.com"
constants.gateway_url = "wss://gateway.discord.gg"
constants.user_agent = `DiscordBot ({constants.library_url}, {constants.library_version})`

constants.gateway_opcodes = {
	dispatch = 0,
	heartbeat = 1,
	identify = 2,
	presence_update = 3,
	voice_state_update = 4,
	resume = 6,
	reconnect = 7,
	request_guild_members = 8,
	invalid_session = 9,
	hello = 10,
	heartbeat_ack = 11,
	request_soundboard_sounds = 31,
}

-- close codes that mean reconnecting will never work
constants.fatal_close_codes = {
	[4004] = "authentication failed (invalid token)",
	[4010] = "invalid shard",
	[4011] = "sharding required",
	[4012] = "invalid api version",
	[4013] = "invalid intents",
	[4014] = "disallowed intents (enable privileged intents in the developer portal)",
}

-- close codes after which the session can not be resumed
constants.session_reset_close_codes = {
	[4007] = true, -- invalid sequence
	[4009] = true, -- session timed out
}

constants.interaction_type = {
	ping = 1,
	application_command = 2,
	message_component = 3,
	application_command_autocomplete = 4,
	modal_submit = 5,
}

constants.interaction_callback_type = {
	pong = 1,
	channel_message_with_source = 4,
	deferred_channel_message_with_source = 5,
	deferred_update_message = 6,
	update_message = 7,
	application_command_autocomplete_result = 8,
	modal = 9,
	launch_activity = 12,
}

constants.application_command_type = {
	chat_input = 1,
	user = 2,
	message = 3,
	primary_entry_point = 4,
}

constants.application_command_option_type = {
	sub_command = 1,
	sub_command_group = 2,
	string = 3,
	integer = 4,
	boolean = 5,
	user = 6,
	channel = 7,
	role = 8,
	mentionable = 9,
	number = 10,
	attachment = 11,
}

constants.component_type = {
	action_row = 1,
	button = 2,
	string_select = 3,
	text_input = 4,
	user_select = 5,
	role_select = 6,
	mentionable_select = 7,
	channel_select = 8,
	section = 9,
	text_display = 10,
	thumbnail = 11,
	media_gallery = 12,
	file = 13,
	separator = 14,
	container = 17,
	label = 18,
}

constants.button_style = {
	primary = 1,
	secondary = 2,
	success = 3,
	danger = 4,
	link = 5,
	premium = 6,
}

constants.text_input_style = {
	short = 1,
	paragraph = 2,
}

constants.message_flags = {
	crossposted = 1,
	is_crosspost = 2,
	suppress_embeds = 4,
	source_message_deleted = 8,
	urgent = 16,
	has_thread = 32,
	ephemeral = 64,
	loading = 128,
	failed_to_mention_some_roles_in_thread = 256,
	suppress_notifications = 4096,
	is_voice_message = 8192,
	has_snapshot = 16384,
	is_components_v2 = 32768,
}

constants.channel_type = {
	guild_text = 0,
	dm = 1,
	guild_voice = 2,
	group_dm = 3,
	guild_category = 4,
	guild_announcement = 5,
	announcement_thread = 10,
	public_thread = 11,
	private_thread = 12,
	guild_stage_voice = 13,
	guild_directory = 14,
	guild_forum = 15,
	guild_media = 16,
}

constants.activity_type = {
	playing = 0,
	streaming = 1,
	listening = 2,
	watching = 3,
	custom = 4,
	competing = 5,
}

constants.status = {
	online = "online",
	idle = "idle",
	dnd = "dnd",
	invisible = "invisible",
	offline = "offline",
}

return constants
