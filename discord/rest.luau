--[[
	rest.luau
	http client for the discord rest api.

	- per-route rate limit buckets (x-ratelimit-* headers)
	- global rate limit handling
	- automatic retries for 429, 5xx and network errors
	- requests to the same route run one at a time, in order
	- multipart uploads for files
	- errors are raised as `discord_error` tables with a readable __tostring
]]

local constants = require("./constants")
local json = require("./json")
local util = require("./util")
local platform_module = require("./platform")

type platform = platform_module.platform

export type file = {
	name: string,
	data: string | buffer,
	content_type: string?,
	description: string?,
}

export type request_options = {
	-- request body, encoded as json (or as payload_json when files are sent)
	body: any?,
	query: { [string]: any }?,
	-- shown in the audit log
	reason: string?,
	files: { file }?,
	-- set to false for webhook / interaction token routes
	auth: boolean?,
	headers: { [string]: string }?,
}

export type discord_error = {
	name: "discord_error",
	method: string,
	path: string,
	status: number,
	code: number?,
	message: string,
	errors: any?,
	body: any?,
}

export type rest_options = {
	token: string,
	platform: platform,
	api_base: string?,
	user_agent: string?,
	max_retries: number?,
	-- extra seconds added to every rate limit wait, absorbs clock drift
	rate_limit_offset: number?,
	on_debug: ((message: string) -> ())?,
}

type bucket_state = {
	remaining: number,
	reset_at: number,
}

type route_lock = {
	waiting: { thread },
}

local discord_error_meta = {}
discord_error_meta.__tostring = function(self: discord_error): string
	local code = if self.code then ` (code {self.code})` else ""
	local text = `discord_error: {self.method} {self.path} -> {self.status}{code}: {self.message}`
	if self.errors then
		local ok, encoded = pcall(json.encode, self.errors)
		if ok then
			text ..= `\n{encoded}`
		end
	end
	return text
end

local rest = {}
rest.__index = rest

export type rest = typeof(setmetatable(
	{} :: {
		token: string,
		platform: platform,
		api_base: string,
		user_agent: string,
		max_retries: number,
		rate_limit_offset: number,
		on_debug: ((message: string) -> ())?,
		_route_buckets: { [string]: string },
		_buckets: { [string]: bucket_state },
		_locks: { [string]: route_lock },
		_global_reset_at: number,
	},
	rest
))

-- true if `value` is an error raised by this module
function rest.is_discord_error(value: any): boolean
	return type(value) == "table" and getmetatable(value) == discord_error_meta
end

local function normalize_token(token: string): string
	local trimmed = string.match(token, "^%s*(.-)%s*$") or token
	if string.sub(trimmed, 1, 4) == "Bot " or string.sub(trimmed, 1, 7) == "Bearer " then
		return trimmed
	end
	return "Bot " .. trimmed
end

