-- Hull geometry for the harness: oriented boxes, their gap, and their overlap depth.
local geom = {}

-- Corners of an entity's collision box at its current position and orientation.
-- Orientation 0 faces north; the box's long side (y in the prototype) runs along the heading.
function geom.hull(pos, orientation, half_w, half_l)
  local a = orientation * 2 * math.pi
  local fx, fy = math.sin(a), -math.cos(a)   -- forward
  local rx, ry = -fy, fx                      -- right
  return {
    cx = pos.x, cy = pos.y,
    fx = fx, fy = fy, rx = rx, ry = ry,
    hw = half_w, hl = half_l,
    {x = pos.x + fx * half_l + rx * half_w, y = pos.y + fy * half_l + ry * half_w},
    {x = pos.x + fx * half_l - rx * half_w, y = pos.y + fy * half_l - ry * half_w},
    {x = pos.x - fx * half_l - rx * half_w, y = pos.y - fy * half_l - ry * half_w},
    {x = pos.x - fx * half_l + rx * half_w, y = pos.y - fy * half_l + ry * half_w},
  }
end

local function project(h, ax, ay)
  local lo, hi = math.huge, -math.huge
  for i = 1, 4 do
    local p = h[i].x * ax + h[i].y * ay
    if p < lo then lo = p end
    if p > hi then hi = p end
  end
  return lo, hi
end

-- Penetration depth along the axis of least overlap; 0 when the boxes are apart.
function geom.overlap_depth(a, b)
  local axes = {{a.fx, a.fy}, {a.rx, a.ry}, {b.fx, b.fy}, {b.rx, b.ry}}
  local least = math.huge
  for i = 1, 4 do
    local ax, ay = axes[i][1], axes[i][2]
    local alo, ahi = project(a, ax, ay)
    local blo, bhi = project(b, ax, ay)
    local o = math.min(ahi, bhi) - math.max(alo, blo)
    if o <= 0 then return 0 end
    if o < least then least = o end
  end
  return least
end

local function seg_point_dist2(px, py, ax, ay, bx, by)
  local dx, dy = bx - ax, by - ay
  local len2 = dx * dx + dy * dy
  local t = 0
  if len2 > 0 then
    t = ((px - ax) * dx + (py - ay) * dy) / len2
    if t < 0 then t = 0 elseif t > 1 then t = 1 end
  end
  local qx, qy = ax + dx * t - px, ay + dy * t - py
  return qx * qx + qy * qy
end

-- Distance between two hulls. Negative (minus the penetration depth) when they overlap.
function geom.gap(a, b)
  local depth = geom.overlap_depth(a, b)
  if depth > 0 then return -depth end
  local best = math.huge
  for i = 1, 4 do
    local a1, a2 = a[i], a[i % 4 + 1]
    for j = 1, 4 do
      local b1, b2 = b[j], b[j % 4 + 1]
      local d = seg_point_dist2(a1.x, a1.y, b1.x, b1.y, b2.x, b2.y)
      if d < best then best = d end
      d = seg_point_dist2(b1.x, b1.y, a1.x, a1.y, a2.x, a2.y)
      if d < best then best = d end
    end
  end
  return math.sqrt(best)
end

return geom
