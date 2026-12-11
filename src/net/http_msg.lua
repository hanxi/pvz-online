-- HTTP/1.1 报文编解码：请求拼装 + 响应增量解析（无 IO，可单独测试）。
--
-- 解析器按「喂 chunk」推进，每帧由 http_conn 调用：
--   local p = http_msg.new_parser { method = "GET" }
--   local resp, err = p:feed(recv_data)
--   local resp, err = p:finish()        -- 对端关闭时收尾（close-delimited body）
--
-- 只支持客户端需要的子集：不支持 obs-fold、gzip、HTTP/2、pipelining；
-- 响应里的 1xx 中间响应会被丢弃后继续等最终响应。
local M = {}

-- 这些头由客户端托管，业务传进来直接报错，避免拼出歧义报文
local MANAGED = {
	host = true,
	connection = true,
	["content-length"] = true,
	["transfer-encoding"] = true,
	["accept-encoding"] = true,
	["user-agent"] = true,
}

local function canonical(name)
	return (name:lower():gsub("(%a)([%w']*)", function(a, b)
		return a:upper() .. b
	end))
end
M.canonical = canonical

function M.validate(req)
	for name, value in pairs(req.headers or {}) do
		local text = tostring(name)
		local lower = text:lower()
		if MANAGED[lower] then
			return nil, "managed header: " .. lower
		end
		if not text:match("^[%w%-%._]+$") then
			return nil, "bad header name: " .. text
		end
		local sv = tostring(value)
		-- 除 HTAB 外的控制字符（含 CR/LF/NUL）一律拒绝，避免拼出歧义报文
		if sv:find("[%z\1-\8\10-\31\127]") then
			return nil, "bad header value: " .. lower
		end
	end
	return true
end