function rest.new(options: rest_options): rest
	assert(type(options.token) == "string" and #options.token > 0, "rest.new: token is required")
	assert(options.platform, "rest.new: platform is required")

	return setmetatable({
		token = normalize_token(options.token),
		platform = options.platform,
		api_base = options.api_base or constants.api_base,
		user_agent = options.user_agent or constants.user_agent,
		max_retries = options.max_retries or 3,
		rate_limit_offset = options.rate_limit_offset or 0.05,
		on_debug = options.on_debug,
		_route_buckets = {},
		_buckets = {},
		_locks = {},
		_global_reset_at = 0,
	}, rest)
end

local function debug_log(self: rest, message: string)
	if self.on_debug then
		self.on_debug(`[rest] {message}`)
	end
end

-- builds a rate limit route key. snowflakes are replaced by ":id" except the
-- "major parameter" (channel, guild or webhook id), which discord buckets by.
-- reaction routes share one bucket per message.
function rest.route_key(method: string, path: string): string
	local route = string.gsub(path, "%?.*$", "")

	local major = ""
	local major_kind, major_id = string.match(route, "^/(channels)/(%d+)")
	if not major_kind then
		major_kind, major_id = string.match(route, "^/(guilds)/(%d+)")
	end
	if not major_kind then
		major_kind, major_id = string.match(route, "^/(webhooks)/(%d+)")
	end
	if not major_kind then
		major_kind, major_id = string.match(route, "^/(interactions)/(%d+)")
	end
	if major_kind then
		major = `{major_kind}/{major_id}`
	end

	-- webhook and interaction tokens are secret and unique, collapse them
	route = string.gsub(route, "^/webhooks/(%d+)/[^/]+", "/webhooks/%1/:token")
	route = string.gsub(route, "^/interactions/(%d+)/[^/]+", "/interactions/%1/:token")
	route = string.gsub(route, "/reactions/.*$", "/reactions/:reaction")
	route = string.gsub(route, "/%d+", "/:id")

	-- message deletes have their own bucket on discord's side
	local key = `{method} {route} [{major}]`
	if method == "DELETE" and string.match(route, "/messages/:id$") then
		key ..= " delete"
	end
	return key
end

local function now(self: rest): number
	return self.platform.clock()
end

local function acquire_lock(self: rest, key: string)
	local lock = self._locks[key]
	if lock == nil then
		self._locks[key] = { waiting = {} }
		return
	end
	table.insert(lock.waiting, coroutine.running())
	coroutine.yield()
end

local function release_lock(self: rest, key: string)
	local lock = self._locks[key]
	if lock == nil then
		return
	end
	local next_thread = table.remove(lock.waiting, 1)
	if next_thread then
		self.platform.spawn(next_thread)
	else
		self._locks[key] = nil
	end
end

local function bucket_key(self: rest, route_key: string): string?
	local hash = self._route_buckets[route_key]
	if hash == nil then
		return nil
	end
	local major = string.match(route_key, "%[(.-)%]") or ""
	return `{hash}:{major}`
end

local function wait_for_rate_limits(self: rest, route_key: string)
	local global_wait = self._global_reset_at - now(self)
	if global_wait > 0 then
		debug_log(self, `global rate limit, waiting {global_wait}s`)
		self.platform.wait(global_wait)
	end

	local key = bucket_key(self, route_key)
	if key then
		local state = self._buckets[key]
		if state and state.remaining <= 0 then
			local bucket_wait = state.reset_at - now(self)
			if bucket_wait > 0 then
				debug_log(self, `bucket {key} exhausted, waiting {bucket_wait}s`)
				self.platform.wait(bucket_wait)
			end
		end
	end
end

local function update_rate_limits(self: rest, route_key: string, headers: { [string]: string })
	local hash = headers["x-ratelimit-bucket"]
	if hash then
		self._route_buckets[route_key] = hash
	end

	local key = bucket_key(self, route_key)
	local remaining = tonumber(headers["x-ratelimit-remaining"])
	local reset_after = tonumber(headers["x-ratelimit-reset-after"])
	if key and remaining and reset_after then
		local state = self._buckets[key]
		if state == nil then
			state = { remaining = remaining, reset_at = 0 }
			self._buckets[key] = state
		end
		state.remaining = remaining
		state.reset_at = now(self) + reset_after + self.rate_limit_offset
	end
end

local function build_multipart(body: any, files: { file }, boundary: string): string
	local payload = if body then util.copy(body) else {}

	-- describe each file in `attachments` unless the caller already did
	if payload.attachments == nil then
		local attachments = {}
		for index, file in files do
			table.insert(attachments, {
				id = index - 1,
				filename = file.name,
				description = file.description,
			})
		end
		payload.attachments = attachments
	end

	local parts = {}
	table.insert(parts, `--{boundary}\r\n`)
	table.insert(parts, 'Content-Disposition: form-data; name="payload_json"\r\n')
	table.insert(parts, "Content-Type: application/json\r\n\r\n")
	table.insert(parts, json.encode(payload))
	table.insert(parts, "\r\n")

	for index, file in files do
		local data = file.data
		local content = if type(data) == "buffer" then buffer.tostring(data) else data
		local safe_name = string.gsub(file.name, '[\r\n"]', "_")
		table.insert(parts, `--{boundary}\r\n`)
		table.insert(parts, `Content-Disposition: form-data; name="files[{index - 1}]"; filename="{safe_name}"\r\n`)
		table.insert(parts, `Content-Type: {file.content_type or "application/octet-stream"}\r\n\r\n`)
		table.insert(parts, content)
		table.insert(parts, "\r\n")
	end

	table.insert(parts, `--{boundary}--\r\n`)
	return table.concat(parts)
end

local function make_error(method: string, path: string, response: platform_module.http_response, decoded: any): discord_error
	local message = response.status_message
	local code = nil
	local errors = nil
	if type(decoded) == "table" then
		message = decoded.message or message
		code = decoded.code
		errors = decoded.errors
	elseif response.body ~= "" then
		message = response.body
	end

	return setmetatable({
		name = "discord_error",
		method = method,
		path = path,
		status = response.status_code,
		code = code,
		message = message,
		errors = errors,
		body = decoded,
	}, discord_error_meta) :: any
end

local function decode_body(response: platform_module.http_response): any
	if response.body == "" then
		return nil
	end
	local content_type = response.headers["content-type"] or ""
	if string.find(content_type, "application/json", 1, true) then
		local ok, decoded = pcall(json.decode, response.body)
		if ok then
			return decoded
		end
	end
	return response.body
end

local function perform(self: rest, method: string, path: string, options: request_options, route_key: string): any
	local url = self.api_base .. path .. util.build_query(options.query)

	local headers: { [string]: string } = {
		["User-Agent"] = self.user_agent,
	}
	if options.auth ~= false then
		headers["Authorization"] = self.token
	end
	if options.reason then
		headers["X-Audit-Log-Reason"] = util.url_encode(options.reason)
	end
	if options.headers then
		for key, value in options.headers do
			headers[key] = value
		end
	end

	local body: string? = nil
	if options.files and #options.files > 0 then
		local boundary = "luau_discord_" .. util.random_hex(24)
		headers["Content-Type"] = `multipart/form-data; boundary={boundary}`
		body = build_multipart(options.body, options.files, boundary)
	elseif options.body ~= nil then
		headers["Content-Type"] = "application/json"
		body = json.encode(options.body)
	end

	local attempts = 0
	local rate_limited_attempts = 0

	while true do
		wait_for_rate_limits(self, route_key)

		local ok, response_or_error = pcall(self.platform.http_request, {
			url = url,
			method = method,
			headers = headers,
			body = body,
		})

		if not ok then
			attempts += 1
			if attempts > self.max_retries then
				error(`rest request {method} {path} failed: {response_or_error}`, 0)
			end
			debug_log(self, `network error on {method} {path}, retry {attempts}: {response_or_error}`)
			self.platform.wait(attempts)
			continue
		end

		local response = response_or_error :: platform_module.http_response
		update_rate_limits(self, route_key, response.headers)

		local status = response.status_code

		if status == 429 then
			rate_limited_attempts += 1
			local decoded = decode_body(response)
			local retry_after = tonumber(response.headers["retry-after"]) or 1
			if type(decoded) == "table" and type(decoded.retry_after) == "number" then
				retry_after = decoded.retry_after
			end
			local is_global = response.headers["x-ratelimit-global"] ~= nil
				or (type(decoded) == "table" and decoded.global == true)

			if is_global then
				self._global_reset_at = now(self) + retry_after + self.rate_limit_offset
			end

			if rate_limited_attempts > self.max_retries + 2 then
				error(make_error(method, path, response, decoded), 0)
			end

			debug_log(self, `429 on {method} {path} (global: {is_global}), retrying in {retry_after}s`)
			self.platform.wait(retry_after + self.rate_limit_offset)
			continue
		end

		if status >= 500 and status < 600 then
			attempts += 1
			if attempts <= self.max_retries then
				debug_log(self, `{status} on {method} {path}, retry {attempts}`)
				self.platform.wait(attempts)
				continue
			end
		end

		local decoded = decode_body(response)
		if status >= 200 and status < 300 then
			return decoded
		end

		error(make_error(method, path, response, decoded), 0)
	end
end

-- sends a request and returns the decoded json response (nil for 204).
-- raises a `discord_error` for non 2xx responses.
function rest.request(self: rest, method: string, path: string, options: request_options?): any
	local request_options: request_options = options or {}
	local upper_method = string.upper(method)
	local route_key = rest.route_key(upper_method, path)

	acquire_lock(self, route_key)
	local ok, result = pcall(perform, self, upper_method, path, request_options, route_key)
	release_lock(self, route_key)

	if not ok then
		error(result, 0)
	end
	return result
end

function rest.get(self: rest, path: string, options: request_options?): any
	return self:request("GET", path, options)
end

function rest.post(self: rest, path: string, options: request_options?): any
	return self:request("POST", path, options)
end

function rest.patch(self: rest, path: string, options: request_options?): any
	return self:request("PATCH", path, options)
end

function rest.put(self: rest, path: string, options: request_options?): any
	return self:request("PUT", path, options)
end

function rest.delete(self: rest, path: string, options: request_options?): any
	return self:request("DELETE", path, options)
end

return rest
