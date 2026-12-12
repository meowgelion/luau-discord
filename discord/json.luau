--[[
	json.luau
	pure luau json encoder / decoder, no runtime dependencies.

	notes:
	- empty tables encode as `[]` by default (discord payloads need empty arrays far
	  more often than empty objects). wrap a table with `json.object(t)` to force `{}`.
	- `json.null` encodes as `null`. decoded `null` becomes `nil`.
	- integers up to 2^53 encode without a decimal point.
]]

local json = {}

local null_marker = setmetatable({}, {
	__tostring = function()
		return "json.null"
	end,
})

local object_marker = {}
local array_marker = {}

json.null = null_marker

-- marks a table so it always encodes as a json object, even when empty
function json.object<T>(t: T?): T
	local value = (t or {}) :: any
	return setmetatable(value, object_marker) :: any
end

-- marks a table so it always encodes as a json array
function json.array<T>(t: T?): T
	local value = (t or {}) :: any
	return setmetatable(value, array_marker) :: any
end

local escape_map = {
	['"'] = '\\"',
	["\\"] = "\\\\",
	["\b"] = "\\b",
	["\f"] = "\\f",
	["\n"] = "\\n",
	["\r"] = "\\r",
	["\t"] = "\\t",
}

local function escape_char(char: string): string
	local mapped = escape_map[char]
	if mapped then
		return mapped
	end
	return string.format("\\u%04x", string.byte(char))
end

local function encode_string(value: string): string
	return '"' .. string.gsub(value, '[%c"\\]', escape_char) .. '"'
end

local function encode_number(value: number): string
	if value ~= value or value == math.huge or value == -math.huge then
		error("json encode error: cannot encode nan or infinity", 0)
	end
	if value % 1 == 0 and math.abs(value) < 2 ^ 53 then
		return string.format("%d", value)
	end
	return string.format("%.17g", value)
end

local function classify_table(value: { [any]: any }): string
	local meta = getmetatable(value)
	if meta == object_marker then
		return "object"
	elseif meta == array_marker then
		return "array"
	end

	local count = 0
	local max_index = 0
	for key in value do
		if type(key) == "number" and key > 0 and key % 1 == 0 then
			count += 1
			if key > max_index then
				max_index = key
			end
		else
			return "object"
		end
	end

	if count == 0 then
		return "array"
	end
	if count == max_index then
		return "array"
	end
	-- sparse numeric keys, still treat as array and fill holes with null
	return "array"
end

local encode_value: (value: any, stack: { [any]: boolean }) -> string

local function encode_table(value: { [any]: any }, stack: { [any]: boolean }): string
	if stack[value] then
		error("json encode error: circular reference", 0)
	end
	stack[value] = true

	local parts = {}
	local kind = classify_table(value)

	if kind == "array" then
		local max_index = 0
		for key in value do
			if type(key) == "number" and key > max_index then
				max_index = key
			end
		end
		for index = 1, max_index do
			local item = value[index]
			if item == nil then
				table.insert(parts, "null")
			else
				table.insert(parts, encode_value(item, stack))
			end
		end
		stack[value] = nil
		return "[" .. table.concat(parts, ",") .. "]"
	end

	local keys = {}
	for key in value do
		local key_type = type(key)
		if key_type ~= "string" and key_type ~= "number" then
			error(`json encode error: invalid object key type '{key_type}'`, 0)
		end
		table.insert(keys, key)
	end
	-- sorted keys give deterministic output, which makes testing and diffing easier
	table.sort(keys, function(a, b)
		return tostring(a) < tostring(b)
	end)

	for _, key in keys do
		local item = value[key]
		table.insert(parts, encode_string(tostring(key)) .. ":" .. encode_value(item, stack))
	end

	stack[value] = nil
	return "{" .. table.concat(parts, ",") .. "}"
end

encode_value = function(value: any, stack: { [any]: boolean }): string
	local value_type = type(value)
	if value == nil or value == null_marker then
		return "null"
	elseif value_type == "boolean" then
		return if value then "true" else "false"
	elseif value_type == "number" then
		return encode_number(value)
	elseif value_type == "string" then
		return encode_string(value)
	elseif value_type == "buffer" then
		return encode_string(buffer.tostring(value))
	elseif value_type == "table" then
		return encode_table(value, stack)
	end
	error(`json encode error: cannot encode value of type '{value_type}'`, 0)
end

function json.encode(value: any): string
	return encode_value(value, {})
end

-- decoding

local function decode_error(position: number, message: string): never
	error(`json decode error at position {position}: {message}`, 0)
end

local function skip_whitespace(source: string, position: number): number
	local _, finish = string.find(source, "^[ \t\r\n]*", position)
	return (finish :: number) + 1
end

local decode_value: (source: string, position: number) -> (any, number)

