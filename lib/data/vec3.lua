local Vec3 = {}
local mt = {}
mt.__index = Vec3

function Vec3.new(x, y, z)
  return setmetatable({
    x = x,
    y = y,
    z = z,
  }, mt)
end

function mt.__add(a, b)
  return Vec3.new(a.x + b.x, a.y + b.y, a.z + b.z)
end

function mt.__sub(a, b)
  return Vec3.new(a.x - b.x, a.y - b.y, a.z - b.z)
end

function mt.__unm(a)
  return Vec3.new(-a.x, -a.y, -a.z)
end

function mt.__mul(a, b)
  if type(a) == "number" then
    return Vec3.new(a * b.x, a * b.y, a * b.z)
  elseif type(b) == "number" then
    return Vec3.new(a.x * b, a.y * b, a.z * b)
  end
  error("vec3: type error", 2)
end

function mt.__div(a, b)
  if type(b) ~= "number" or b == 0 then
    error("vec3: div by 0", 2)
  end
  return Vec3.new(a.x / b, a.y / b, a.z / b)
end

function mt.__eq(a, b)
  return a.x == b.x and a.y == b.y and a.z == b.z
end

function mt.__tostring(v)
  return string.format("[%g, %g, %g]", v.x, v.y, v.z)
end

function Vec3:manhattan(other)
  return math.abs(self.x - other.x)
       + math.abs(self.y - other.y)
       + math.abs(self.z - other.z)
end

function Vec3:euclidean(other)
  local dx = self.x - other.x
  local dy = self.y - other.y
  local dz = self.z - other.z
  return math.sqrt(dx * dx + dy * dy + dz * dz)
end

function Vec3:floor()
  return Vec3.new(math.floor(self.x), math.floor(self.y), math.floor(self.z))
end

function Vec3:key()
  return string.format("%d:%d:%d", self.x, self.y, self.z)
end

return Vec3
