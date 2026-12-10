-- URL 解析与相对引用解析：ws / wss / http / https 共用。
--
-- 只覆盖客户端需要的部分：scheme / host / port / path / query，IPv6 用方括号，
-- 拒绝 userinfo；不支持的能力直接报错，不做静默降级。
local M = {}

local DEFAULT_PORT = {
	ws = 80,
	http = 80,
	wss = 443,
	https = 443,
}

-- 去掉 fragment，拆出 query（fragment 对客户端无意义）
local function split_tail(tail)
	local hash = tail:find("#", 1, true)
	if hash then
		tail = tail:sub(1, hash - 1)
	end
	local query
	local q = tail:find("?", 1, true)
	if q then
		query = tail:sub(q + 1)
		tail = tail:sub(1, q - 1)
	end
	return tail, query
end

function M.parse(s)
	if type(s) ~= "string" then
		return nil, "url must be a string"
	end
	-- 空白与控制字符一律拒绝，避免把 CRLF 带进请求行/头
	if s:find("[%z\1-\32\127]") then
		return nil, "invalid character in url"
	end
	local scheme, rest = s:match("^([%a][%w%+%-%.]*)://(.*)$")
	if not scheme then
		return nil, "missing scheme: " .. s
	end
	scheme = scheme:lower()
	local default_port = DEFAULT_PORT[scheme]
	if not default_port then
		return nil, "unsupported scheme: " .. scheme
	end

	local authority, tail = rest:match("^([^/%?#]*)(.*)$")
	if not authority or authority == "" then
		return nil, "missing host: " .. s
	end
	if authority:find("@", 1, true) then
		return nil, "userinfo not supported: " .. s
	end

	local host, port
	if authority:sub(1, 1) == "[" then
		local h, p = authority:match("^%[([^%]]+)%]:?(%d*)$")
		if not h then
			return nil, "bad ipv6 authority: " .. authority
		end
		host, port = h, p
	else
		local h, p = authority:match("^([^:]*):?(%d*)$")
		if not h or h == "" then
			return nil, "bad host: " .. authority
		end
		host, port = h, p
	end

	local port_num = default_port
	if port ~= "" then
		port_num = tonumber(port)
		if not port_num or port_num < 1 or port_num > 65535 then
			return nil, "bad port: " .. tostring(port)
		end
	end

	local path, query = split_tail(tail)
	if path == "" then
		path = "/"
	end
	if path:sub(1, 1) ~= "/" then
		return nil, "bad path: " .. path
	end

	local display = host
	if host:find(":", 1, true) then
		display = "[" .. host .. "]"
	end
	local host_header = display
	if port_num ~= default_port then
		host_header = display .. ":" .. port_num
	end

	return {
		scheme = scheme,
		host = host,
		port = port_num,
		path = path,
		query = query,
		host_header = host_header,
		-- 连接池 key：同一 origin 才能复用连接
		origin = scheme .. "://" .. display .. ":" .. port_num,
	}
end

-- RFC 3986 的 remove_dot_segments，只处理绝对路径
local function normalize(path)
	local out = {}
	for seg in path:gmatch("[^/]+") do
		if seg == ".." then
			if #out > 0 then
				out[#out] = nil
			end
		elseif seg ~= "." then
			out[#out + 1] = seg
		end
	end
	local p = "/" .. table.concat(out, "/")
	local trailing = path:sub(-1) == "/" or path:match("%.%.?$") ~= nil
	if trailing and p ~= "/" then
		p = p .. "/"
	end
	return p
end

local function join(scheme, host_header, path, query)
	return scheme .. "://" .. host_header .. path .. (query and ("?" .. query) or "")
end

-- 把 ref 解析成绝对 URL 字符串（Redirect 的 Location 用）。
-- base 可以是字符串或已经 parse 过的表。
function M.resolve(base, ref)
	local b = base
	if type(b) == "string" then
		local err
		b, err = M.parse(b)
		if not b then
			return nil, err
		end
	end
	if type(ref) ~= "string" or ref == "" then
		return join(b.scheme, b.host_header, b.path, b.query)
	end
	if ref:match("^[%a][%w%+%-%.]*://") then
		return ref
	end
	if ref:sub(1, 2) == "//" then
		return b.scheme .. ":" .. ref
	end

	local tail, query = split_tail(ref)
	if ref:sub(1, 1) == "#" or (tail == "" and query == nil) then
		return join(b.scheme, b.host_header, b.path, b.query)
	end
	if tail == "" then
		-- "?a=1"：只换 query
		return join(b.scheme, b.host_header, b.path, query)
	end

	local path
	if tail:sub(1, 1) == "/" then
		path = normalize(tail)
	else
		local dir = b.path:match("^(.*/)") or "/"
		path = normalize(dir .. tail)
	end
	return join(b.scheme, b.host_header, path, query)
end

return M
