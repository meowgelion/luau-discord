--[[
	emitter.luau
	minimal event emitter. listeners run through a `spawn` function so a
	listener that yields (for example one that calls the rest api) never blocks
	the gateway read loop.
]]

export type listener = (...any) -> ()

export type connection = {
	connected: boolean,
	disconnect: (self: connection) -> (),
}

local emitter = {}
emitter.__index = emitter

export type emitter = typeof(setmetatable(
	{} :: {
		_listeners: { [string]: { { callback: listener, once: boolean, connection: connection } } },
		_spawn: (callback: listener, ...any) -> (),
	},
	emitter
))

local function default_spawn(callback: listener, ...: any)
	callback(...)
end

function emitter.new(spawn: ((callback: listener, ...any) -> ())?): emitter
	return setmetatable({
		_listeners = {},
		_spawn = spawn or default_spawn,
	}, emitter)
end

local function add_listener(self: emitter, event: string, callback: listener, once: boolean): connection
	assert(type(event) == "string", "event name must be a string")
	assert(type(callback) == "function", "callback must be a function")

	local list = self._listeners[event]
	if list == nil then
		list = {}
		self._listeners[event] = list
	end

	local connection = {
		connected = true,
	} :: any

	local entry = { callback = callback, once = once, connection = connection }

	function connection.disconnect(conn: connection)
		if not conn.connected then
			return
		end
		conn.connected = false
		local current = self._listeners[event]
		if current then
			local index = table.find(current, entry)
			if index then
				table.remove(current, index)
			end
		end
	end

	table.insert(list, entry)
	return connection
end

-- runs `callback` every time `event` is emitted
function emitter.on(self: emitter, event: string, callback: listener): connection
	return add_listener(self, event, callback, false)
end

-- runs `callback` the next time `event` is emitted
function emitter.once(self: emitter, event: string, callback: listener): connection
	return add_listener(self, event, callback, true)
end

-- removes one callback, or every callback of an event when none is given
function emitter.off(self: emitter, event: string, callback: listener?)
	local list = self._listeners[event]
	if list == nil then
		return
	end
	for index = #list, 1, -1 do
		local entry = list[index]
		if callback == nil or entry.callback == callback then
			entry.connection.connected = false
			table.remove(list, index)
		end
	end
end

-- number of listeners for an event
function emitter.listener_count(self: emitter, event: string): number
	local list = self._listeners[event]
	return if list then #list else 0
end

-- calls every listener of `event`, returns true if there was at least one
function emitter.emit(self: emitter, event: string, ...: any): boolean
	local list = self._listeners[event]
	if list == nil or #list == 0 then
		return false
	end

	-- copy so listeners can disconnect themselves while we iterate
	local snapshot = table.clone(list)
	for _, entry in snapshot do
		-- skip listeners removed by an earlier listener during this emit
		if entry.connection.connected then
			if entry.once then
				entry.connection:disconnect()
			end
			self._spawn(entry.callback, ...)
		end
	end
	return true
end

return emitter