local function decode_string(source: string, position: number): (string, number)
	-- position points at the opening quote
	local parts = {}
	local cursor = position + 1

	while true do
		local found = string.find(source, '["\\]', cursor)
		if not found then
			decode_error(position, "unterminated string")
		end
		local index = found :: number

		table.insert(parts, string.sub(source, cursor, index - 1))
		local char = string.sub(source, index, index)

		if char == '"' then
			return table.concat(parts), index + 1
		end

		local escape = string.sub(source, index + 1, index + 1)
		if escape == '"' or escape == "\\" or escape == "/" then
			table.insert(parts, escape)
			cursor = index + 2
		elseif escape == "b" then
			table.insert(parts, "\b")
			cursor = index + 2
		elseif escape == "f" then
			table.insert(parts, "\f")
			cursor = index + 2
		elseif escape == "n" then
			table.insert(parts, "\n")
			cursor = index + 2
		elseif escape == "r" then
			table.insert(parts, "\r")
			cursor = index + 2
		elseif escape == "t" then
			table.insert(parts, "\t")
			cursor = index + 2
		elseif escape == "u" then
			local hex = string.sub(source, index + 2, index + 5)
			local code = tonumber(hex, 16)
			if not code or #hex ~= 4 then
				decode_error(index, "invalid unicode escape")
			end
			local code_point = code :: number
			cursor = index + 6

			if code_point >= 0xd800 and code_point <= 0xdbff then
				-- high surrogate, expect a low surrogate next
				if string.sub(source, cursor, cursor + 1) == "\\u" then
					local low = tonumber(string.sub(source, cursor + 2, cursor + 5), 16)
					if low and low >= 0xdc00 and low <= 0xdfff then
						code_point = 0x10000 + (code_point - 0xd800) * 0x400 + (low - 0xdc00)
						cursor += 6
					end
				end
			end

			table.insert(parts, utf8.char(code_point))
		else
			decode_error(index, `invalid escape '\\{escape}'`)
		end
	end
end

local function decode_number(source: string, position: number): (number, number)
	local start, finish = string.find(source, "^-?%d+%.?%d*[eE]?[-+]?%d*", position)
	if not start then
		decode_error(position, "invalid number")
	end
	local text = string.sub(source, start :: number, finish :: number)
	local value = tonumber(text)
	if value == nil then
		decode_error(position, `invalid number '{text}'`)
	end
	return value :: number, (finish :: number) + 1
end

local function decode_array(source: string, position: number): ({ any }, number)
	local result = {}
	local index = 0
	local cursor = skip_whitespace(source, position + 1)

	if string.sub(source, cursor, cursor) == "]" then
		return result, cursor + 1
	end

	while true do
		local value
		value, cursor = decode_value(source, cursor)
		index += 1
		result[index] = value

		cursor = skip_whitespace(source, cursor)
		local char = string.sub(source, cursor, cursor)
		if char == "]" then
			return result, cursor + 1
		elseif char ~= "," then
			decode_error(cursor, "expected ',' or ']' in array")
		end
		cursor = skip_whitespace(source, cursor + 1)
	end
end

local function decode_object(source: string, position: number): ({ [string]: any }, number)
	local result = {}
	local cursor = skip_whitespace(source, position + 1)

	if string.sub(source, cursor, cursor) == "}" then
		return result, cursor + 1
	end

	while true do
		if string.sub(source, cursor, cursor) ~= '"' then
			decode_error(cursor, "expected string key in object")
		end
		local key
		key, cursor = decode_string(source, cursor)

		cursor = skip_whitespace(source, cursor)
		if string.sub(source, cursor, cursor) ~= ":" then
			decode_error(cursor, "expected ':' after object key")
		end
		cursor = skip_whitespace(source, cursor + 1)

		local value
		value, cursor = decode_value(source, cursor)
		result[key] = value

		cursor = skip_whitespace(source, cursor)
		local char = string.sub(source, cursor, cursor)
		if char == "}" then
			return result, cursor + 1
		elseif char ~= "," then
			decode_error(cursor, "expected ',' or '}' in object")
		end
		cursor = skip_whitespace(source, cursor + 1)
	end
end

decode_value = function(source: string, position: number): (any, number)
	local cursor = skip_whitespace(source, position)
	local char = string.sub(source, cursor, cursor)

	if char == "{" then
		return decode_object(source, cursor)
	elseif char == "[" then
		return decode_array(source, cursor)
	elseif char == '"' then
		return decode_string(source, cursor)
	elseif char == "-" or string.match(char, "%d") then
		return decode_number(source, cursor)
	elseif string.sub(source, cursor, cursor + 3) == "true" then
		return true, cursor + 4
	elseif string.sub(source, cursor, cursor + 4) == "false" then
		return false, cursor + 5
	elseif string.sub(source, cursor, cursor + 3) == "null" then
		return nil, cursor + 4
	elseif char == "" then
		decode_error(cursor, "unexpected end of input")
	end

	decode_error(cursor, `unexpected character '{char}'`)
end

function json.decode(source: string): any
	if type(source) ~= "string" then
		error(`json decode error: expected string, got {type(source)}`, 0)
	end
	local value, cursor = decode_value(source, 1)
	cursor = skip_whitespace(source, cursor)
	if cursor <= #source then
		decode_error(cursor, "trailing characters after json value")
	end
	return value
end

return json
