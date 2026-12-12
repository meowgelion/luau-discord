--[[
	components.luau
	helpers for message components (buttons, select menus, text inputs, modals).
	every function returns a plain table.

		local row = components.action_row({
			components.button({ label = "yes", custom_id = "confirm_yes", style = "success" }),
			components.button({ label = "docs", url = "https://discord.com/developers/docs" }),
		})
		client:create_message(channel_id, { content = "sure?", components = { row } })
]]

local constants = require("../constants")
local util = require("../util")

local component_type = constants.component_type

local components = {}

local function resolve_style(style: string | number | nil, styles: { [string]: number }, default: number): number
	if style == nil then
		return default
	end
	if type(style) == "number" then
		return style
	end
	local value = styles[style]
	if value == nil then
		error(`unknown style '{style}'`, 3)
	end
	return value
end

function components.action_row(children: { any }): { [string]: any }
	if #children > 5 then
		error("an action row can hold at most 5 components", 2)
	end
	return { type = component_type.action_row, components = children }
end

-- style: "primary" | "secondary" | "success" | "danger" | "link" | "premium" or a number.
-- a button with `url` is always a link button.
function components.button(options: { [string]: any }): { [string]: any }
	local data = util.copy(options)
	data.type = component_type.button
	if data.url then
		data.style = constants.button_style.link
	else
		data.style = resolve_style(data.style, constants.button_style, constants.button_style.primary)
	end
	if type(data.emoji) == "string" then
		local name, id = string.match(data.emoji, "^<a?:([%w_]+):(%d+)>$")
		if name then
			data.emoji = { name = name, id = id, animated = string.sub(data.emoji, 2, 2) == "a" }
		else
			data.emoji = { name = data.emoji }
		end
	end
	return data
end

-- options: { custom_id, placeholder?, min_values?, max_values?, options = { { label, value, description?, default? } } }
function components.string_select(options: { [string]: any }): { [string]: any }
	local data = util.copy(options)
	data.type = component_type.string_select
	return data
end

function components.user_select(options: { [string]: any }): { [string]: any }
	local data = util.copy(options)
	data.type = component_type.user_select
	return data
end

function components.role_select(options: { [string]: any }): { [string]: any }
	local data = util.copy(options)
	data.type = component_type.role_select
	return data
end

function components.channel_select(options: { [string]: any }): { [string]: any }
	local data = util.copy(options)
	data.type = component_type.channel_select
	return data
end

function components.mentionable_select(options: { [string]: any }): { [string]: any }
	local data = util.copy(options)
	data.type = component_type.mentionable_select
	return data
end

-- style: "short" | "paragraph" or a number. used inside modals.
function components.text_input(options: { [string]: any }): { [string]: any }
	local data = util.copy(options)
	data.type = component_type.text_input
	data.style = resolve_style(data.style, constants.text_input_style, constants.text_input_style.short)
	return data
end

-- builds modal data for `client:show_modal(interaction, modal)`.
-- each text input is wrapped in its own action row.
function components.modal(custom_id: string, title: string, inputs: { any }): { [string]: any }
	local rows = {}
	for _, input in inputs do
		if input.type == component_type.action_row then
			table.insert(rows, input)
		else
			table.insert(rows, components.action_row({ input }))
		end
	end
	return { custom_id = custom_id, title = title, components = rows }
end

-- reads submitted text input values from a modal_submit interaction: { [custom_id] = value }
function components.get_modal_values(interaction: { data: any }): { [string]: string }
	local values = {}
	local function walk(list: { any }?)
		if list == nil then
			return
		end
		for _, item in list do
			if item.custom_id and item.value ~= nil then
				values[item.custom_id] = item.value
			end
			walk(item.components)
			if item.component then
				walk({ item.component })
			end
		end
	end
	if interaction.data then
		walk(interaction.data.components)
	end
	return values
end

return components
