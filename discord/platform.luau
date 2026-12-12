--[[
	platform.luau
	everything runtime-specific lives here so the rest of the library is plain
	luau. the default platform targets lune (https://lune-org.github.io).

	to run on another runtime, or to mock things in tests, pass your own table
	with the same fields as `options.platform` when creating a client.
]]

local util = require("./util")

export type http_request = {
	url: string,
	method: string,
	headers: { [string]: string },
	body: string?,
}

export type http_response = {
	ok: boolean,
	status_code: number,
	status_message: string,
	-- header names are always lowercase
	headers: { [string]: string },
	body: string,
}

export type websocket = {
	send: (message: string) -> (),
	-- yields until the next message, returns nil once the socket closed
	receive: () -> string?,
	close: (code: number?) -> (),
	close_code: () -> number?,
}

export type platform = {
	http_request: (request: http_request) -> http_response,
	websocket_connect: (url: string) -> websocket,
	-- runs a function (or resumes a thread) on a new thread right away
	spawn: (callback: ((...any) -> ...any) | thread, ...any) -> thread,
	-- runs a function after `seconds`
	delay: (seconds: number, callback: (...any) -> ...any, ...any) -> thread,
	-- yields the current thread for `seconds`
	wait: (seconds: number) -> (),
	cancel: (thread: thread) -> (),
	-- monotonic clock in seconds
	clock: () -> number,
	-- unix time in seconds
	time: () -> number,
}

local platform = {}

local lune_platform: platform? = nil

-- builds the lune platform. modules are required lazily so the library can be
-- loaded on runtimes that do not have `@lune/*` when a custom platform is used.
function platform.lune(): platform
	if lune_platform then
		return lune_platform
	end

	local net = (require :: any)("@lune/net")
	local task = (require :: any)("@lune/task")

	local socket_fn = net.socket or net.websocket

	local result: platform = {
		http_request = function(request: http_request): http_response
			local response = net.request({
				url = request.url,
				method = request.method,
				headers = request.headers,
				body = request.body,
			})
			return {
				ok = response.ok,
				status_code = response.statusCode,
				status_message = response.statusMessage or "",
				headers = util.lowercase_keys(response.headers),
				body = response.body or "",
			}
		end,

		websocket_connect = function(url: string): websocket
			local socket = socket_fn(url)
			return {
				send = function(message: string)
					socket:send(message)
				end,
				receive = function(): string?
					local message = socket:next()
					if message == nil then
						return nil
					end
					if type(message) == "buffer" then
						return buffer.tostring(message)
					end
					return message
				end,
				close = function(code: number?)
					socket:close(code)
				end,
				close_code = function(): number?
					return socket.closeCode
				end,
			}
		end,

		spawn = function(callback, ...)
			return task.spawn(callback, ...)
		end,
		delay = function(seconds, callback, ...)
			return task.delay(seconds, callback, ...)
		end,
		wait = function(seconds)
			task.wait(seconds)
		end,
		cancel = function(thread)
			task.cancel(thread)
		end,
		clock = os.clock,
		time = os.time,
	}

	lune_platform = result
	return result
end

-- returns `custom` when given, otherwise the lune platform
function platform.resolve(custom: platform?): platform
	if custom then
		return custom
	end
	return platform.lune()
end

return platform
