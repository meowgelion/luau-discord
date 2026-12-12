--[[
	api.luau
	snake_case wrappers around discord rest endpoints. every function takes the
	client as `self` and is installed onto the client class, so you call them as
	`client:create_message(channel_id, "hi")`.

	message-like arguments (`message_data`) can be:
	- a string, sent as `content`
	- a table with any message fields (content, embeds, components, ...)
	  plus an optional `files` list: { { name = "a.png", data = "...", content_type = "image/png" } }
	- embed builders inside `embeds` are converted automatically
]]

local constants = require("./constants")
local json = require("./json")
local util = require("./util")

type message_data = string | { [string]: any }

local api = {}

-- converts message input into (body, files)
local function prepare_message(data: message_data?): ({ [string]: any }?, { any }?)
	if data == nil then
		return nil, nil
	end
	if type(data) == "string" then
		return { content = data }, nil
	end

	local body = util.copy(data)
	local files = body.files
	body.files = nil

	if body.embed then
		body.embeds = { body.embed }
		body.embed = nil
	end

	if body.embeds then
		local embeds = {}
		for index, embed in body.embeds do
			if type(embed) == "table" and type(embed.to_table) == "function" then
				embeds[index] = embed:to_table()
			else
				embeds[index] = embed
			end
		end
		body.embeds = embeds
	end

	if body.components then
		local components = {}
		for index, component in body.components do
			if type(component) == "table" and type(component.to_table) == "function" then
				components[index] = component:to_table()
			else
				components[index] = component
			end
		end
		body.components = components
	end

	if body.ephemeral then
		body.flags = bit32.bor(body.flags or 0, constants.message_flags.ephemeral)
		body.ephemeral = nil
	end

	return body, files
end

api._prepare_message = prepare_message

local function convert_builder(value: any): any
	if type(value) == "table" and type(value.to_table) == "function" then
		return value:to_table()
	end
	return value
end

-- gateway

function api.get_gateway(self: any): any
	return self.rest:get("/gateway", { auth = false })
end

function api.get_gateway_bot(self: any): any
	return self.rest:get("/gateway/bot")
end

-- applications

function api.get_current_application(self: any): any
	return self.rest:get("/applications/@me")
end

function api.edit_current_application(self: any, data: { [string]: any }): any
	return self.rest:patch("/applications/@me", { body = data })
end

-- users

function api.get_current_user(self: any): any
	return self.rest:get("/users/@me")
end

function api.get_user(self: any, user_id: string): any
	return self.rest:get(`/users/{user_id}`)
end

function api.modify_current_user(self: any, data: { username: string?, avatar: string?, banner: string? }): any
	return self.rest:patch("/users/@me", { body = data })
end

function api.get_current_user_guilds(self: any, query: { [string]: any }?): any
	return self.rest:get("/users/@me/guilds", { query = query })
end

function api.leave_guild(self: any, guild_id: string): any
	return self.rest:delete(`/users/@me/guilds/{guild_id}`)
end

function api.create_dm(self: any, recipient_id: string): any
	return self.rest:post("/users/@me/channels", { body = { recipient_id = recipient_id } })
end

-- sends a direct message to a user, opening the dm channel first
function api.send_dm(self: any, user_id: string, data: message_data): any
	local channel = api.create_dm(self, user_id)
	return api.create_message(self, channel.id, data)
end

-- channels

function api.get_channel(self: any, channel_id: string): any
	return self.rest:get(`/channels/{channel_id}`)
end

function api.modify_channel(self: any, channel_id: string, data: { [string]: any }, reason: string?): any
	return self.rest:patch(`/channels/{channel_id}`, { body = data, reason = reason })
end

function api.delete_channel(self: any, channel_id: string, reason: string?): any
	return self.rest:delete(`/channels/{channel_id}`, { reason = reason })
end

function api.edit_channel_permissions(
	self: any,
	channel_id: string,
	overwrite_id: string,
	data: { allow: string?, deny: string?, type: number },
	reason: string?
): any
	return self.rest:put(`/channels/{channel_id}/permissions/{overwrite_id}`, { body = data, reason = reason })
end

