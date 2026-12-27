local ValueSet = {}
ValueSet.__index = ValueSet

local function is_array(t)
  local n = #t
  if n == 0 then
    return false
  end
  for k in pairs(t) do
    if type(k) ~= "number" or k < 1 or k > n or k % 1 ~= 0 then
      return false
    end
  end
  return true
end

local function keyOf(v, seen)
  local tv = type(v)
  if tv == "nil" then
    return "n:"
  elseif tv == "boolean" then
    return "b:" .. (v and "1" or "0")
  elseif tv == "number" then
    return string.format("d:%.17g", v)
  elseif tv == "string" then
    return string.format("s:%q", v)
  elseif tv ~= "table" then
    return tv .. ":" .. tostring(v)
  end

  seen = seen or {}
  if seen[v] then
    return "ref:" .. tostring(seen[v])
  end
  local id = seen.count and (seen.count + 1) or 1
  seen.count = id
  seen[v] = id

  if is_array(v) then
    local parts = { "a[" }
    for i = 1, #v do
      parts[#parts + 1] = keyOf(v[i], seen)
      parts[#parts + 1] = ","
    end
    parts[#parts + 1] = "]"
    return table.concat(parts)
  end

  local keys = {}
  for k in pairs(v) do
    keys[#keys + 1] = k
  end
  table.sort(keys, function(a, b)
    local ta, tb = type(a), type(b)
    if ta ~= tb then
      return ta < tb
    end
    if ta == "number" or ta == "string" then
      return a < b
    end
    return tostring(a) < tostring(b)
  end)

  local parts = { "t{" }
  for _, k in ipairs(keys) do
    parts[#parts + 1] = keyOf(k, seen)
    parts[#parts + 1] = "="
    parts[#parts + 1] = keyOf(v[k], seen)
    parts[#parts + 1] = ";"
  end
  parts[#parts + 1] = "}"
  return table.concat(parts)
end

-- opts: { key: (T) -> string }
function ValueSet.new(opts)
  opts = opts or {}
  return setmetatable({
    _entries = {},
    _size = 0,
    _keyOf = opts.key or keyOf,
  }, ValueSet)
end

function ValueSet:insert(item)
  local k = self._keyOf(item)
  if self._entries[k] == nil then
    self._entries[k] = item
    self._size = self._size + 1
    return true
  end
  return false
end

function ValueSet:contains(item)
  return self._entries[self._keyOf(item)] ~= nil
end

function ValueSet:erase(item)
  local k = self._keyOf(item)
  if self._entries[k] ~= nil then
    self._entries[k] = nil
    self._size = self._size - 1
    return true
  end
  return false
end

function ValueSet:size()
  return self._size
end

function ValueSet:clear()
  self._entries = {}
  self._size = 0
end

function ValueSet:iter()
  local k, v
  return function()
    k, v = next(self._entries, k)
    return v
  end
end

return ValueSet
