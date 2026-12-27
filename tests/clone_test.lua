-- Mock-API tests for clone.lua. Run with Lua 5.2 (or newer):
--   lua tests/clone_test.lua

local scriptPath = (arg and arg[0]) or "tests/clone_test.lua"
local scriptDir = scriptPath:match("^(.*)[/\\][^/\\]+$") or "."
local clonePath
for _, candidate in ipairs({
    scriptDir .. "/../clone.lua",
    scriptDir .. "/clone.lua",
    "clone.lua",
}) do
    local f = io.open(candidate, "r")
    if f then
        f:close()
        clonePath = candidate
        break
    end
end
assert(clonePath, "could not find clone.lua")

---------------------------------------------------------------------------
-- A small JSON decoder, standing in for textutils.unserializeJSON.
---------------------------------------------------------------------------

local function jsonDecode(input)
    local pos = 1

    local function skipWhitespace()
        while input:find("^[ \t\r\n]") do
            pos = pos + 1
        end
    end

    local function utf8Encode(cp)
        if cp < 0x80 then
            return string.char(cp)
        elseif cp < 0x800 then
            return string.char(
                0xC0 + math.floor(cp / 64),
                0x80 + cp % 64
            )
        else
            return string.char(
                0xE0 + math.floor(cp / 4096),
                0x80 + math.floor(cp / 64) % 64,
                0x80 + cp % 64
            )
        end
    end

    local parseValue

    local function parseString()
        pos = pos + 1 -- opening quote
        local out = {}
        while true do
            local c = input:sub(pos, pos)
            if c == "" then
                error("unterminated string")
            elseif c == '"' then
                pos = pos + 1
                return table.concat(out)
            elseif c == "\\" then
                local esc = input:sub(pos + 1, pos + 1)
                if esc == '"' or esc == "\\" or esc == "/" then
                    out[#out + 1] = esc
                    pos = pos + 2
                elseif esc == "b" then
                    out[#out + 1] = "\b"
                    pos = pos + 2
                elseif esc == "f" then
                    out[#out + 1] = "\f"
                    pos = pos + 2
                elseif esc == "n" then
                    out[#out + 1] = "\n"
                    pos = pos + 2
                elseif esc == "r" then
                    out[#out + 1] = "\r"
                    pos = pos + 2
                elseif esc == "t" then
                    out[#out + 1] = "\t"
                    pos = pos + 2
                elseif esc == "u" then
                    local hex = input:sub(pos + 2, pos + 5)
                    local cp = tonumber(hex, 16)
                    if not cp then
                        error("bad unicode escape")
                    end
                    out[#out + 1] = utf8Encode(cp)
                    pos = pos + 6
                else
                    error("bad escape")
                end
            else
                out[#out + 1] = c
                pos = pos + 1
            end
        end
    end

    local function parseNumber()
        local token = input:match("^-?%d+%.?%d*[eE]?[+-]?%d*", pos)
        if not token or token == "" then
            error("bad number")
        end
        pos = pos + #token
        return tonumber(token)
    end

    local function parseObject()
        pos = pos + 1
        local result = {}
        skipWhitespace()
        if input:sub(pos, pos) == "}" then
            pos = pos + 1
            return result
        end
        while true do
            skipWhitespace()
            if input:sub(pos, pos) ~= '"' then
                error("expected object key")
            end
            local key = parseString()
            skipWhitespace()
            if input:sub(pos, pos) ~= ":" then
                error("expected colon")
            end
            pos = pos + 1
            result[key] = parseValue()
            skipWhitespace()
            local sep = input:sub(pos, pos)
            if sep == "," then
                pos = pos + 1
            elseif sep == "}" then
                pos = pos + 1
                return result
            else
                error("bad object separator")
            end
        end
    end

    local function parseArray()
        pos = pos + 1
        local result = {}
        skipWhitespace()
        if input:sub(pos, pos) == "]" then
            pos = pos + 1
            return result
        end
        while true do
            result[#result + 1] = parseValue()
            skipWhitespace()
            local sep = input:sub(pos, pos)
            if sep == "," then
                pos = pos + 1
            elseif sep == "]" then
                pos = pos + 1
                return result
            else
                error("bad array separator")
            end
        end
    end

    parseValue = function()
        skipWhitespace()
        local c = input:sub(pos, pos)
        if c == '"' then
            return parseString()
        elseif c == "{" then
            return parseObject()
        elseif c == "[" then
            return parseArray()
        elseif input:sub(pos, pos + 3) == "true" then
            pos = pos + 4
            return true
        elseif input:sub(pos, pos + 4) == "false" then
            pos = pos + 5
            return false
        elseif input:sub(pos, pos + 3) == "null" then
            pos = pos + 4
            return nil
        else
            return parseNumber()
        end
    end

    local ok, result = pcall(function()
        local value = parseValue()
        skipWhitespace()
        if pos <= #input then
            error("trailing data")
        end
        return value
    end)
    if not ok then
        return nil, tostring(result)
    end
    return result
end

local function jsonString(s)
    return '"' .. s:gsub('[%z\1-\31\\"]', function(c)
        if c == '"' then return '\\"' end
        if c == "\\" then return "\\\\" end
        if c == "\n" then return "\\n" end
        if c == "\r" then return "\\r" end
        if c == "\t" then return "\\t" end
        return string.format("\\u%04x", c:byte())
    end) .. '"'
end

local function treeJson(entries, truncated)
    local parts = {}
    for _, entry in ipairs(entries) do
        local fields = {
            '"path":' .. jsonString(entry.path),
            '"mode":"' .. (entry.mode or "100644") .. '"',
            '"type":"' .. (entry.type or "blob") .. '"',
            '"sha":' .. jsonString(entry.sha or ""),
        }
        if entry.size then
            fields[#fields + 1] = '"size":' .. tostring(entry.size)
        end
        parts[#parts + 1] = "{" .. table.concat(fields, ",") .. "}"
    end
    return '{"sha":"tree-sha","tree":[' .. table.concat(parts, ",") .. '],"truncated":'
        .. tostring(truncated or false) .. "}"
end

local function base64Encode(data)
    local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    local out = {}
    local i = 1
    while i <= #data do
        local a = data:byte(i) or 0
        local b = data:byte(i + 1)
        local c = data:byte(i + 2)

        local n = a * 65536 + (b or 0) * 256 + (c or 0)
        local c1 = math.floor(n / 262144) % 64
        local c2 = math.floor(n / 4096) % 64
        local c3 = math.floor(n / 64) % 64
        local c4 = n % 64

        out[#out + 1] = alphabet:sub(c1 + 1, c1 + 1)
        out[#out + 1] = alphabet:sub(c2 + 1, c2 + 1)
        out[#out + 1] = b and alphabet:sub(c3 + 1, c3 + 1) or "="
        out[#out + 1] = c and alphabet:sub(c4 + 1, c4 + 1) or "="
        i = i + 3
    end
    return table.concat(out)
end

local function blobJson(sha, contents)
    return '{"sha":' .. jsonString(sha)
        .. ',"encoding":"base64","content":'
        .. jsonString(base64Encode(contents) .. "\n") .. "}"
end

---------------------------------------------------------------------------
-- CC: Tweaked API mocks
---------------------------------------------------------------------------

local function newFs()
    local nodes = { ["/"] = { dir = true } }
    local fs = {}

    local function assertAbsolute(path)
        assert(type(path) == "string" and path:sub(1, 1) == "/", "expected absolute path: " .. tostring(path))
    end

    local function parentOf(path)
        local trimmed = path:gsub("/+$", "")
        local parent = trimmed:match("^(.*)/[^/]*$")
        if not parent or parent == "" then
            return "/"
        end
        return parent
    end

    function fs.exists(path)
        assertAbsolute(path)
        return nodes[path] ~= nil
    end

    function fs.isDir(path)
        assertAbsolute(path)
        local node = nodes[path]
        return node ~= nil and node.dir == true
    end

    function fs.list(path)
        assertAbsolute(path)
        local node = nodes[path]
        if not node or not node.dir then
            error("not a directory: " .. path)
        end
        local prefix = path == "/" and "/" or (path .. "/")
        local seen, result = {}, {}
        for candidate in pairs(nodes) do
            if candidate ~= path and candidate:sub(1, #prefix) == prefix then
                local name = candidate:sub(#prefix + 1):match("^([^/]+)")
                if name and not seen[name] then
                    seen[name] = true
                    result[#result + 1] = name
                end
            end
        end
        table.sort(result)
        return result
    end

    function fs.combine(...)
        local result = ""
        for i = 1, select("#", ...) do
            local part = select(i, ...)
            if part and part ~= "" then
                if result == "" then
                    result = part
                elseif result:sub(-1) == "/" then
                    result = result .. part
                elseif part:sub(1, 1) == "/" then
                    result = result .. part
                else
                    result = result .. "/" .. part
                end
            end
        end
        return result
    end

    function fs.getDir(path)
        assertAbsolute(path)
        return parentOf(path)
    end

    function fs.makeDir(path)
        assertAbsolute(path)
        if nodes[path] then
            if nodes[path].dir then
                return
            end
            error("file already exists: " .. path)
        end
        local current = ""
        for part in path:gmatch("[^/]+") do
            current = current .. "/" .. part
            local existing = nodes[current]
            if existing then
                if not existing.dir then
                    error("not a directory: " .. current)
                end
            else
                nodes[current] = { dir = true }
            end
        end
        nodes["/"] = { dir = true }
    end

    function fs.delete(path)
        assertAbsolute(path)
        if not nodes[path] then
            error("no such file or directory: " .. path)
        end
        nodes[path] = nil
        local prefix = path == "/" and "/" or (path .. "/")
        local toRemove = {}
        for candidate in pairs(nodes) do
            if candidate ~= "/" and candidate:sub(1, #prefix) == prefix then
                toRemove[#toRemove + 1] = candidate
            end
        end
        for _, candidate in ipairs(toRemove) do
            nodes[candidate] = nil
        end
    end

    function fs.open(path, mode)
        assertAbsolute(path)
        if mode == "w" then
            if nodes[path] and nodes[path].dir then
                return nil, "cannot open directory for writing"
            end
            nodes[path] = ""
            local handle = {}
            function handle.write(contents)
                if type(contents) ~= "string" then
                    error("expected string")
                end
                nodes[path] = nodes[path] .. contents
            end
            function handle.close()
                nodes[path] = nodes[path] or ""
            end
            return handle
        elseif mode == "r" then
            local contents = nodes[path]
            if type(contents) ~= "string" then
                return nil, "no such file"
            end
            local offset = 1
            local handle = {}
            function handle.readAll()
                return contents:sub(offset)
            end
            function handle.readLine()
                if offset > #contents then
                    return nil
                end
                local newline = contents:find("\n", offset, true)
                local line
                if newline then
                    line = contents:sub(offset, newline - 1)
                    offset = newline + 1
                else
                    line = contents:sub(offset)
                    offset = #contents + 1
                end
                return line
            end
            function handle.close()
            end
            return handle
        end
        error("unsupported mode: " .. tostring(mode))
    end

    -- Test helpers
    function fs._get(path)
        return nodes[path]
    end

    function fs._addFile(path, contents)
        fs.makeDir(parentOf(path))
        nodes[path] = contents
    end

    function fs._addDir(path)
        fs.makeDir(path)
    end

    return fs
end

local function newShell()
    local shell = { cwd = "/" }
    function shell.resolve(path)
        if path:sub(1, 1) == "/" then
            return path
        end
        if shell.cwd == "/" then
            return "/" .. path
        end
        return shell.cwd .. "/" .. path
    end
    function shell.dir()
        return shell.cwd
    end
    return shell
end

local function newHttp(routes)
    local requests = {}
    local http = {}

    local function makeResponse(code, body)
        local closed = false
        local response = {}
        function response.getResponseCode()
            return code, code == 200 and "OK" or "Error"
        end
        function response.getResponseHeaders()
            return {}
        end
        function response.readAll()
            if closed then
                error("response is closed")
            end
            return body
        end
        function response.close()
            if closed then
                error("response is already closed")
            end
            closed = true
        end
        return response
    end

    function http.get(url, headers)
        requests[#requests + 1] = { url = url, headers = headers }
        local route = routes[url]
        if route == nil then
            return nil, "unmocked URL: " .. url
        end
        if type(route) == "function" then
            return route(url, headers)
        end
        if type(route) == "string" then
            return makeResponse(200, route)
        end
        if route.error then
            local response = route.code and makeResponse(route.code, route.body or "") or nil
            return nil, route.error, response
        end
        local code = route.status or 200
        local body = route.body or ""
        if code ~= 200 then
            return nil, "HTTP " .. code, makeResponse(code, body)
        end
        return makeResponse(code, body)
    end

    http._requests = requests
    return http
end

local defaultTextutils = {
    unserializeJSON = jsonDecode,
}

local function runClone(cloneArgs, env)
    local saved = {
        fs = _G.fs,
        http = _G.http,
        textutils = _G.textutils,
        shell = _G.shell,
        print = _G.print,
        arg = _G.arg,
    }

    _G.fs = env.fs
    _G.http = env.http
    _G.textutils = env.textutils or defaultTextutils
    _G.shell = env.shell or newShell()
    _G.arg = {}

    local output = {}
    _G.print = function(...)
        local parts = {}
        for i = 1, select("#", ...) do
            parts[#parts + 1] = tostring(select(i, ...))
        end
        output[#output + 1] = table.concat(parts, "\t")
    end

    local chunk, loadErr = loadfile(clonePath)
    assert(chunk, loadErr)

    local packed = table.pack(pcall(chunk, table.unpack(cloneArgs, 1, #cloneArgs)))

    _G.fs = saved.fs
    _G.http = saved.http
    _G.textutils = saved.textutils
    _G.shell = saved.shell
    _G.print = saved.print
    _G.arg = saved.arg

    if not packed[1] then
        error("clone.lua crashed: " .. tostring(packed[2]))
    end

    return {
        success = packed[2],
        err = packed[3],
        output = output,
    }
end

---------------------------------------------------------------------------
-- Test helpers
---------------------------------------------------------------------------

local passed, failed = 0, 0

local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        passed = passed + 1
        print("ok   - " .. name)
    else
        failed = failed + 1
        print("FAIL - " .. name .. ": " .. tostring(err))
    end
end

local function assertEqual(actual, expected, label)
    if actual ~= expected then
        error(("%s: expected %q, got %q"):format(
            label or "value", tostring(expected), tostring(actual)
        ), 2)
    end
end

local function assertContains(haystack, needle, label)
    if type(haystack) ~= "string" or not haystack:find(needle, 1, true) then
        error(("%s: expected %q to contain %q"):format(
            label or "value", tostring(haystack), tostring(needle)
        ), 2)
    end
end

local function assertOutputContains(result, needle, label)
    local text = table.concat(result.output, "\n")
    if not text:find(needle, 1, true) then
        error(("%s: expected output to contain %q, got:\n%s"):format(
            label or "output", tostring(needle), text
        ), 2)
    end
end

---------------------------------------------------------------------------
-- Fixtures
---------------------------------------------------------------------------

local repoOwner = "AdUhTkJm"
local repoName = "cctweaked"

local fixtureFiles = {
    { path = "craft.lua", content = "local function craft(item)\nend\n" },
    { path = "empty.txt", content = "" },
    { path = "lib/data/minheap.lua", content = "return { heap = true }\n" },
    { path = "lib/turtle/world.lua", content = "-- world module\nreturn {}\n" },
    { path = "patterns.txt", content = "a b c\n1 2 3\n" },
}

local function makeFixture()
    local treeEntries = {}
    local routes = {}

    local treeUrl = ("https://api.github.com/repos/%s/%s/git/trees/HEAD?recursive=1")
        :format(repoOwner, repoName)

    for i, file in ipairs(fixtureFiles) do
        local sha = ("blob-sha-%d"):format(i)
        treeEntries[#treeEntries + 1] = {
            path = file.path,
            sha = sha,
            size = #file.content,
        }

        local rawUrl = ("https://raw.githubusercontent.com/%s/%s/HEAD/%s")
            :format(repoOwner, repoName, file.path)
        local blobUrl = ("https://api.github.com/repos/%s/%s/git/blobs/%s")
            :format(repoOwner, repoName, sha)

        file.sha = sha
        file.rawUrl = rawUrl
        file.blobUrl = blobUrl
    end

    routes[treeUrl] = treeJson(treeEntries)
    return routes, treeUrl, treeEntries
end

---------------------------------------------------------------------------
-- Tests
---------------------------------------------------------------------------

test("clones from raw.githubusercontent.com by default", function()
    local routes, treeUrl = makeFixture()
    for _, file in ipairs(fixtureFiles) do
        routes[file.rawUrl] = file.content
    end

    local env = {
        fs = newFs(),
        http = newHttp(routes),
        shell = newShell(),
    }
    local result = runClone({}, env)

    assertEqual(result.success, true, "success")
    assertEqual(env.fs._get("/cctweaked/craft.lua"), fixtureFiles[1].content, "craft.lua")
    assertEqual(env.fs._get("/cctweaked/empty.txt"), "", "empty.txt")
    assertEqual(env.fs._get("/cctweaked/lib/data/minheap.lua"), fixtureFiles[3].content, "minheap.lua")
    assertEqual(env.fs._get("/cctweaked/lib/turtle/world.lua"), fixtureFiles[4].content, "world.lua")
    assertEqual(env.fs._get("/cctweaked/patterns.txt"), fixtureFiles[5].content, "patterns.txt")
    assertEqual(env.fs.isDir("/cctweaked/lib/data"), true, "lib/data is dir")
    assertEqual(env.fs.isDir("/cctweaked/lib/turtle"), true, "lib/turtle is dir")

    assertEqual(#env.http._requests, 1 + #fixtureFiles, "request count")
    assertEqual(env.http._requests[1].url, treeUrl, "tree URL")
    assertOutputContains(result, "Cloning AdUhTkJm/cctweaked@HEAD into /cctweaked")
    assertOutputContains(result, "Done: 5 files")
end)

test("falls back to GitHub API blobs when raw downloads fail", function()
    local routes = makeFixture()
    for _, file in ipairs(fixtureFiles) do
        routes[file.rawUrl] = { error = "Connection reset by peer" }
        routes[file.blobUrl] = blobJson(file.sha, file.content)
    end

    local env = {
        fs = newFs(),
        http = newHttp(routes),
        shell = newShell(),
    }
    local result = runClone({}, env)

    assertEqual(result.success, true, "success")
    for _, file in ipairs(fixtureFiles) do
        assertEqual(
            env.fs._get("/cctweaked/" .. file.path),
            file.content,
            file.path
        )
    end

    local rawCount, blobCount = 0, 0
    for _, request in ipairs(env.http._requests) do
        if request.url:find("raw.githubusercontent.com", 1, true) then
            rawCount = rawCount + 1
        elseif request.url:find("/git/blobs/", 1, true) then
            blobCount = blobCount + 1
        end
    end
    assertEqual(rawCount, 1, "raw requested only once before falling back")
    assertEqual(blobCount, #fixtureFiles, "one blob request per file")
    assertOutputContains(result, "using GitHub API blobs")

    local userAgent = env.http._requests[1].headers["User-Agent"]
    assertEqual(type(userAgent), "string", "User-Agent header set")
end)

test("refuses non-empty destination unless --force is given", function()
    local routes = makeFixture()
    for _, file in ipairs(fixtureFiles) do
        routes[file.rawUrl] = file.content
    end

    local fs = newFs()
    fs._addFile("/existing/keep.txt", "keep me\n")

    local env = {
        fs = fs,
        http = newHttp(routes),
        shell = newShell(),
    }

    local failedResult = runClone({ "-d", "/existing" }, env)
    assertEqual(failedResult.success, false, "failure")
    assertContains(failedResult.err, "destination already exists", "error")
    assertEqual(#env.http._requests, 0, "no HTTP requests before failing")
    assertEqual(fs._get("/existing/keep.txt"), "keep me\n", "existing file untouched")

    local forcedResult = runClone({ "-d", "/existing", "--force" }, env)
    assertEqual(forcedResult.success, true, "forced success")
    assertEqual(fs._get("/existing/keep.txt"), "keep me\n", "extra file preserved")
    assertEqual(fs._get("/existing/craft.lua"), fixtureFiles[1].content, "craft.lua written")
end)

test("rejects destination that is a file", function()
    local routes = makeFixture()
    local fs = newFs()
    fs._addFile("/notadir", "hello")

    local env = { fs = fs, http = newHttp(routes), shell = newShell() }
    local result = runClone({ "-d", "/notadir" }, env)

    assertEqual(result.success, false, "failure")
    assertContains(result.err, "destination is not a directory", "error")
    assertEqual(#env.http._requests, 0, "no HTTP requests")
end)

test("supports GitHub URLs, --branch and relative destination", function()
    local routes = {}
    local treeUrl = "https://api.github.com/repos/someone/other-repo/git/trees/feature%2Ftest?recursive=1"
    local rawUrl = "https://raw.githubusercontent.com/someone/other-repo/feature/test/hello%20world.lua"
    local content = "print('hi')\n"

    routes[treeUrl] = treeJson({
        { path = "hello world.lua", sha = "sha-1", size = #content },
    })
    routes[rawUrl] = content

    local shell = newShell()
    shell.cwd = "/home/user"
    local env = { fs = newFs(), http = newHttp(routes), shell = shell }

    local result = runClone({
        "https://github.com/someone/other-repo.git",
        "--branch=feature/test",
        "--dest=out",
    }, env)

    assertEqual(result.success, true, "success")
    assertEqual(env.fs._get("/home/user/out/hello world.lua"), content, "decoded file path")
    assertOutputContains(result, "Cloning someone/other-repo@feature/test into /home/user/out")
    assertEqual(env.http._requests[1].url, treeUrl, "encoded tree ref")
end)

test("rejects unsafe paths from the tree before writing anything", function()
    local routes = {}
    local treeUrl = "https://api.github.com/repos/AdUhTkJm/cctweaked/git/trees/HEAD?recursive=1"
    routes[treeUrl] = treeJson({
        { path = "../escape.lua", sha = "sha-1", size = 1 },
    })

    local env = { fs = newFs(), http = newHttp(routes), shell = newShell() }
    local result = runClone({}, env)

    assertEqual(result.success, false, "failure")
    assertContains(result.err, "unsafe path", "error")
    assertEqual(env.fs.exists("/cctweaked"), false, "destination not created")
    assertEqual(#env.http._requests, 1, "only tree request made")
end)

test("skips submodules and symlinks with warnings", function()
    local routes = {}
    local treeUrl = "https://api.github.com/repos/AdUhTkJm/cctweaked/git/trees/HEAD?recursive=1"
    local regular = "return 1\n"
    routes[treeUrl] = treeJson({
        { path = "a.lua", sha = "sha-a", size = #regular },
        { path = "sub", sha = "sha-sub", type = "commit" },
        { path = "link.lua", sha = "sha-link", mode = "120000", size = 5 },
    })
    routes["https://raw.githubusercontent.com/AdUhTkJm/cctweaked/HEAD/a.lua"] = regular

    local env = { fs = newFs(), http = newHttp(routes), shell = newShell() }
    local result = runClone({}, env)

    assertEqual(result.success, true, "success")
    assertEqual(env.fs._get("/cctweaked/a.lua"), regular, "regular file")
    assertEqual(env.fs.exists("/cctweaked/sub"), false, "submodule skipped")
    assertEqual(env.fs.exists("/cctweaked/link.lua"), false, "symlink skipped")
    assertOutputContains(result, "skipping submodule: sub")
    assertOutputContains(result, "skipping symlink")
    assertOutputContains(result, "Done: 1 files, 2 skipped")
end)

test("reports GitHub API errors clearly and does not create destination", function()
    local routes = {}
    local treeUrl = "https://api.github.com/repos/AdUhTkJm/cctweaked/git/trees/HEAD?recursive=1"
    routes[treeUrl] = {
        status = 403,
        body = '{"message":"API rate limit exceeded for 1.2.3.4"}',
    }

    local env = { fs = newFs(), http = newHttp(routes), shell = newShell() }
    local result = runClone({}, env)

    assertEqual(result.success, false, "failure")
    assertContains(result.err, "HTTP 403", "status included")
    assertContains(result.err, "API rate limit exceeded", "GitHub message included")
    assertContains(result.err, "60 requests/hour", "rate limit hint")
    assertEqual(env.fs.exists("/cctweaked"), false, "destination not created")
end)

test("reports 404 tree responses", function()
    local routes = {}
    local treeUrl = "https://api.github.com/repos/AdUhTkJm/cctweaked/git/trees/HEAD?recursive=1"
    routes[treeUrl] = {
        status = 404,
        body = '{"message":"Not Found"}',
    }

    local env = { fs = newFs(), http = newHttp(routes), shell = newShell() }
    local result = runClone({}, env)

    assertEqual(result.success, false, "failure")
    assertContains(result.err, "HTTP 404", "status")
    assertContains(result.err, "Not Found", "message")
end)

test("cleans up a newly-created destination when a file fails to verify", function()
    local routes = {}
    local treeUrl = "https://api.github.com/repos/AdUhTkJm/cctweaked/git/trees/HEAD?recursive=1"
    local content = "short\n"
    routes[treeUrl] = treeJson({
        { path = "file.lua", sha = "sha-1", size = 1000 },
    })
    routes["https://raw.githubusercontent.com/AdUhTkJm/cctweaked/HEAD/file.lua"] = content

    local env = { fs = newFs(), http = newHttp(routes), shell = newShell() }
    local result = runClone({}, env)

    assertEqual(result.success, false, "failure")
    assertContains(result.err, "size mismatch", "error")
    assertEqual(env.fs.exists("/cctweaked"), false, "partial destination removed")
end)

test("rejects truncated trees and large repo errors", function()
    local routes = {}
    local treeUrl = "https://api.github.com/repos/AdUhTkJm/cctweaked/git/trees/HEAD?recursive=1"
    routes[treeUrl] = treeJson({}, true)

    local env = { fs = newFs(), http = newHttp(routes), shell = newShell() }
    local result = runClone({}, env)

    assertEqual(result.success, false, "failure")
    assertContains(result.err, "truncated", "error")
end)

test("parses --help and reports argument errors", function()
    local routes = {}
    local env = { fs = newFs(), http = newHttp(routes), shell = newShell() }

    local help = runClone({ "--help" }, env)
    assertEqual(help.success, true, "help succeeds")
    assertOutputContains(help, "Usage: clone.lua")
    assertEqual(#env.http._requests, 0, "no requests for help")

    local unknown = runClone({ "--bogus" }, env)
    assertEqual(unknown.success, false, "unknown option fails")
    assertContains(unknown.err, "unknown option", "error")

    local tooMany = runClone({ "a", "b", "c" }, env)
    assertEqual(tooMany.success, false, "too many args fails")
    assertContains(tooMany.err, "too many arguments", "error")

    local twice = runClone({ "-d", "one", "repo/two", "dest" }, env)
    assertEqual(twice.success, false, "duplicate dest fails")
    assertContains(twice.err, "destination specified more than once", "error")
end)

test("rejects non-GitHub repository specs", function()
    local env = { fs = newFs(), http = newHttp({}), shell = newShell() }
    local result = runClone({ "https://example.com/owner/repo" }, env)
    assertEqual(result.success, false, "failure")
    assertContains(result.err, "invalid repository", "error")
end)

test("reports missing JSON parser requirement", function()
    local routes = makeFixture()
    local env = {
        fs = newFs(),
        http = newHttp(routes),
        shell = newShell(),
        textutils = {},
    }
    local result = runClone({}, env)
    assertEqual(result.success, false, "failure")
    assertContains(result.err, "textutils.unserializeJSON", "error")
end)

print(("\n%d passed, %d failed"):format(passed, failed))
if failed > 0 then
    os.exit(1)
end