function api.delete_channel_permission(self: any, channel_id: string, overwrite_id: string, reason: string?): any
	return self.rest:delete(`/channels/{channel_id}/permissions/{overwrite_id}`, { reason = reason })
end

function api.get_channel_invites(self: any, channel_id: string): any
	return self.rest:get(`/channels/{channel_id}/invites`)
end

function api.create_channel_invite(self: any, channel_id: string, data: { [string]: any }?, reason: string?): any
	return self.rest:post(`/channels/{channel_id}/invites`, { body = data or {}, reason = reason })
end

function api.trigger_typing_indicator(self: any, channel_id: string): any
	return self.rest:post(`/channels/{channel_id}/typing`)
end

-- messages

function api.get_channel_messages(self: any, channel_id: string, query: { [string]: any }?): any
	return self.rest:get(`/channels/{channel_id}/messages`, { query = query })
end

function api.get_channel_message(self: any, channel_id: string, message_id: string): any
	return self.rest:get(`/channels/{channel_id}/messages/{message_id}`)
end

function api.create_message(self: any, channel_id: string, data: message_data): any
	local body, files = prepare_message(data)
	return self.rest:post(`/channels/{channel_id}/messages`, { body = body, files = files })
end

-- alias for create_message
api.send_message = api.create_message

function api.edit_message(self: any, channel_id: string, message_id: string, data: message_data): any
	local body, files = prepare_message(data)
	return self.rest:patch(`/channels/{channel_id}/messages/{message_id}`, { body = body, files = files })
end

function api.delete_message(self: any, channel_id: string, message_id: string, reason: string?): any
	return self.rest:delete(`/channels/{channel_id}/messages/{message_id}`, { reason = reason })
end

-- deletes 2 to 100 messages younger than two weeks
function api.bulk_delete_messages(self: any, channel_id: string, message_ids: { string }, reason: string?): any
	return self.rest:post(`/channels/{channel_id}/messages/bulk-delete`, {
		body = { messages = message_ids },
		reason = reason,
	})
end

function api.crosspost_message(self: any, channel_id: string, message_id: string): any
	return self.rest:post(`/channels/{channel_id}/messages/{message_id}/crosspost`)
end

-- replies to a message object (needs `id` and `channel_id`)
function api.reply(self: any, message: { id: string, channel_id: string }, data: message_data, mention: boolean?): any
	local body, files = prepare_message(data)
	local reply_body = body or {}
	reply_body.message_reference = {
		message_id = message.id,
		channel_id = message.channel_id,
		fail_if_not_exists = false,
	}
	if mention == false then
		reply_body.allowed_mentions = reply_body.allowed_mentions or { parse = { "users", "roles", "everyone" } }
		reply_body.allowed_mentions.replied_user = false
	end
	return self.rest:post(`/channels/{message.channel_id}/messages`, { body = reply_body, files = files })
end

-- reactions

function api.create_reaction(self: any, channel_id: string, message_id: string, emoji: any): any
	return self.rest:put(`/channels/{channel_id}/messages/{message_id}/reactions/{util.encode_emoji(emoji)}/@me`)
end

function api.delete_own_reaction(self: any, channel_id: string, message_id: string, emoji: any): any
	return self.rest:delete(`/channels/{channel_id}/messages/{message_id}/reactions/{util.encode_emoji(emoji)}/@me`)
end

function api.delete_user_reaction(self: any, channel_id: string, message_id: string, emoji: any, user_id: string): any
	return self.rest:delete(
		`/channels/{channel_id}/messages/{message_id}/reactions/{util.encode_emoji(emoji)}/{user_id}`
	)
end

function api.get_reactions(self: any, channel_id: string, message_id: string, emoji: any, query: { [string]: any }?): any
	return self.rest:get(
		`/channels/{channel_id}/messages/{message_id}/reactions/{util.encode_emoji(emoji)}`,
		{ query = query }
	)
end

function api.delete_all_reactions(self: any, channel_id: string, message_id: string): any
	return self.rest:delete(`/channels/{channel_id}/messages/{message_id}/reactions`)
end

function api.delete_all_reactions_for_emoji(self: any, channel_id: string, message_id: string, emoji: any): any
	return self.rest:delete(`/channels/{channel_id}/messages/{message_id}/reactions/{util.encode_emoji(emoji)}`)
