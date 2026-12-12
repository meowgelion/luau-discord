--[[
	intents.luau
	gateway intent flags.

	usage:
		intents.resolve({ "guilds", "guild_messages", "message_content" })
		intents.resolve(intents.default)
		intents.has(value, "guild_messages")
]]

local intents = {}

intents.flags = {
	guilds = bit32.lshift(1, 0),
	guild_members = bit32.lshift(1, 1),
	guild_moderation = bit32.lshift(1, 2),
	guild_expressions = bit32.lshift(1, 3),
	guild_integrations = bit32.lshift(1, 4),
	guild_webhooks = bit32.lshift(1, 5),
	guild_invites = bit32.lshift(1, 6),
	guild_voice_states = bit32.lshift(1, 7),
	guild_presences = bit32.lshift(1, 8),
	guild_messages = bit32.lshift(1, 9),
	guild_message_reactions = bit32.lshift(1, 10),
	guild_message_typing = bit32.lshift(1, 11),
	direct_messages = bit32.lshift(1, 12),
	direct_message_reactions = bit32.lshift(1, 13),
	direct_message_typing = bit32.lshift(1, 14),
	message_content = bit32.lshift(1, 15),
	guild_scheduled_events = bit32.lshift(1, 16),
	auto_moderation_configuration = bit32.lshift(1, 20),
	auto_moderation_execution = bit32.lshift(1, 21),
	guild_message_polls = bit32.lshift(1, 24),
	direct_message_polls = bit32.lshift(1, 25),
}

-- intents that must be enabled in the developer portal
intents.privileged = {
	guild_members = true,
	guild_presences = true,
	message_content = true,
}

local function resolve_one(value: string | number): number
	if type(value) == "number" then
		return value
	end
	local flag = intents.flags[value]
	if flag == nil then
		error(`unknown intent '{value}'`, 3)
	end
	return flag
end

-- turns a number, a flag name, or a list of flag names / numbers into a bitfield
function intents.resolve(value: number | string | { string | number }): number
	if type(value) == "table" then
		local result = 0
		for _, item in value do
			result = bit32.bor(result, resolve_one(item))
		end
		return result
	end
	return resolve_one(value)
end

function intents.has(value: number, name: string): boolean
	return bit32.btest(value, resolve_one(name))
end

-- returns the list of flag names set in a bitfield, sorted
function intents.to_names(value: number): { string }
	local names = {}
	for name, flag in intents.flags do
		if bit32.btest(value, flag) then
			table.insert(names, name)
		end
	end
	table.sort(names)
	return names
end

local all_value = 0
local default_value = 0
for name, flag in intents.flags do
	all_value = bit32.bor(all_value, flag)
	if not intents.privileged[name] then
		default_value = bit32.bor(default_value, flag)
	end
end

-- every intent, including privileged ones
intents.all = all_value
-- every non-privileged intent
intents.default = default_value

return intents
