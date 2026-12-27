-- Binary min-heap keyed by any hashable value (usually a string key),
-- with an index map so keys can be updated / decrease-keyed in O(log n).

local assert = assert
local floor = math.floor

local M = {}

local function swap(self, i, j)
  local h = self.heap
  local ki, kj = h[i], h[j]
  h[i], h[j] = kj, ki
  self.index[kj] = i
  self.index[ki] = j
end

local function siftUp(self, n)
  local h = self.heap
  local nodes = self.nodes
  while n > 1 do
    local p = floor(n / 2)
    if nodes[h[p]] <= nodes[h[n]] then
      break
    end
    swap(self, p, n)
    n = p
  end
end

local function siftDown(self, n)
  local h = self.heap
  local nodes = self.nodes
  local size = #h
  while true do
    local left = 2 * n
    if left > size then
      break
    end
    local right = left + 1
    local child = left
    if right <= size and nodes[h[right]] < nodes[h[left]] then
      child = right
    end
    if nodes[h[n]] <= nodes[h[child]] then
      break
    end
    swap(self, n, child)
    n = child
  end
end

-- Insert a key, or update its value if it is already present.
local function push(self, k, v)
  assert(v ~= nil, "cannot insert nil")
  local i = self.index[k]
  if i == nil then
    local h = self.heap
    i = #h + 1
    h[i] = k
    self.nodes[k] = v
    self.index[k] = i
    siftUp(self, i)
  else
    local old = self.nodes[k]
    self.nodes[k] = v
    if v < old then
      siftUp(self, i)
    elseif old < v then
      siftDown(self, i)
    end
  end
end

-- Lower the priority of an existing key.
local function decreaseKey(self, k, v)
  assert(v ~= nil, "cannot set nil value")
  local i = self.index[k]
  assert(i ~= nil, "key not in heap")
  local old = self.nodes[k]
  assert(v <= old, "decreaseKey requires a value <= the current one")
  if v < old then
    self.nodes[k] = v
    siftUp(self, i)
  end
end

local function peek(self)
  local h = self.heap
  assert(#h > 0, "cannot peek an empty heap")
  local k = h[1]
  return k, self.nodes[k]
end

local function pop(self)
  local h = self.heap
  local nodes = self.nodes
  local index = self.index
  local size = #h
  assert(size > 0, "cannot pop from empty heap")
  local k = h[1]
  local v = nodes[k]
  nodes[k] = nil
  index[k] = nil
  if size > 1 then
    local last = h[size]
    h[size] = nil
    h[1] = last
    index[last] = 1
    siftDown(self, 1)
  else
    h[1] = nil
  end
  return k, v
end

local function empty(self)
  return #self.heap == 0
end

local function size(self)
  return #self.heap
end

local function contains(self, k)
  return self.index[k] ~= nil
end

local function clear(self)
  self.heap = {}
  self.nodes = {}
  self.index = {}
end

local methods = {
  push = push,
  insert = push, -- backwards-compatible alias
  update = push,
  decreaseKey = decreaseKey,
  peek = peek,
  pop = pop,
  empty = empty,
  size = size,
  contains = contains,
  clear = clear,
}

function M.new()
  return setmetatable({
    heap = {},
    nodes = {},
    index = {},
  }, { __index = methods })
end

return M