end

-- pins

function api.get_pinned_messages(self: any, channel_id: string, query: { [string]: any }?): any
	return self.rest:get(`/channels/{channel_id}/messages/pins`, { query = query })
end

function api.pin_message(self: any, channel_id: string, message_id: string, reason: string?): any
	return self.rest:put(`/channels/{channel_id}/messages/pins/{message_id}`, { reason = reason })
end

function api.unpin_message(self: any, channel_id: string, message_id: string, reason: string?): any
	return self.rest:delete(`/channels/{channel_id}/messages/pins/{message_id}`, { reason = reason })
end

-- threads

function api.start_thread_from_message(
	self: any,
	channel_id: string,
	message_id: string,
	data: { name: string, auto_archive_duration: number?, rate_limit_per_user: number? },
	reason: string?
): any
	return self.rest:post(`/channels/{channel_id}/messages/{message_id}/threads`, { body = data, reason = reason })
end

function api.start_thread_without_message(self: any, channel_id: string, data: { [string]: any }, reason: string?): any
	return self.rest:post(`/channels/{channel_id}/threads`, { body = data, reason = reason })
end

function api.join_thread(self: any, channel_id: string): any
	return self.rest:put(`/channels/{channel_id}/thread-members/@me`)
end

function api.leave_thread(self: any, channel_id: string): any
	return self.rest:delete(`/channels/{channel_id}/thread-members/@me`)
end

function api.add_thread_member(self: any, channel_id: string, user_id: string): any
	return self.rest:put(`/channels/{channel_id}/thread-members/{user_id}`)
end

function api.remove_thread_member(self: any, channel_id: string, user_id: string): any
	return self.rest:delete(`/channels/{channel_id}/thread-members/{user_id}`)
end

function api.list_thread_members(self: any, channel_id: string, query: { [string]: any }?): any
	return self.rest:get(`/channels/{channel_id}/thread-members`, { query = query })
end

-- guilds

function api.get_guild(self: any, guild_id: string, with_counts: boolean?): any
	return self.rest:get(`/guilds/{guild_id}`, { query = { with_counts = with_counts } })
end

function api.modify_guild(self: any, guild_id: string, data: { [string]: any }, reason: string?): any
	return self.rest:patch(`/guilds/{guild_id}`, { body = data, reason = reason })
end

function api.get_guild_channels(self: any, guild_id: string): any
	return self.rest:get(`/guilds/{guild_id}/channels`)
end

function api.create_guild_channel(self: any, guild_id: string, data: { [string]: any }, reason: string?): any
	return self.rest:post(`/guilds/{guild_id}/channels`, { body = data, reason = reason })
end

function api.get_active_guild_threads(self: any, guild_id: string): any
	return self.rest:get(`/guilds/{guild_id}/threads/active`)
end

function api.get_guild_audit_log(self: any, guild_id: string, query: { [string]: any }?): any
	return self.rest:get(`/guilds/{guild_id}/audit-logs`, { query = query })
end

function api.get_guild_invites(self: any, guild_id: string): any
	return self.rest:get(`/guilds/{guild_id}/invites`)
end

-- members

function api.get_guild_member(self: any, guild_id: string, user_id: string): any
	return self.rest:get(`/guilds/{guild_id}/members/{user_id}`)
end

function api.list_guild_members(self: any, guild_id: string, query: { limit: number?, after: string? }?): any
	return self.rest:get(`/guilds/{guild_id}/members`, { query = query })
end

function api.search_guild_members(self: any, guild_id: string, search: string, limit: number?): any
	return self.rest:get(`/guilds/{guild_id}/members/search`, { query = { query = search, limit = limit or 1 } })
end

function api.modify_guild_member(self: any, guild_id: string, user_id: string, data: { [string]: any }, reason: string?): any
	return self.rest:patch(`/guilds/{guild_id}/members/{user_id}`, { body = data, reason = reason })
end

function api.modify_current_member(self: any, guild_id: string, data: { nick: string? }, reason: string?): any
	return self.rest:patch(`/guilds/{guild_id}/members/@me`, { body = data, reason = reason })
end

