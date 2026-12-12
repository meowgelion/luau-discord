--[[
	fake_platform.luau
	a deterministic platform for tests: queued http responses, scripted
	websockets and a manual scheduler. nothing touches the network.

	- `spawn` runs functions right away on a new coroutine
	- `wait` inside a spawned coroutine parks it until `step()` is called,
	  `wait` on the main thread only records the time and returns
]]

local fake_platform = {}

export type fake_socket = {
	messages: { string },
	sent: { string },
	closed: boolean,
	server_close_code: number?,
	client_close_code: number?,
}

function fake_platform.new()
	local state = {
		requests = {} :: { any },
		responses = {} :: { any },
		waits = {} :: { number },
		sockets = {} :: { fake_socket },
		connected_urls = {} :: { string },
		parked = {} :: { thread },
		spawned = {} :: { [thread]: boolean },
		cancelled = {} :: { [thread]: boolean },
		delayed = {} :: { { seconds: number, callback: (...any) -> ...any, args: { any } } },
		errors = {} :: { string },
		now = 0,
	}

	local platform = {}

	-- queues an http response. `status` defaults to 200, tables are json encoded by the caller.
	function state.queue_response(status: number?, body: string?, headers: { [string]: string }?)
		local final_headers = headers or {}
		if body and body ~= "" and final_headers["content-type"] == nil then
			final_headers["content-type"] = "application/json"
		end
		local code = status or 200
		table.insert(state.responses, {
			ok = code >= 200 and code < 300,
			status_code = code,
			status_message = "fake",
			headers = final_headers,
			body = body or "",
		})
	end

	-- queues a scripted websocket. the socket yields `messages` in order, then
	-- reports `close_code` as the server close code.
	function state.queue_socket(messages: { string }, close_code: number?): fake_socket
		local socket = {
			messages = table.clone(messages),
			sent = {},
			closed = false,
			server_close_code = close_code,
			client_close_code = nil,
		}
		table.insert(state.sockets, socket)
		return socket
	end

	-- resumes every parked coroutine once
	function state.step()
		local parked = state.parked
		state.parked = {}
		for _, thread in parked do
			if not state.cancelled[thread] and coroutine.status(thread) == "suspended" then
				local ok, err = coroutine.resume(thread)
				if not ok then
					table.insert(state.errors, tostring(err))
				end
			end
		end
	end

	local socket_index = 0

	platform.http_request = function(request)
		table.insert(state.requests, request)
		local response = table.remove(state.responses, 1)
		if response == nil then
			error(`fake platform: no response queued for {request.method} {request.url}`)
		end
		return response
	end

	platform.websocket_connect = function(url: string)
		table.insert(state.connected_urls, url)
		socket_index += 1
		local socket = state.sockets[socket_index]
		if socket == nil then
			error("fake platform: no socket queued")
		end
		return {
			send = function(message: string)
				if socket.closed then
					error("socket is closed")
				end
				table.insert(socket.sent, message)
			end,
			receive = function(): string?
				if socket.closed then
					return nil
				end
				local message = table.remove(socket.messages, 1)
				if message == nil then
					socket.closed = true
				end
				return message
			end,
			close = function(code: number?)
				if not socket.closed then
					socket.closed = true
					socket.client_close_code = code
				end
			end,
			close_code = function(): number?
				return socket.client_close_code or socket.server_close_code
			end,
		}
	end

	platform.spawn = function(callback, ...)
		if type(callback) == "thread" then
			local ok, err = coroutine.resume(callback, ...)
			if not ok then
				table.insert(state.errors, tostring(err))
			end
			return callback
		end
		local thread = coroutine.create(callback)
		state.spawned[thread] = true
		local ok, err = coroutine.resume(thread, ...)
		if not ok then
			table.insert(state.errors, tostring(err))
		end
		return thread
	end

	platform.delay = function(seconds, callback, ...)
		table.insert(state.delayed, { seconds = seconds, callback = callback, args = { ... } })
		return coroutine.create(function() end)
	end

	platform.wait = function(seconds: number)
		table.insert(state.waits, seconds)
		state.now += seconds
		local current = coroutine.running()
		if state.spawned[current] then
			table.insert(state.parked, current)
			coroutine.yield()
		end
	end

	platform.cancel = function(thread: thread)
		state.cancelled[thread] = true
	end

	platform.clock = function(): number
		return state.now
	end

	platform.time = function(): number
		return 1700000000 + state.now
	end

	state.platform = platform
	return state
end

return fake_platform
