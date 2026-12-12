--[[
	command.luau
	chainable application command builder.

		local ping = discord.command.new("ping", "replies with pong")

		local echo = discord.command.new("echo", "repeats your text")
			:add_string_option("text", "what to say", { required = true, max_length = 200 })
			:add_boolean_option("hidden", "only you can see the reply")

		client:bulk_overwrite_global_application_commands({ ping, echo })
]]

local constants = require("../constants")
local util = require("../util")

local option_type = constants.application_command_option_type

local command = {}
command.__index = command

export type command = typeof(setmetatable({} :: { data: { [string]: any } }, command))

export type option_extra = {
	required: boolean?,
	choices: { { name: string, value: string | number } }?,
	min_value: number?,
	max_value: number?,
	min_length: number?,
	max_length: number?,
	autocomplete: boolean?,
	channel_types: { number }?,
	options: { any }?,
	name_localizations: { [string]: string }?,
	description_localizations: { [string]: string }?,
}

local function validate_name(name: string)
	if not string.match(name, "^[%w_%-]+$") or #name > 32 then
		error(`invalid command or option name '{name}': use 1-32 lowercase letters, digits, - or _`, 3)
	end
	if string.lower(name) ~= name then
		error(`command and option names must be lowercase, got '{name}'`, 3)
	end
end

-- creates a chat input (slash) command
function command.new(name: string, description: string): command
	validate_name(name)
	return setmetatable({
		data = {
			name = name,
			description = description,
			type = constants.application_command_type.chat_input,
		},
	}, command)
end

-- creates a user context menu command (right click a user)
function command.user(name: string): command
	return setmetatable({
		data = { name = name, type = constants.application_command_type.user },
	}, command)
end

-- creates a message context menu command (right click a message)
function command.message(name: string): command
	return setmetatable({
		data = { name = name, type = constants.application_command_type.message },
	}, command)
end

-- adds an option of any type (see constants.application_command_option_type)
function command.add_option(self: command, kind: number, name: string, description: string, extra: option_extra?): command
	validate_name(name)
	local options = self.data.options
	if options == nil then
		options = {}
		self.data.options = options
	end
	if #options >= 25 then
		error("commands can have at most 25 options", 2)
	end

	local option: { [string]: any } = util.merge(extra, {
		type = kind,
		name = name,
		description = description,
	})

	-- nested builders for sub commands
	if option.options then
		local nested = {}
		for index, value in option.options do
			if type(value) == "table" and getmetatable(value) == command then
				local sub = value:to_table()
				sub.type = option_type.sub_command
				nested[index] = sub
			else
				nested[index] = value
			end
		end
		option.options = nested
	end

	table.insert(options, option)
	return self
end

function command.add_string_option(self: command, name: string, description: string, extra: option_extra?): command
	return self:add_option(option_type.string, name, description, extra)
end

function command.add_integer_option(self: command, name: string, description: string, extra: option_extra?): command
	return self:add_option(option_type.integer, name, description, extra)
end

function command.add_number_option(self: command, name: string, description: string, extra: option_extra?): command
	return self:add_option(option_type.number, name, description, extra)
end

function command.add_boolean_option(self: command, name: string, description: string, extra: option_extra?): command
	return self:add_option(option_type.boolean, name, description, extra)
end

function command.add_user_option(self: command, name: string, description: string, extra: option_extra?): command
	return self:add_option(option_type.user, name, description, extra)
end

function command.add_channel_option(self: command, name: string, description: string, extra: option_extra?): command
	return self:add_option(option_type.channel, name, description, extra)
end

function command.add_role_option(self: command, name: string, description: string, extra: option_extra?): command
	return self:add_option(option_type.role, name, description, extra)
end

function command.add_mentionable_option(self: command, name: string, description: string, extra: option_extra?): command
	return self:add_option(option_type.mentionable, name, description, extra)
end

function command.add_attachment_option(self: command, name: string, description: string, extra: option_extra?): command
	return self:add_option(option_type.attachment, name, description, extra)
end

-- adds a sub command. `build` receives a fresh builder to add options to.
function command.add_sub_command(
	self: command,
	name: string,
	description: string,
	build: ((sub: command) -> ())?
): command
	local sub = command.new(name, description)
	if build then
		build(sub)
	end
	return self:add_option(option_type.sub_command, name, description, { options = sub.data.options })
end

-- who can use the command by default, as a permission string ("0" = admins only)
function command.set_default_member_permissions(self: command, permissions: string?): command
	self.data.default_member_permissions = permissions
	return self
end

-- installation contexts: 0 = guild install, 1 = user install
function command.set_integration_types(self: command, types: { number }): command
	self.data.integration_types = types
	return self
end

-- interaction contexts: 0 = guild, 1 = bot dm, 2 = private channel
function command.set_contexts(self: command, contexts: { number }): command
	self.data.contexts = contexts
	return self
end

function command.set_nsfw(self: command, nsfw: boolean): command
	self.data.nsfw = nsfw
	return self
end

function command.to_table(self: command): { [string]: any }
	local result = util.copy(self.data)
	if result.options then
		result.options = table.clone(result.options)
	end
	return result
end

-- reads an option value from an interaction's data.options, following sub commands.
-- returns nil when the option was not given.
function command.get_option(interaction: { data: { options: { any }? }? }, name: string): any
	local data = interaction.data
	if data == nil then
		return nil
	end

	local function search(options: { any }?): any
		if options == nil then
			return nil
		end
		for _, option in options do
			if option.name == name and option.value ~= nil then
				return option.value
			end
			if option.options then
				local found = search(option.options)
				if found ~= nil then
					return found
				end
			end
		end
		return nil
	end

	return search(data.options)
end

-- returns the name of the invoked sub command (and sub command group), if any
function command.get_sub_command(interaction: { data: { options: { any }? }? }): (string?, string?)
	local data = interaction.data
	if data == nil or data.options == nil then
		return nil, nil
	end
	for _, option in data.options :: { any } do
		if option.type == option_type.sub_command_group then
			for _, sub in option.options or {} do
				if sub.type == option_type.sub_command then
					return sub.name, option.name
				end
			end
		elseif option.type == option_type.sub_command then
			return option.name, nil
		end
	end
	return nil, nil
end

return command