function api.add_guild_member_role(self: any, guild_id: string, user_id: string, role_id: string, reason: string?): any
	return self.rest:put(`/guilds/{guild_id}/members/{user_id}/roles/{role_id}`, { reason = reason })
end

function api.remove_guild_member_role(self: any, guild_id: string, user_id: string, role_id: string, reason: string?): any
	return self.rest:delete(`/guilds/{guild_id}/members/{user_id}/roles/{role_id}`, { reason = reason })
end

-- kicks a member
function api.remove_guild_member(self: any, guild_id: string, user_id: string, reason: string?): any
	return self.rest:delete(`/guilds/{guild_id}/members/{user_id}`, { reason = reason })
end

api.kick_member = api.remove_guild_member

-- times out a member until `until_iso` (iso 8601), or removes the timeout when nil
function api.timeout_member(self: any, guild_id: string, user_id: string, until_iso: string?, reason: string?): any
	return self.rest:patch(`/guilds/{guild_id}/members/{user_id}`, {
		body = { communication_disabled_until = if until_iso then until_iso else json.null },
		reason = reason,
	})
end

-- bans

function api.get_guild_bans(self: any, guild_id: string, query: { [string]: any }?): any
	return self.rest:get(`/guilds/{guild_id}/bans`, { query = query })
end

function api.get_guild_ban(self: any, guild_id: string, user_id: string): any
	return self.rest:get(`/guilds/{guild_id}/bans/{user_id}`)
end

function api.create_guild_ban(
	self: any,
	guild_id: string,
	user_id: string,
	data: { delete_message_seconds: number? }?,
	reason: string?
): any
	return self.rest:put(`/guilds/{guild_id}/bans/{user_id}`, { body = data or {}, reason = reason })
end

api.ban_member = api.create_guild_ban

function api.remove_guild_ban(self: any, guild_id: string, user_id: string, reason: string?): any
	return self.rest:delete(`/guilds/{guild_id}/bans/{user_id}`, { reason = reason })
end

api.unban_member = api.remove_guild_ban

-- roles

function api.get_guild_roles(self: any, guild_id: string): any
	return self.rest:get(`/guilds/{guild_id}/roles`)
end

function api.create_guild_role(self: any, guild_id: string, data: { [string]: any }?, reason: string?): any
	return self.rest:post(`/guilds/{guild_id}/roles`, { body = data or {}, reason = reason })
end

function api.modify_guild_role(self: any, guild_id: string, role_id: string, data: { [string]: any }, reason: string?): any
	return self.rest:patch(`/guilds/{guild_id}/roles/{role_id}`, { body = data, reason = reason })
end

function api.delete_guild_role(self: any, guild_id: string, role_id: string, reason: string?): any
	return self.rest:delete(`/guilds/{guild_id}/roles/{role_id}`, { reason = reason })
end

-- emojis

function api.list_guild_emojis(self: any, guild_id: string): any
	return self.rest:get(`/guilds/{guild_id}/emojis`)
end

function api.create_guild_emoji(
	self: any,
	guild_id: string,
	data: { name: string, image: string, roles: { string }? },
	reason: string?
): any
	return self.rest:post(`/guilds/{guild_id}/emojis`, { body = data, reason = reason })
end

function api.delete_guild_emoji(self: any, guild_id: string, emoji_id: string, reason: string?): any
	return self.rest:delete(`/guilds/{guild_id}/emojis/{emoji_id}`, { reason = reason })
end

-- webhooks

function api.create_webhook(self: any, channel_id: string, data: { name: string, avatar: string? }, reason: string?): any
	return self.rest:post(`/channels/{channel_id}/webhooks`, { body = data, reason = reason })
end

function api.get_channel_webhooks(self: any, channel_id: string): any
	return self.rest:get(`/channels/{channel_id}/webhooks`)
end

function api.get_guild_webhooks(self: any, guild_id: string): any
	return self.rest:get(`/guilds/{guild_id}/webhooks`)
end

function api.get_webhook(self: any, webhook_id: string): any
	return self.rest:get(`/webhooks/{webhook_id}`)
end

function api.delete_webhook(self: any, webhook_id: string, reason: string?): any
	return self.rest:delete(`/webhooks/{webhook_id}`, { reason = reason })
end