function M.build_request(req)
	local u = req.url
	local target = u.path
	if u.query and u.query ~= "" then
		target = target .. "?" .. u.query
	end

	local ok, verr = M.validate(req)
	if not ok then
		return nil, verr
	end

	local user = {}
	for name, value in pairs(req.headers or {}) do
		user[#user + 1] = { canonical(tostring(name)), tostring(value) }
	end
	table.sort(user, function(a, b)
		return a[1] < b[1]
	end)

	local lines = { req.method .. " " .. target .. " HTTP/1.1" }
	local function add(name, value)
		lines[#lines + 1] = name .. ": " .. value
	end
	add("Host", u.host_header)
	add("User-Agent", req.user_agent or "pvz-soluna/1")
	add("Accept-Encoding", "identity")
	add("Connection", req.keep_alive and "keep-alive" or "close")
	for _, h in ipairs(user) do
		add(h[1], h[2])
	end
	if req.body ~= nil then
		add("Content-Length", tostring(#req.body))
	end
	lines[#lines + 1] = ""
	lines[#lines + 1] = ""

	return table.concat(lines, "\r\n") .. (req.body or "")
end

local Parser = {}
Parser.__index = Parser

function M.new_parser(opts)
	opts = opts or {}
	return setmetatable({
		buf = "",
		state = "head",
		method = (opts.method or "GET"):upper(),
		max_head = opts.max_head or 64 * 1024,
		max_body = opts.max_body or 32 * 1024 * 1024,
		chunks = {},
		size = 0,
		scan_from = 1,
	}, Parser)
end

local function find_head_end(buf, from)
	local crlf = buf:find("\r\n\r\n", from or 1, true)
	local lf = buf:find("\n\n", from or 1, true)
	if crlf and lf then
		return crlf <= lf and crlf or lf, crlf <= lf and 4 or 2
	elseif crlf then
		return crlf, 4
	elseif lf then
		return lf, 2
	end
end

local function parse_head(block)
	local lines = {}
	for line in block:gmatch("[^\r\n]+") do
		lines[#lines + 1] = line
	end
	local first = lines[1]
	if not first then
		return nil, "empty response"
	end
	local version, status, reason = first:match("^HTTP/(%d%.%d) (%d%d%d) ?(.*)$")
	if not version then
		return nil, "bad status line: " .. tostring(first)
	end
	if version ~= "1.0" and version ~= "1.1" then
		return nil, "unsupported version: " .. version
	end

	local headers = {}
	for i = 2, #lines do
		local line = lines[i]
		if line:match("^[ \t]") then
			return nil, "obs-fold not supported"
		end
		local name, value = line:match("^([^:]+):[ \t]*(.-)[ \t]*$")
		if not name then
			return nil, "bad header: " .. line
		end
		name = name:lower()
		if name == "" or name:find("[^%w%-%._]") then
			return nil, "bad header name: " .. name
		end
		value = value:gsub("[\r\n]", "")
		local old = headers[name]
		if old == nil then
			headers[name] = value
		elseif name == "set-cookie" then
			if type(old) == "table" then
				old[#old + 1] = value
			else
				headers[name] = { old, value }
			end
		else
			headers[name] = old .. ", " .. value
		end
	end

	local resp = {
		version = version,
		status = tonumber(status),
		reason = reason,
		headers = headers,
	}
	resp.ok = resp.status >= 200 and resp.status < 300
	local connection = headers.connection
	if type(connection) == "string" then
		connection = connection:lower()
	else
		connection = ""
	end
	if version == "1.1" then
		resp.keep_alive = not connection:find("close", 1, true)
	else
		resp.keep_alive = connection:find("keep-alive", 1, true) ~= nil
	end
	return resp
end

local function content_length(headers)
	local value = headers["content-length"]
	if not value then
		return nil
	end
	if type(value) == "table" then
		return nil, "bad content-length"
	end
	local first
	for raw in value:gmatch("[^,]+") do
		-- Lua 5.5 的泛型 for 控制变量默认是 const，不能在循环体里重赋值。
		local part = raw:match("^%s*(.-)%s*$")
		if not part:match("^%d+$") then
			return nil, "bad content-length"
		end
		if first and first ~= part then
			return nil, "conflicting content-length"
		end
		first = part
	end
	return tonumber(first)
end

function Parser:_add_body(piece)
	if self.size + #piece > self.max_body then
		return nil, "body too large"
	end
	self.size = self.size + #piece
	self.chunks[#self.chunks + 1] = piece
	return true
end

function Parser:_done()
	local resp = self.resp
	resp.body = table.concat(self.chunks)
	self.chunks = {}
	self.state = "done"
	return resp
end

function Parser:feed(data)
	if data and #data > 0 then
		self.buf = self.buf .. data
	end
	while true do
		local st = self.state
		if st == "done" then
			if #self.buf > 0 then
				return nil, "trailing data after response"
			end
			return self.resp
		elseif st == "head" then
			local pos, skip = find_head_end(self.buf, self.scan_from)
			if not pos then
				-- 下次从尾部附近重新扫，避免逐字节喂时 O(n²)
				self.scan_from = math.max(1, #self.buf - 3)
				if #self.buf > self.max_head then
					return nil, "response head too large"
				end
				return nil
			end
			self.scan_from = 1
			local block = self.buf:sub(1, pos - 1)
			self.buf = self.buf:sub(pos + skip)
			local resp, err = parse_head(block)
			if not resp then
				return nil, err
			end
			if resp.status >= 100 and resp.status < 200 then
				if resp.status == 101 then
					return nil, "unexpected 101 switching protocols"
				end
				-- 其它 1xx 只是中间响应，丢弃后继续等最终响应
			else
				self.resp = resp
				if self.method == "HEAD" or resp.status == 204 or resp.status == 304 then
					resp.body = ""
					self.state = "done"
				else
					local te = resp.headers["transfer-encoding"]
					if type(te) == "table" then
						te = table.concat(te, ",")
					end
					if te then
						-- RFC 7230：有 Transfer-Encoding 时忽略 Content-Length
						if te:lower():find("chunked", 1, true) then
							self.state = "chunk_size"
						else
							self.state = "until_close"
						end
					else
						local length, lerr = content_length(resp.headers)
						if lerr then
							return nil, lerr
						end
						if length then
							if length > self.max_body then
								return nil, "body too large"
							end
							self.body_left = length
							if length == 0 then
								resp.body = ""
								self.state = "done"
							else
								self.state = "length"
							end
						else
							self.state = "until_close"
						end
					end
				end
			end
		elseif st == "length" then
			if #self.buf == 0 then
				return nil
			end
			local take = math.min(#self.buf, self.body_left)
			local ok, err = self:_add_body(self.buf:sub(1, take))
			if not ok then
				return nil, err
			end
			self.buf = self.buf:sub(take + 1)
			self.body_left = self.body_left - take
			if self.body_left == 0 then
				self:_done()
			end
		elseif st == "until_close" then
			if #self.buf > 0 then
				local ok, err = self:_add_body(self.buf)
				if not ok then
					return nil, err
				end
				self.buf = ""
			end
			return nil
		elseif st == "chunk_size" then
			local pos = self.buf:find("\r\n", 1, true)
			local skip = 2
			if not pos then
				pos = self.buf:find("\n", 1, true)
				skip = 1
			end
			if not pos then
				if #self.buf > 8192 then
					return nil, "bad chunk size line"
				end
				return nil
			end
			local line = self.buf:sub(1, pos - 1)
			self.buf = self.buf:sub(pos + skip)
			local hex = line:match("^%s*([0-9a-fA-F]+)")
			local size = hex and tonumber(hex, 16)
			if not size or size > self.max_body - self.size then
				return nil, "bad chunk size"
			end
			if size == 0 then
				self.state = "trailers"
			else
				self.chunk_left = size
				self.state = "chunk_data"
			end
		elseif st == "chunk_data" then
			if #self.buf == 0 then
				return nil
			end
			local take = math.min(#self.buf, self.chunk_left)
			local ok, err = self:_add_body(self.buf:sub(1, take))
			if not ok then
				return nil, err
			end
			self.buf = self.buf:sub(take + 1)
			self.chunk_left = self.chunk_left - take
			if self.chunk_left == 0 then
				self.state = "chunk_crlf"
			end
		elseif st == "chunk_crlf" then
			if self.buf == "\r" or #self.buf < 1 then
				return nil
			end
			if self.buf:sub(1, 2) == "\r\n" then
				self.buf = self.buf:sub(3)
			elseif self.buf:sub(1, 1) == "\n" then
				self.buf = self.buf:sub(2)
			else
				return nil, "bad chunk delimiter"
			end
			self.state = "chunk_size"
		elseif st == "trailers" then
			if self.buf:sub(1, 2) == "\r\n" then
				self.buf = self.buf:sub(3)
				self:_done()
			elseif self.buf:sub(1, 1) == "\n" then
				self.buf = self.buf:sub(2)
				self:_done()
			else
				local pos, skip = find_head_end(self.buf)
				if not pos then
					if #self.buf > self.max_head then
						return nil, "trailer too large"
					end
					return nil
				end
				self.buf = self.buf:sub(pos + skip)
				self:_done()
			end
		else
			return nil, "unknown state: " .. tostring(st)
		end
	end
end

function Parser:finish()
	if self.state == "done" then
		return self.resp
	end
	if self.state == "until_close" then
		return self:_done()
	end
	return nil, "truncated response"
end

return M
