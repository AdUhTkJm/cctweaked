local Vec3 = require("lib.data.vec3")
local Turtle = rawget(_G, "turtle")

local M = {}

M.up = Vec3.new(0, 1, 0)
M.down = Vec3.new(0, -1, 0)
M.east = Vec3.new(1, 0, 0)
M.west = Vec3.new(-1, 0, 0)
M.south = Vec3.new(0, 0, 1)
M.north = Vec3.new(0, 0, -1)

M.pos = Vec3.new(0, 0, 0)
M.current = M.north

M.directions = {
  M.up, M.down, M.east, M.south, M.west, M.north,
}

local leftOf = {
  [M.north:key()] = M.west,
  [M.west:key()]  = M.south,
  [M.south:key()] = M.east,
  [M.east:key()]  = M.north,
}

local rightOf = {
  [M.north:key()] = M.east,
  [M.east:key()]  = M.south,
  [M.south:key()] = M.west,
  [M.west:key()]  = M.north,
}

function M.turnLeft()
  local turned = Turtle.turnLeft()
  if turned ~= false then
    M.current = leftOf[M.current:key()]
  end
  return turned
end

function M.turnRight()
  local turned = Turtle.turnRight()
  if turned ~= false then
    M.current = rightOf[M.current:key()]
  end
  return turned
end

function M.rotate(target)
  if target == M.up or target == M.down then
    error("Cannot rotate upward/downward", 2)
  end
  local turns = 0
  while M.current ~= target and turns < 4 do
    M.turnLeft()
    turns = turns + 1
  end
  return M.current == target
end

function M.refuel()
  local level = Turtle.getFuelLevel()
  if level == "unlimited" or level >= 10 then
    return
  end

  before = Turtle.getSelectedSlot()
  Turtle.select(12)
  turtle.refuel()
  Turtle.select(before)
end

function M.move(dir)
  M.refuel()
  
  local moved
  if dir == M.up then
    moved = Turtle.up()
    if moved then
      M.pos = M.pos + M.up
    end
  elseif dir == M.down then
    moved = Turtle.down()
    if moved then
      M.pos = M.pos + M.down
    end
  else
    if not M.rotate(dir) then
      return false
    end
    moved = Turtle.forward()
    if moved then
      M.pos = M.pos + dir
    end
  end
  return moved
end

function M.inspect(dir)
  if dir == M.up then
    return Turtle.inspectUp()
  elseif dir == M.down then
    return Turtle.inspectDown()
  else
    if not M.rotate(dir) then
      return false
    end
    return Turtle.inspect()
  end
end

return M