-- `wait` defaults to true so the created message is returned
function api.execute_webhook(
	self: any,
	webhook_id: string,
	webhook_token: string,
	data: message_data,
	query: { wait: boolean?, thread_id: string? }?
): any
	local body, files = prepare_message(data)
	local final_query = util.merge({ wait = true }, query)
	return self.rest:post(`/webhooks/{webhook_id}/{webhook_token}`, {
		body = body,
		files = files,
		query = final_query,
		auth = false,
	})
end

function api.edit_webhook_message(
	self: any,
	webhook_id: string,
	webhook_token: string,
	message_id: string,
	data: message_data
): any
	local body, files = prepare_message(data)
	return self.rest:patch(`/webhooks/{webhook_id}/{webhook_token}/messages/{message_id}`, {
		body = body,
		files = files,
		auth = false,
	})
end

function api.delete_webhook_message(self: any, webhook_id: string, webhook_token: string, message_id: string): any
	return self.rest:delete(`/webhooks/{webhook_id}/{webhook_token}/messages/{message_id}`, { auth = false })
end

-- interactions

-- low level interaction callback. `data` is { type = callback_type, data = {...} }
function api.create_interaction_response(self: any, interaction_id: string, interaction_token: string, data: { [string]: any }): any
	local response = util.copy(data)
	local files = nil
	if type(response.data) == "table" then
		local inner, inner_files = prepare_message(response.data)
		response.data = inner
		files = inner_files
	end
	return self.rest:post(`/interactions/{interaction_id}/{interaction_token}/callback`, {
		body = response,
		files = files,
		auth = false,
	})
end

function api.get_original_interaction_response(self: any, application_id: string, interaction_token: string): any
	return self.rest:get(`/webhooks/{application_id}/{interaction_token}/messages/@original`, { auth = false })
end

function api.edit_original_interaction_response(
	self: any,
	application_id: string,
	interaction_token: string,
	data: message_data
): any
	return api.edit_webhook_message(self, application_id, interaction_token, "@original", data)
end

function api.delete_original_interaction_response(self: any, application_id: string, interaction_token: string): any
	return api.delete_webhook_message(self, application_id, interaction_token, "@original")
end

function api.create_followup_message(self: any, application_id: string, interaction_token: string, data: message_data): any
	local body, files = prepare_message(data)
	return self.rest:post(`/webhooks/{application_id}/{interaction_token}`, {
		body = body,
		files = files,
		auth = false,
	})
end

function api.edit_followup_message(
	self: any,
	application_id: string,
	interaction_token: string,
	message_id: string,
	data: message_data
): any
	return api.edit_webhook_message(self, application_id, interaction_token, message_id, data)
end

function api.delete_followup_message(self: any, application_id: string, interaction_token: string, message_id: string): any
	return api.delete_webhook_message(self, application_id, interaction_token, message_id)
end

-- interaction shortcuts, take the interaction object from `interaction_create`

-- responds with a message. `data` can be a string or message table, add `ephemeral = true` to hide it
function api.reply_interaction(self: any, interaction: { id: string, token: string }, data: message_data): any
	local body = if type(data) == "string" then { content = data } else data
	return api.create_interaction_response(self, interaction.id, interaction.token, {
		type = constants.interaction_callback_type.channel_message_with_source,
		data = body,
	})
end

-- acknowledges the interaction, showing "thinking..." until edit_interaction_reply
function api.defer_interaction(self: any, interaction: { id: string, token: string }, ephemeral: boolean?): any
	return api.create_interaction_response(self, interaction.id, interaction.token, {
		type = constants.interaction_callback_type.deferred_channel_message_with_source,
		data = if ephemeral then { flags = constants.message_flags.ephemeral } else nil,
	})
end

-- acknowledges a component interaction without changing the message
function api.defer_update(self: any, interaction: { id: string, token: string }): any
	return api.create_interaction_response(self, interaction.id, interaction.token, {
		type = constants.interaction_callback_type.deferred_update_message,
	})
end

-- edits the message a component was attached to
function api.update_interaction_message(self: any, interaction: { id: string, token: string }, data: message_data): any
	local body = if type(data) == "string" then { content = data } else data
	return api.create_interaction_response(self, interaction.id, interaction.token, {
		type = constants.interaction_callback_type.update_message,
		data = body,
	})
