--[[
	util.luau
	small helpers: url encoding, query strings, snowflakes, mentions, timestamps.
]]

local util = {}

local discord_epoch_ms = 1420070400000

-- percent-encodes everything except rfc 3986 unreserved characters
function util.url_encode(value: string): string
	return (string.gsub(value, "[^%w%-%._~]", function(char)
		return string.format("%%%02X", string.byte(char))
	end))
end

-- builds "?a=1&b=2" from a table, keys sorted for stable output.
-- nil values are skipped, arrays become repeated keys.
function util.build_query(params: { [string]: any }?): string
	if params == nil then
		return ""
	end

	local keys = {}
	for key in (params :: { [string]: any }) do
		table.insert(keys, key)
	end
	if #keys == 0 then
		return ""
	end
	table.sort(keys)

	local parts = {}
	for _, key in keys do
		local value = (params :: { [string]: any })[key]
		if type(value) == "table" then
			for _, item in value do
				table.insert(parts, util.url_encode(key) .. "=" .. util.url_encode(tostring(item)))
			end
		elseif value ~= nil then
			table.insert(parts, util.url_encode(key) .. "=" .. util.url_encode(tostring(value)))
		end
	end

	if #parts == 0 then
		return ""
	end
	return "?" .. table.concat(parts, "&")
end

-- shallow copy
function util.copy<T>(source: T): T
	local result = {}
	for key, value in (source :: any) do
		result[key] = value
	end
	return result :: any
end

-- shallow merge, later tables win
function util.merge(...: { [any]: any }?): { [any]: any }
	local result = {}
	for index = 1, select("#", ...) do
		local source = select(index, ...)
		if source then
			for key, value in source do
				result[key] = value
			end
		end
	end
	return result
end

-- lowercases all keys of a header table
function util.lowercase_keys(source: { [string]: any }?): { [string]: any }
	local result = {}
	if source then
		for key, value in source do
			result[string.lower(key)] = value
		end
	end
	return result
end

-- returns the unix time in milliseconds encoded in a snowflake id
function util.snowflake_timestamp_ms(id: string | number): number
	local number_id = tonumber(id)
	if number_id == nil then
		error(`invalid snowflake '{id}'`, 2)
	end
	return math.floor((number_id :: number) / 4194304) + discord_epoch_ms
end

-- returns the unix time in seconds encoded in a snowflake id
function util.snowflake_timestamp(id: string | number): number
	return math.floor(util.snowflake_timestamp_ms(id) / 1000)
end

-- builds a snowflake string for a unix time in milliseconds, useful for
-- `before` / `after` pagination queries
function util.snowflake_from_timestamp_ms(unix_ms: number): string
	return string.format("%.0f", (unix_ms - discord_epoch_ms) * 4194304)
end

function util.user_mention(user_id: string): string
	return `<@{user_id}>`
end

function util.channel_mention(channel_id: string): string
	return `<#{channel_id}>`
end

function util.role_mention(role_id: string): string
	return `<@&{role_id}>`
end

function util.slash_command_mention(name: string, command_id: string): string
	return `</{name}:{command_id}>`
end

function util.custom_emoji(name: string, emoji_id: string, animated: boolean?): string
	return `<{if animated then "a" else ""}:{name}:{emoji_id}>`
end

-- style: t, T, d, D, f, F, R
function util.timestamp(unix_seconds: number, style: string?): string
	local seconds = math.floor(unix_seconds)
	if style then
		return `<t:{seconds}:{style}>`
	end
	return `<t:{seconds}>`
end

-- iso 8601 utc string, as used by embed timestamps
function util.iso_timestamp(unix_seconds: number?): string
	return os.date("!%Y-%m-%dT%H:%M:%SZ", math.floor(unix_seconds or os.time())) :: string
end

-- converts an emoji to the form used in reaction urls.
-- accepts a unicode emoji, "name:id", "<:name:id>", "<a:name:id>", or { name, id }
function util.encode_emoji(emoji: string | { name: string?, id: string? }): string
	if type(emoji) == "table" then
		if emoji.id then
			return util.url_encode(`{emoji.name or "_"}:{emoji.id}`)
		end
		return util.url_encode(emoji.name or "")
	end

	local name, id = string.match(emoji, "^<a?:([%w_]+):(%d+)>$")
	if name and id then
		return util.url_encode(`{name}:{id}`)
	end
	return util.url_encode(emoji)
end

-- escapes discord markdown characters
function util.escape_markdown(text: string): string
	return (string.gsub(text, "([%*_`~|>\\])", "\\%1"))
end

-- parses "#ff8800", "ff8800" or a number into an integer color
function util.parse_color(color: string | number): number
	if type(color) == "number" then
		return color
	end
	local hex = string.gsub(color, "^#", "")
	local value = tonumber(hex, 16)
	if value == nil then
		error(`invalid color '{color}'`, 2)
	end
	return value :: number
end

-- random hex string, used for multipart boundaries and nonces
function util.random_hex(length: number): string
	local parts = table.create(length)
	for index = 1, length do
		parts[index] = string.format("%x", math.random(0, 15))
	end
	return table.concat(parts)
end

return util
