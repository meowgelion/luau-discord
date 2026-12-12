--[[
	embed.luau
	chainable embed builder.

		local embed = discord.embed.new()
			:set_title("hello")
			:set_description("world")
			:set_color("#5865f2")
			:add_field("name", "value", true)

	pass it straight into `embeds = { embed }`, or call `embed:to_table()`.
]]

local util = require("../util")

local embed = {}
embed.__index = embed

export type embed = typeof(setmetatable({} :: { data: { [string]: any } }, embed))

function embed.new(data: { [string]: any }?): embed
	return setmetatable({ data = if data then util.copy(data) else {} }, embed)
end

function embed.set_title(self: embed, title: string): embed
	self.data.title = title
	return self
end

function embed.set_description(self: embed, description: string): embed
	self.data.description = description
	return self
end

function embed.set_url(self: embed, url: string): embed
	self.data.url = url
	return self
end

-- number, "#rrggbb" or "rrggbb"
function embed.set_color(self: embed, color: string | number): embed
	self.data.color = util.parse_color(color)
	return self
end

-- unix seconds, defaults to now
function embed.set_timestamp(self: embed, unix_seconds: number?): embed
	self.data.timestamp = util.iso_timestamp(unix_seconds)
	return self
end

function embed.set_footer(self: embed, text: string, icon_url: string?): embed
	self.data.footer = { text = text, icon_url = icon_url }
	return self
end

function embed.set_image(self: embed, url: string): embed
	self.data.image = { url = url }
	return self
end

function embed.set_thumbnail(self: embed, url: string): embed
	self.data.thumbnail = { url = url }
	return self
end

function embed.set_author(self: embed, name: string, icon_url: string?, url: string?): embed
	self.data.author = { name = name, icon_url = icon_url, url = url }
	return self
end

function embed.add_field(self: embed, name: string, value: string, inline: boolean?): embed
	local fields = self.data.fields
	if fields == nil then
		fields = {}
		self.data.fields = fields
	end
	if #fields >= 25 then
		error("embeds can have at most 25 fields", 2)
	end
	table.insert(fields, { name = name, value = value, inline = inline or false })
	return self
end

function embed.clear_fields(self: embed): embed
	self.data.fields = nil
	return self
end

-- returns a plain table ready to be sent
function embed.to_table(self: embed): { [string]: any }
	local result = util.copy(self.data)
	if result.fields then
		result.fields = table.clone(result.fields)
	end
	return result
end

return embed
