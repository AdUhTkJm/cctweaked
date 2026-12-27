local MinHeap = require("lib.data.minheap")
local World = require("lib.turtle.world")

local BLOCKED = true
local FREE = false

local function key(v)
  return v:key()
end

-- Heuristic
local function h(a, b)
  return a:manhattan(b)
end

-- Walk `cameFrom` from the goal back to the start, then flip it.
local function reconstruct(cameFrom, positions, goalKey)
  local reversed = {}
  local k = goalKey
  while k ~= nil do
    reversed[#reversed + 1] = positions[k]
    k = cameFrom[k]
  end

  local path = {}
  for i = #reversed, 1, -1 do
    path[#path + 1] = reversed[i]
  end
  return path
end

-- Look at the 6 blocks around `pos` and record whether each is blocked.
-- `World.inspect(dir)` returns (success, detail), where success is true if a
-- block is present.
local function perceive(pos, known)
  for _, dir in ipairs(World.directions) do
    local neighbor = pos + dir
    local success = World.inspect(dir)
    known[key(neighbor)] = success and BLOCKED or FREE
  end
end

-- A* over the currently known map. Cells we have not inspected yet are treated
-- as walkable (optimistic), so the search always heads towards the goal; when
-- a planned step turns out to be blocked we record it and re-plan.
local function search(start, goal, known)
  local startKey = key(start)
  local goalKey = key(goal)

  local open = MinHeap.new()
  local g = { [startKey] = 0 }
  local cameFrom = {}
  local positions = { [startKey] = start }

  open:insert(startKey, h(start, goal))

  while not open:empty() do
    local currentKey = open:pop()

    if currentKey == goalKey then
      return reconstruct(cameFrom, positions, goalKey)
    end

    local current = positions[currentKey]
    local nextG = g[currentKey] + 1

    for _, dir in ipairs(World.directions) do
      local neighbor = current + dir
      local nk = key(neighbor)
      if known[nk] ~= BLOCKED then
        local oldG = g[nk]

        if oldG == nil or nextG < oldG then
          g[nk] = nextG
          cameFrom[nk] = currentKey
          positions[nk] = neighbor

          local f = nextG + h(neighbor, goal)
          if oldG == nil or not open:contains(nk) then
            open:insert(nk, f)
          else
            open:decreaseKey(nk, f)
          end
        end
      end
    end
  end

  return nil
end

local function navigate(to --[[Vec3]])
  World.deserialize()

  local known = {}

  local current = World.pos
  local path = { current }

  while current ~= to do
    perceive(current, known)

    local plan = search(current, to, known)
    if not plan then
      return false
    end

    local nextPos = plan[2]
    if not nextPos then
      return false
    end

    local dir = nextPos - current
    if World.move(dir) then
      current = World.pos
      path[#path + 1] = current
    elseif World.noFuel then
      print("Ran out of Fuel!")
      return false
    else
      known[key(nextPos)] = BLOCKED
    end
  end

  return true
end

return navigate