end

-- opens a modal. `modal` is { custom_id, title, components } or a builder
function api.show_modal(self: any, interaction: { id: string, token: string }, modal: any): any
	return api.create_interaction_response(self, interaction.id, interaction.token, {
		type = constants.interaction_callback_type.modal,
		data = convert_builder(modal),
	})
end

-- answers an autocomplete interaction. choices: { { name, value } }
function api.autocomplete_result(self: any, interaction: { id: string, token: string }, choices: { any }): any
	return api.create_interaction_response(self, interaction.id, interaction.token, {
		type = constants.interaction_callback_type.application_command_autocomplete_result,
		data = { choices = choices },
	})
end

function api.edit_interaction_reply(
	self: any,
	interaction: { application_id: string, token: string },
	data: message_data
): any
	return api.edit_original_interaction_response(self, interaction.application_id, interaction.token, data)
end

function api.delete_interaction_reply(self: any, interaction: { application_id: string, token: string }): any
	return api.delete_original_interaction_response(self, interaction.application_id, interaction.token)
end

function api.followup_interaction(self: any, interaction: { application_id: string, token: string }, data: message_data): any
	return api.create_followup_message(self, interaction.application_id, interaction.token, data)
end

-- application commands

local function require_application_id(self: any, application_id: string?): string
	local id = application_id or self.application_id
	if id == nil then
		error("application id unknown: pass it explicitly or wait for the ready event", 3)
	end
	return id
end

local function convert_commands(commands: { any }): { any }
	local result = {}
	for index, command in commands do
		result[index] = convert_builder(command)
	end
	return result
end

function api.get_global_application_commands(self: any, application_id: string?): any
	local id = require_application_id(self, application_id)
	return self.rest:get(`/applications/{id}/commands`)
end

function api.create_global_application_command(self: any, command: any, application_id: string?): any
	local id = require_application_id(self, application_id)
	return self.rest:post(`/applications/{id}/commands`, { body = convert_builder(command) })
end

function api.edit_global_application_command(self: any, command_id: string, command: any, application_id: string?): any
	local id = require_application_id(self, application_id)
	return self.rest:patch(`/applications/{id}/commands/{command_id}`, { body = convert_builder(command) })
end

function api.delete_global_application_command(self: any, command_id: string, application_id: string?): any
	local id = require_application_id(self, application_id)
	return self.rest:delete(`/applications/{id}/commands/{command_id}`)
end

-- replaces every global command with `commands`
function api.bulk_overwrite_global_application_commands(self: any, commands: { any }, application_id: string?): any
	local id = require_application_id(self, application_id)
	return self.rest:put(`/applications/{id}/commands`, { body = convert_commands(commands) })
end

function api.get_guild_application_commands(self: any, guild_id: string, application_id: string?): any
	local id = require_application_id(self, application_id)
	return self.rest:get(`/applications/{id}/guilds/{guild_id}/commands`)
end

function api.create_guild_application_command(self: any, guild_id: string, command: any, application_id: string?): any
	local id = require_application_id(self, application_id)
	return self.rest:post(`/applications/{id}/guilds/{guild_id}/commands`, { body = convert_builder(command) })
end

function api.edit_guild_application_command(
	self: any,
	guild_id: string,
	command_id: string,
	command: any,
	application_id: string?
): any
	local id = require_application_id(self, application_id)
	return self.rest:patch(`/applications/{id}/guilds/{guild_id}/commands/{command_id}`, {
		body = convert_builder(command),
	})
end

function api.delete_guild_application_command(self: any, guild_id: string, command_id: string, application_id: string?): any
	local id = require_application_id(self, application_id)
	return self.rest:delete(`/applications/{id}/guilds/{guild_id}/commands/{command_id}`)
end

-- replaces every command in one guild, updates instantly (good for testing)
function api.bulk_overwrite_guild_application_commands(
	self: any,
	guild_id: string,
	commands: { any },
	application_id: string?
): any
	local id = require_application_id(self, application_id)
	return self.rest:put(`/applications/{id}/guilds/{guild_id}/commands`, { body = convert_commands(commands) })
end

return api
