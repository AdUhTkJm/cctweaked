local ValueTable = {}
local storage = setmetatable({}, { __mode = "k" })

local function deepcopy(v, seen)
  if type(v) ~= "table" then
    return v
  end
  seen = seen or {}
  if seen[v] then
    return seen[v]
  end

  -- If it's already a ValueTable, then first take out its internal table
  local src = storage[v] or v
  local copy = {}
  seen[v] = copy

  for k, val in pairs(src) do
    copy[deepcopy(k, seen)] = deepcopy(val, seen)
  end
  return copy
end

local function unwrap(v)
  return storage[v] or v
end

local function equals(a, b, seen_a, seen_b)
  a = unwrap(a)
  b = unwrap(b)
  if a == b then
    return true
  end
  if type(a) ~= "table" or type(b) ~= "table" then
    return false
  end

  seen_a = seen_a or {}
  seen_b = seen_b or {}
  if seen_a[a] or seen_b[b] then
    return seen_a[a] == b and seen_b[b] == a
  end
  seen_a[a] = b
  seen_b[b] = a

  for k, va in pairs(a) do
    local vb = b[k]
    if vb == nil or not equals(va, vb, seen_a, seen_b) then
      return false
    end
  end
  for k in pairs(b) do
    if a[k] == nil then
      return false
    end
  end
  return true
end

local mt = {}

function mt:__index(k)
  if ValueTable[k] ~= nil then
    return ValueTable[k]
  end
  local raw = storage[self]
  local v = raw[k]
  if type(v) == "table" then
    return ValueTable.from(v)
  end
  return v
end

function mt:__newindex(k, v)
  local raw = storage[self]
  raw[k] = deepcopy(v)
end

function mt:__eq(other)
  if getmetatable(other) ~= mt then
    return false
  end
  return equals(storage[self], storage[other])
end

function mt:__pairs()
  local raw = storage[self]
  return next, raw, nil
end

function mt:__len()
  return #storage[self]
end

function ValueTable.from(tbl)
  local proxy = {}
  storage[proxy] = deepcopy(tbl or {})
  return setmetatable(proxy, mt)
end

function ValueTable:asTable()
  return deepcopy(storage[self])
end

return ValueTable
