-- 网络传输底座：native 用 lsocket（cloudwu/lsocket submodule），
-- Web 端在加载失败时换成 netjs 桥（wasm side module），上层接口不变。
--
-- 适配目标（websocket.lua / http_conn.lua 只依赖这 4 个方法，全部非阻塞）：
--   sock:status()     -> "connecting" | "open" | "closed" | "error"
--   sock:recv(max)    -> data | nil, "again" | nil, "closed" | nil, "error"
--   sock:try_send(str)-> n(已写字节数) | nil, "again" | nil, "closed"
--   sock:close()
local M = {}

-- 游戏内 lsocket 是 extlua 外部模块（dylib 并入 lua API 替身，不依赖引擎导出符号），
-- 由 soluna.extlua.load 按需加载；宿主 lua 下（make test-ws）退回普通 C 模块。
local has_extlua, extlua = pcall(require, "soluna.extlua")
local default_cpath = has_extlua and "./build/lib/?.dylib;./build/lib/?.so;./build/lib/?.dll"
	or "./build/lib/test/?.dylib;./build/lib/test/?.so;./build/lib/test/?.dll"
local extra = os.getenv("PVZ_NET_CPATH") or default_cpath
package.cpath = package.cpath .. ";" .. extra

local function load_lsocket()
	local path = package.searchpath("lsocket", package.cpath)
	if not path then
		return nil, "lsocket not found (run: make lsocket)"
	end
	if not has_extlua then
		return require "lsocket"
	end
	local init, err = package.loadlib(path, "extlua_init")
	if not init then
		return nil, err
	end
	extlua.load(init)
	return require "lsocket"
end

local ok, ls, load_err = pcall(load_lsocket)
if ok and ls then
	M.backend = ls
else
	M.load_error = tostring(ok and load_err or ls)
end

local tls_module
local function load_tls()
	local path = package.searchpath("tls", package.cpath)
	if not path then
		return nil, "tls not found (run: make tls)"
	end
	if not has_extlua then
		return require "tls"
	end
	local init, err = package.loadlib(path, "extlua_init")
	if not init then
		return nil, err
	end
	extlua.load(init)
	return require "soluna.tls"
end

local function get_tls()
	if tls_module ~= nil then
		return tls_module
	end
	local ok2, mod, err = pcall(load_tls)
	if not ok2 then
		return nil, tostring(mod)
	end
	if not mod then
		return nil, err
	end
	tls_module = mod
	return mod
end

function M.tls_available()
	return package.searchpath("tls", package.cpath) ~= nil
end

function M.available()
	return M.backend ~= nil
end

local Wrap = {}
Wrap.__index = Wrap

local function wrap(raw)
	return setmetatable({ raw = raw, state = "connecting", err = nil }, Wrap)
end

local function ready_read(raw)
	local r = ls.select({ raw }, 0)
	return r and #r > 0
end

local function ready_write(raw)
	local _, w = ls.select(nil, { raw }, 0)
	return w and #w > 0
end

function Wrap:status()
	if self.state == "connecting" then
		if ready_write(self.raw) then
			local ok2, err = self.raw:status()
			if ok2 then
				self.state = "open"
			else
				self.state = "error"
				self.err = err
			end
		end
	elseif self.state == "open" then
		-- 可读不代表关闭，只有 recv 返回 nil 才能确认
		self.readable = ready_read(self.raw)
	end
	return self.state
end

function Wrap:recv(max)
	if self.state ~= "open" then
		return nil, self.state
	end
	local d = self.raw:recv(max or 8192)
	if d == false then
		return nil, "again"
	elseif d == nil then
		self.state = "closed"
		return nil, "closed"
	elseif type(d) == "string" then
		return d
	end
	return nil, "again"
end

function Wrap:try_send(data)
	if self.state ~= "open" then
		return nil, self.state
	end
	if #data == 0 then
		return 0
	end
	local n, err = self.raw:send(data)
	if type(n) == "number" then
		return n
	elseif n == false then
		return nil, "again"
	end
	self.state = "closed"
	return nil, err or "closed"
end

function Wrap:close()
	if self.raw and self.state ~= "closed" then
		pcall(self.raw.close, self.raw)
	end
	self.state = "closed"
end

-- 支持 local sock <close> = socket.connect(...)
Wrap.__close = Wrap.close

function M.connect(host, port, opts)
	if opts ~= nil and type(opts) ~= "table" then
		return nil, "opts must be a table"
	end
	if not M.backend then
		return nil, "lsocket missing: " .. tostring(M.load_error) .. " (run: make lsocket)"
	end
	local raw, err = M.backend.connect(host, port)
	if not raw then
		return nil, err
	end
	local wrapped = wrap(raw)
	if opts and opts.tls then
		local mod, terr = get_tls()
		if not mod then
			wrapped:close()
			return nil, tostring(terr)
		end
		local ok2, sock = pcall(mod.wrap, wrapped, opts.server_name or host, opts)
		if not ok2 then
			wrapped:close()
			return nil, tostring(sock)
		end
		if not sock then
			wrapped:close()
			return nil, "tls wrap failed"
		end
		return sock
	end
	return wrapped
end

return M