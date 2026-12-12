--[[
	permissions.luau
	permission bitfields. discord sends these as decimal strings because they go
	past 32 bits, so this module uses plain arithmetic instead of bit32
	(exact up to 2^53, the highest flag is 2^50).

	usage:
		permissions.has(member_permissions, "ban_members")
		permissions.resolve({ "send_messages", "embed_links" }) --> "18432"
]]

local permissions = {}

-- flag name -> bit position
permissions.bits = {
	create_instant_invite = 0,
	kick_members = 1,
	ban_members = 2,
	administrator = 3,
	manage_channels = 4,
	manage_guild = 5,
	add_reactions = 6,
	view_audit_log = 7,
	priority_speaker = 8,
	stream = 9,
	view_channel = 10,
	send_messages = 11,
	send_tts_messages = 12,
	manage_messages = 13,
	embed_links = 14,
	attach_files = 15,
	read_message_history = 16,
	mention_everyone = 17,
	use_external_emojis = 18,
	view_guild_insights = 19,
	connect = 20,
	speak = 21,
	mute_members = 22,
	deafen_members = 23,
	move_members = 24,
	use_vad = 25,
	change_nickname = 26,
	manage_nicknames = 27,
	manage_roles = 28,
	manage_webhooks = 29,
	manage_guild_expressions = 30,
	use_application_commands = 31,
	request_to_speak = 32,
	manage_events = 33,
	manage_threads = 34,
	create_public_threads = 35,
	create_private_threads = 36,
	use_external_stickers = 37,
	send_messages_in_threads = 38,
	use_embedded_activities = 39,
	moderate_members = 40,
	view_creator_monetization_analytics = 41,
	use_soundboard = 42,
	create_guild_expressions = 43,
	create_events = 44,
	use_external_sounds = 45,
	send_voice_messages = 46,
	send_polls = 49,
	use_external_apps = 50,
	pin_messages = 51,
}

local function to_number(value: string | number): number
	local result = tonumber(value)
	if result == nil then
		error(`invalid permission value '{value}'`, 3)
	end
	return result :: number
end

local function bit_is_set(value: number, bit: number): boolean
	return math.floor(value / 2 ^ bit) % 2 == 1
end

local function format_value(value: number): string
	return string.format("%.0f", value)
end

local function resolve_bit(name: string): number
	local bit = permissions.bits[name]
	if bit == nil then
		error(`unknown permission '{name}'`, 3)
	end
	return bit
end

-- true if `value` contains the named permission.
-- administrator implies every permission unless `ignore_administrator` is set.
function permissions.has(value: string | number, name: string, ignore_administrator: boolean?): boolean
	local number_value = to_number(value)
	if not ignore_administrator and bit_is_set(number_value, permissions.bits.administrator) then
		return true
	end
	return bit_is_set(number_value, resolve_bit(name))
end

-- turns a list of names into a permission string
function permissions.resolve(names: { string }): string
	local result = 0
	for _, name in names do
		local bit = resolve_bit(name)
		if not bit_is_set(result, bit) then
			result += 2 ^ bit
		end
	end
	return format_value(result)
end

-- adds named permissions to an existing value
function permissions.add(value: string | number, names: { string }): string
	local result = to_number(value)
	for _, name in names do
		local bit = resolve_bit(name)
		if not bit_is_set(result, bit) then
			result += 2 ^ bit
		end
	end
	return format_value(result)
end

-- removes named permissions from an existing value
function permissions.remove(value: string | number, names: { string }): string
	local result = to_number(value)
	for _, name in names do
		local bit = resolve_bit(name)
		if bit_is_set(result, bit) then
			result -= 2 ^ bit
		end
	end
	return format_value(result)
end

-- returns the sorted list of permission names set in a value
function permissions.to_names(value: string | number): { string }
	local number_value = to_number(value)
	local names = {}
	for name, bit in permissions.bits do
		if bit_is_set(number_value, bit) then
			table.insert(names, name)
		end
	end
	table.sort(names)
	return names
end

-- every known permission as a string
permissions.all = (function()
	local names = {}
	for name in permissions.bits do
		table.insert(names, name)
	end
	return permissions.resolve(names)
end)()

return permissions
