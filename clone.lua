local USER_AGENT = "cctweaked-cloner/1.0"

local function urlEncodeSegment(s)
  return (s:gsub("[^A-Za-z0-9%._~%-]", function(c)
    return string.format("%%%02X", string.byte(c))
  end))
end

-- Encode each path segment but keep the slashes between them.
local function encodePath(path)
  local parts = {}
  for part in path:gmatch("[^/]+") do
    parts[#parts + 1] = urlEncodeSegment(part)
  end
  return table.concat(parts, "/")
end

local B64_CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local B64_VALUES = {}
for i = 1, #B64_CHARS do
  B64_VALUES[B64_CHARS:sub(i, i)] = i - 1
end

local function base64Decode(data)
  data = data:gsub("%s+", "")
  local out = {}
  local buffer, bits = 0, 0

  for i = 1, #data do
    local ch = data:sub(i, i)
    if ch == "=" then
      break
    end

    local value = B64_VALUES[ch]
    if not value then
      return nil, "invalid base64 character"
    end

    buffer = buffer * 64 + value
    bits = bits + 6
    if bits >= 8 then
      bits = bits - 8
      local divisor = 2 ^ bits
      out[#out + 1] = string.char(math.floor(buffer / divisor) % 256)
      buffer = buffer % divisor
    end
  end

  return table.concat(out)
end

local function closeQuietly(response)
  if response and response.close then
    pcall(function()
      response.close()
    end)
  end
end

local function readResponse(response)
  if not response then
    return nil, 0, ""
  end

  local body
  local readOk, readResult = pcall(function()
    return response.readAll()
  end)
  if readOk then
    body = readResult
  end

  local code, status = 200, "OK"
  if response.getResponseCode then
    local codeOk, c, s = pcall(function()
      return response.getResponseCode()
    end)
    if codeOk and type(c) == "number" then
      code, status = c, s or ""
    end
  end

  return body, code, status
end

local function jsonErrorMessage(body)
  if type(body) ~= "string" or body == "" then
    return nil
  end
  if type(textutils) ~= "table" or type(textutils.unserializeJSON) ~= "function" then
    return nil
  end

  local ok, data = pcall(textutils.unserializeJSON, body)
  if ok and type(data) == "table" and type(data.message) == "string" then
    return data.message
  end
  return nil
end

local function httpGet(url, extraHeaders)
  local headers = {
    ["User-Agent"] = USER_AGENT,
    ["Accept"] = "application/vnd.github+json",
  }
  if type(extraHeaders) == "table" then
    for k, v in pairs(extraHeaders) do
      headers[k] = v
    end
  end

  local response, requestErr, failedResponse = http.get(url, headers)
  if not response then
    local body, code = readResponse(failedResponse)
    closeQuietly(failedResponse)

    local message = jsonErrorMessage(body)
    if not message and type(body) == "string" and body ~= "" then
      message = body
    end
    if message then
      if (code == 403 or code == 429) and message:lower():find("rate limit", 1, true) then
        message = message .. " (unauthenticated GitHub API limit: 60 requests/hour)"
      end
      return nil, ("HTTP %s: %s"):format(tostring(code), message)
    end
    return nil, tostring(requestErr or "request failed")
  end

  local body, code, status = readResponse(response)
  closeQuietly(response)

  if type(body) ~= "string" then
    return nil, "failed to read response body"
  end

  if code ~= 0 and (code < 200 or code >= 300) then
    local message = jsonErrorMessage(body)
    if not message or message == "" then
      message = body
    end
    if (code == 403 or code == 429) and tostring(message):lower():find("rate limit", 1, true) then
      message = tostring(message) .. " (unauthenticated GitHub API limit: 60 requests/hour)"
    end
    return nil, ("HTTP %d %s: %s"):format(code, tostring(status), tostring(message))
  end

  return body
end

local function parseJson(body, what)
  local ok, data, parseErr = pcall(textutils.unserializeJSON, body)
  if not ok then
    return nil, ("could not parse JSON for %s: %s"):format(what, tostring(data))
  end
  if type(data) ~= "table" then
    return nil, ("could not parse JSON for %s%s"):format(
      what, parseErr and (": " .. tostring(parseErr)) or ""
    )
  end
  return data
end

local function resolvePath(path)
  if type(shell) == "table" and type(shell.resolve) == "function" then
    local ok, resolved = pcall(shell.resolve, path)
    if ok and type(resolved) == "string" then
      return resolved
    end
  end

  if path:sub(1, 1) == "/" then
    return path
  end

  local cwd = "/"
  if type(shell) == "table" and type(shell.dir) == "function" then
    local ok, dir = pcall(shell.dir)
    if ok and type(dir) == "string" and dir ~= "" then
      cwd = dir
    end
  end
  return fs.combine(cwd, path)
end

local function fetchTree(repo, ref)
  local apiBase = ("https://api.github.com/repos/%s/%s"):format(
    urlEncodeSegment(repo.owner), urlEncodeSegment(repo.name)
  )
  local url = ("%s/git/trees/%s?recursive=1"):format(apiBase, urlEncodeSegment(ref))

  local body, err = httpGet(url)
  if not body then
    return nil, nil, ("could not fetch repository tree: %s"):format(err)
  end

  local data, jsonErr = parseJson(body, "repository tree")
  if not data then
    return nil, nil, jsonErr
  end
  if not data.tree and type(data.message) == "string" then
    return nil, nil, "GitHub API error: " .. data.message
  end
  if type(data.tree) ~= "table" then
    return nil, nil, "GitHub API response did not contain a file tree"
  end
  if data.truncated then
    return nil, nil, "repository tree is too large (GitHub API returned a truncated tree)"
  end

  return data.tree, apiBase
end

local function isSafeRepoPath(path)
  if type(path) ~= "string" or path == "" then
    return false
  end
  if path:sub(1, 1) == "/" or path:find("\\", 1, true) then
    return false
  end

  local parts = {}
  for part in path:gmatch("[^/]+") do
    if part == "." or part == ".." then
      return false
    end
    parts[#parts + 1] = part
  end
  -- This also rejects empty segments ("a//b") and trailing slashes.
  return table.concat(parts, "/") == path
end

local function collectFiles(tree)
  local files, warnings = {}, {}
  local skipped = 0

  for _, entry in ipairs(tree) do
    if entry.type == "blob" then
      if not isSafeRepoPath(entry.path) then
        return nil, nil, nil, "refusing unsafe path from repository: " .. tostring(entry.path)
      end
      if type(entry.sha) ~= "string" or entry.sha == "" then
        return nil, nil, nil, "missing blob SHA for " .. entry.path
      end
      if entry.mode == "120000" then
        skipped = skipped + 1
        warnings[#warnings + 1] = "skipping symlink (not supported): " .. entry.path
      else
        files[#files + 1] = entry
      end
    elseif entry.type == "commit" then
      skipped = skipped + 1
      warnings[#warnings + 1] = "skipping submodule: " .. tostring(entry.path)
    end
  end

  table.sort(files, function(a, b)
    return a.path < b.path
  end)
  return files, warnings, skipped
end

local function fetchFileContent(repo, ref, entry, state)
  if state.useRaw then
    local url = ("https://raw.githubusercontent.com/%s/%s/%s/%s"):format(
      urlEncodeSegment(repo.owner),
      urlEncodeSegment(repo.name),
      encodePath(ref),
      encodePath(entry.path)
    )
    local body, err = httpGet(url)
    if body then
      return body
    end

    state.useRaw = false
    state.rawError = err
    if state.onRawFallback then
      state.onRawFallback(err)
    end
  end

  local url = ("%s/git/blobs/%s"):format(state.apiBase, urlEncodeSegment(entry.sha))
  local body, err = httpGet(url)
  if not body then
    return nil, ("could not download %s: %s"):format(entry.path, err)
  end

  local data, jsonErr = parseJson(body, "blob " .. entry.path)
  if not data then
    return nil, jsonErr
  end
  if data.encoding ~= "base64" or type(data.content) ~= "string" then
    return nil, ("unexpected blob response for %s"):format(entry.path)
  end

  local decoded, decodeErr = base64Decode(data.content)
  if not decoded then
    return nil, ("invalid base64 for %s: %s"):format(entry.path, decodeErr)
  end
  return decoded
end

local function writeFile(target, contents)
  local parent = fs.getDir(target)
  if parent and parent ~= "" and parent ~= "/" and not fs.isDir(parent) then
    fs.makeDir(parent)
  end

  local file, openErr = fs.open(target, "w")
  if not file then
    error(openErr or ("cannot open " .. target), 0)
  end

  local wrote, writeErr = pcall(function()
    file.write(contents)
  end)
  local closed, closeErr = pcall(function()
    file.close()
  end)

  if not wrote then
    error(writeErr, 0)
  end
  if not closed then
    error(closeErr, 0)
  end
end

local function runClone(repo, ref, dest, files, apiBase)
  local state = { apiBase = apiBase, useRaw = true }
  local filesCount = #files

  state.onRawFallback = function(err)
    print("Direct raw downloads failed (" .. tostring(err) .. "); using GitHub API blobs.")
  end

  for i, entry in ipairs(files) do
    local body, err = fetchFileContent(repo, ref, entry, state)
    if not body then
      return nil, err
    end

    if type(entry.size) == "number" and #body ~= entry.size then
      return nil, ("size mismatch for %s (expected %d bytes, got %d)"):format(
        entry.path, entry.size, #body
      )
    end

    local target = fs.combine(dest, entry.path)
    local ok, writeErr = pcall(writeFile, target, body)
    if not ok then
      return nil, ("could not write %s: %s"):format(target, tostring(writeErr))
    end

    print(("[%d/%d] %s (%d bytes)"):format(i, filesCount, entry.path, #body))
  end

  return true
end

local function main()
  local repo = {
    owner = "AdUhTkJm",
    name = "cctweaked",
    full = "AdUhTkJm/cctweaked",
  }

  local dest = "cctweaked"
  if fs.exists(dest) then
    if not fs.isDir(dest) then
      return nil, "destination is not a directory"
    end
    if #fs.list(dest) > 0 then
      return nil, "destination already exists and is not empty"
    end
  end

  local tree, apiBase, treeErr = fetchTree(repo, "HEAD")
  if not tree then
    return nil, treeErr
  end

  local files, warnings, skipped, collectErr = collectFiles(tree)
  if not files then
    return nil, collectErr
  end

  for _, warning in ipairs(warnings) do
    print("warning: " .. warning)
  end

  local existed = fs.exists(dest)
  if not existed then
    local ok, mkdirErr = pcall(fs.makeDir, dest)
    if not ok then
      return nil, ("could not create destination %s: %s"):format(dest, tostring(mkdirErr))
    end
  end

  print(("Cloning %s@%s into %s"):format(repo.full, ref, dest))
  local ok, cloneErr = runClone(repo, ref, dest, files, apiBase)
  if not ok then
    if not existed then
      pcall(fs.delete, dest)
    end
    return nil, cloneErr
  end

  local suffix = skipped > 0 and (", " .. skipped .. " skipped") or ""
  print(("Done: %d files%s"):format(#files, suffix))
  return true
end

local ok, result, err = pcall(main)
if not ok then
  print("clone: " .. tostring(result))
  return false, tostring(result)
elseif not result then
  print("clone: " .. tostring(err))
  return false, err
end
return true
