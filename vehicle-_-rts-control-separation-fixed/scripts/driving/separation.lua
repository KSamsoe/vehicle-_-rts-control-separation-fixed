-- Vehicle separation while driving.
--
-- Upstream's "aura" only woke up once a vehicle had already stopped moving, and then pushed
-- vehicles apart with teleport(). Nothing looked at other vehicles when choosing a speed or a
-- heading, so vehicles drove into each other first. Worse, the steering writes orientation
-- directly and the game does not collision-check that write: a vehicle turning next to another
-- ends up with overlapping hulls, and the game then refuses to move either of them.
--
-- This module makes each driven vehicle look ahead every tick:
--   * it needs room to turn, so it keeps its whole turning circle clear of other vehicles
--     (of a parked vehicle's actual hull; of a moving vehicle's turning circle too)
--   * it predicts where its neighbours will be, and if its path runs into one of them it
--     picks the smallest change of heading that goes round, and stays with it until it is past
--   * it caps its speed so it can stop short of anything in front of it
--   * near its goal, if a parked vehicle is in the way, it parks where it is instead of pushing
--
-- Who gives way: a parked or player-driven vehicle never does. Between two driven vehicles the
-- one with the higher unit number steers round the other, and brakes earlier. Traffic going
-- the same way is followed, not overtaken.
--
-- Nothing here calls teleport() except unpin(), which only acts on hulls that already overlap
-- (the game has frozen them and driving cannot fix that).

local Geometry = require("scripts.vehicles.movement.aura_geometry")
local Validator = require("scripts.vehicle_groups.validator")

local TWO_PI = 2 * math.pi
local INF = math.huge

-- Tuning. Distances in tiles, times in ticks, speeds in tiles per tick.
local MARGIN = 0.7             -- space kept beyond touching distance when steering round
local RELEASE_MARGIN = 0.4     -- extra clearance the straight path needs before a swerve ends
local CONTACT_MARGIN = 0.3     -- this close to touching distance counts as touching, for braking
local SCAN_INTERVAL = 6        -- ticks between neighbour searches
local SCAN_BASE = 12           -- search radius at a standstill
local SCAN_MAX = 64
local INDEX_MARGIN = 48        -- how far beyond the driven vehicles the shared search reaches
local NEAR_KEEP = 2.5          -- a neighbour this close beyond touching distance is always considered
local FAR_SKIP2 = 14 * 14      -- beyond this many tiles (squared), one we are not closing on is ignored outright
local CLOSING_TICKS = 90       -- ...as is one we would reach within this long at the present closing speed
local COMFORT_BUFFER = 0.9     -- room left in front when stopping behind something
local YIELDER_BUFFER = 0.25    -- same, behind a vehicle that is meant to give way to us
local ASSIST_MAX = 0.018       -- strongest braking we apply ourselves when the engine's is not enough
local COMFORT_DECEL = 0.004    -- braking assumed when planning: full speed to a stop in about a second
local SIDE_SWITCH_SPEED = 0.08 -- only this slow may a swerve change from one side to the other
local SQUEEZE_MARGIN = 0.35    -- clearance accepted for threading a gap when nothing roomier is open
local REPROBE_TICKS = 10       -- how often the ground along a swerve is checked again
local SWITCH_TICKS = 6         -- a different heading must stay the best this long before we take it
local RELEASE_TICKS = 8        -- the straight path must stay clear this long before a swerve ends
local BIAS_RISE = 0.012        -- how fast the steering offset may grow, orientation per tick
local BIAS_FALL = 0.006        -- and how fast it relaxes back
local IMPATIENT_TICKS = 75     -- held this long by a vehicle that should give way: go round it
local SETTLE_TICKS = 40        -- held this long by a parked vehicle near the goal: park here
local SETTLE_ANYWAY_TICKS = 150 -- held this long by anything near the goal: park here
local STRICT_TICKS = 20        -- held this long with nothing to steer round: back away from it
local REVERSE_AFTER = 20       -- held this long and unable to turn: back straight out
local REVERSE_TICKS = 40       -- for this long
local REVERSE_ROOM = 1.5       -- if there is this much clear behind
local REVERSE_AGAIN = 90       -- and not again for this long
local WATCHDOG_TICKS = 240     -- swerving or waiting this long without getting nearer: new route
local ROUTE_LIMBO_TICKS = 360  -- asked for a new route and none came in this long: end the order
local GIVE_UP_TICKS = 420      -- held this long anywhere: hand over to stuck detection
local PROBE_TTL = 30           -- how long a "that way is blocked by terrain" answer is trusted
local CREEP = 0.03             -- below this a speed cap means "stop and wait"
local SLACK = 0.15             -- clearance a vehicle already inside a margin may give up
local SLOW = 0.03              -- slower than this a vehicle is treated as standing
local PASSING_ALONG = -0.8     -- courses this nearly opposite: it is driving past, not across
local DEBUG = false            -- log steering picks and watchdog events to factorio-current.log

-- Heading changes tried when the path is blocked, smallest first, right before left.
local OFFSETS = {}
for _, k in ipairs({0.5, 1, 2, 3, 4, 5, 6, 8}) do
  OFFSETS[#OFFSETS + 1] = k / 24
  OFFSETS[#OFFSETS + 1] = -k / 24
end

local dims = {}
local function dims_of(entity)
  local name = entity.name
  local d = dims[name]
  if not d then
    local cb = entity.prototype.collision_box
    local hw = math.abs(cb.right_bottom.x - cb.left_top.x) / 2
    local hl = math.abs(cb.right_bottom.y - cb.left_top.y) / 2
    d = {hw = hw, hl = hl, w = hw * 2, l = hl * 2, r = math.sqrt(hw * hw + hl * hl)}
    dims[name] = d
  end
  return d
end

-- (looked up once a tick: reading a setting is a call into the game too)
local enabled_tick, enabled = -1, true
local function is_enabled(tick)
  if enabled_tick ~= tick then
    local s = settings.global["autodrive-separation-enabled"]
    enabled_tick, enabled = tick, (not s or s.value) and true or false
  end
  return enabled
end

local function is_escort(state)
  return (state.follow or state.follow_vehicle_id or state.follow_player_index
    or state.drive_mode == "follow_player" or state.drive_mode == "follow_vehicle") and true or false
end

local function is_flying_or_spider(entity_or_state)
  return AD_vehicle and AD_vehicle.is_flying_or_spider and AD_vehicle.is_flying_or_spider(entity_or_state) or false
end

-- Time until a point moving at (vx, vy) from (px, py) is too close to neighbour n: nearer
-- than touching distance plus `extra`. INF if it never will be.
--
-- If we are already nearer than that, the question becomes "does this get us much closer
-- than we are now": the zone shrinks to a little inside our present distance (see shrink).
-- That way a vehicle that has ended up close to another can still slide away or along it.
--
-- A moving neighbour is a circle (it may turn) that keeps its velocity. A parked one is its
-- hull, grown by our own turning radius: a box in its own frame. So is one coming straight
-- past us the other way (see `boxed` in observe).
local function shrink(extra, clearance)
  if clearance >= extra then return extra end
  -- give up at most SLACK of the room we have, but never go inside touching distance
  -- unless we are already there, and then no deeper
  local e = clearance - SLACK
  local floor = clearance - 0.02
  if floor > 0 then floor = 0 end
  if e < floor then e = floor end
  return e
end

local function time_to_hit(px, py, vx, vy, n, extra)
  local strict = n.strict
  if n.boxed then
    local rx, ry = px - n.x, py - n.y
    local lx = rx * n.sx + ry * n.sy          -- across its hull
    local ly = rx * n.fx + ry * n.fy          -- along its hull
    local rvx, rvy = vx - n.vx, vy - n.vy     -- our motion as it sees it (it may be moving too)
    local lvx = rvx * n.sx + rvy * n.sy
    local lvy = rvx * n.fx + rvy * n.fy
    local clearance = math.max(math.abs(lx) - n.box_x, math.abs(ly) - n.box_y)
    if strict and clearance < extra then
      -- we are being held up by this one: only a way that does not close on it will do
      if -(lx * lvx + ly * lvy) > 1e-6 then return 0 end
      return INF
    end
    extra = shrink(extra, clearance)
    local ex, ey = n.box_x + extra, n.box_y + extra
    if ex <= 0 or ey <= 0 then return INF end
    local t_in, t_out = -INF, INF
    if math.abs(lvx) < 1e-9 then
      if math.abs(lx) >= ex then return INF end
    else
      local a, b = (-ex - lx) / lvx, (ex - lx) / lvx
      if a > b then a, b = b, a end
      if a > t_in then t_in = a end
      if b < t_out then t_out = b end
    end
    if math.abs(lvy) < 1e-9 then
      if math.abs(ly) >= ey then return INF end
    else
      local a, b = (-ey - ly) / lvy, (ey - ly) / lvy
      if a > b then a, b = b, a end
      if a > t_in then t_in = a end
      if b < t_out then t_out = b end
    end
    if t_in > t_out or t_out < 0 then return INF end
    return t_in > 0 and t_in or 0
  end

  local dx, dy = n.x - px, n.y - py
  local rvx, rvy = vx - n.vx, vy - n.vy
  local closing = dx * rvx + dy * rvy
  if closing <= 0 then return INF end
  local dist2 = dx * dx + dy * dy
  local clearance = math.sqrt(dist2) - n.reach
  if strict and clearance < extra then return 0 end      -- closing, and it is holding us up
  extra = shrink(extra, clearance)
  local reach = n.reach + extra
  if reach <= 0 then return INF end
  local c = dist2 - reach * reach
  local a = rvx * rvx + rvy * rvy
  if a < 1e-10 then return INF end
  local disc = closing * closing - a * c
  if disc < 0 then return INF end
  return (closing - math.sqrt(disc)) / a
end

-- Is the point (x, y) somewhere we could not stand because of neighbour n?
local function covers(n, x, y, extra)
  local rx, ry = x - n.x, y - n.y
  if n.parked then
    return math.abs(rx * n.sx + ry * n.sy) < n.box_x + extra and math.abs(rx * n.fx + ry * n.fy) < n.box_y + extra
  end
  local reach = n.reach + extra
  return rx * rx + ry * ry < reach * reach
end

-- One reading of each vehicle per tick, shared by every vehicle that looks at it.
--
-- Reading an entity's position, heading and speed are calls into the game. Thirty vehicles in a
-- block each watching the other twenty-nine would make 870 sets of them a tick; taken once per
-- vehicle it is thirty.
--
-- The table is rebuilt from the game's state every tick and never saved, so it is the same on
-- every machine in a multiplayer game. A vehicle that changes its own heading or speed during
-- the tick writes the change back (see moved_itself), so vehicles ticked after it see it.
local snap_tick, snap = -1, {}
-- per vehicle, this tick only: the neighbours near enough for a turn of its hull to reach
local turn_watch, turn_watch_tick = {}, {}
local function snapshot(entity, id, tick, name)
  if snap_tick ~= tick then snap_tick, snap = tick, {} end
  local rec = snap[id]
  if rec == nil then
    if entity.valid then
      local p, o, s = entity.position, entity.orientation, entity.speed or 0
      local a = o * TWO_PI
      local fx, fy = math.sin(a), -math.cos(a)
      local d = (name and dims[name]) or dims_of(entity)
      local ns = mod.vehicles and mod.vehicles[id]
      local driven = (ns and ns.path and #ns.path > 0 and not ns.arrived) and true or false
      local abs_speed = math.abs(s)
      rec = {
        id = id, x = p.x, y = p.y, o = o, s = s, abs_speed = abs_speed,
        vx = fx * s, vy = fy * s,
        fx = fx, fy = fy, sx = -fy, sy = fx,
        hw = d.hw, hl = d.hl, w = d.w, l = d.l, r = d.r,
        driven = driven,
        parked = (not driven) and abs_speed < 0.01,
        state = ns,
      }
      rec.view = {__index = rec}      -- what one observer's notes about it fall back to
    else
      rec = false
    end
    snap[id] = rec
  end
  return rec
end

local function moved_itself(id, tick, orientation, speed)
  if snap_tick ~= tick then return end
  local rec = snap[id]
  if not rec then return end
  if orientation then
    local a = orientation * TWO_PI
    local fx, fy = math.sin(a), -math.cos(a)
    rec.o, rec.fx, rec.fy, rec.sx, rec.sy = orientation, fx, fy, -fy, fx
  end
  if speed then
    rec.s, rec.abs_speed = speed, math.abs(speed)
  end
  rec.vx, rec.vy = rec.fx * rec.s, rec.fy * rec.s
end

-- Which vehicles are about: asked of the game once per surface every SCAN_INTERVAL ticks and
-- shared, instead of once per vehicle. (Per vehicle it was the most expensive thing here: a
-- search, then several more calls about every vehicle found.) Kept in the mod's saved table so
-- that every machine in a multiplayer game has the same one.
--
-- It covers the area the driven vehicles were in when it was built, plus a margin. A vehicle
-- outside that area (the first to move, or one far from the rest) asks for itself, and the
-- next shared search takes it in.
local flying_names = {}
local function shared_index(vehicle, sep, pos, tick)
  local all = mod.sep_index
  if not all then
    all = {}
    mod.sep_index = all
  end
  local surface_index = vehicle.surface_index
  local idx = all[surface_index]
  if not idx then
    idx = {tick = -1000}
    all[surface_index] = idx
  end
  if not idx.nx1 then
    idx.nx1, idx.nx2, idx.ny1, idx.ny2 = pos.x, pos.x, pos.y, pos.y
  else
    if pos.x < idx.nx1 then idx.nx1 = pos.x elseif pos.x > idx.nx2 then idx.nx2 = pos.x end
    if pos.y < idx.ny1 then idx.ny1 = pos.y elseif pos.y > idx.ny2 then idx.ny2 = pos.y end
  end
  if tick - idx.tick >= SCAN_INTERVAL then
    local x1, y1 = idx.nx1 - INDEX_MARGIN, idx.ny1 - INDEX_MARGIN
    local x2, y2 = idx.nx2 + INDEX_MARGIN, idx.ny2 + INDEX_MARGIN
    local found = vehicle.surface.find_entities_filtered{area = {{x1, y1}, {x2, y2}}, type = "car"}
    local ents, ids, names, forces = {}, {}, {}, {}
    local k = 0
    for i = 1, #found do
      local e = found[i]
      local name = e.name
      local flying = flying_names[name]
      if flying == nil then
        flying = is_flying_or_spider(e)
        flying_names[name] = flying
        dims_of(e)
      end
      if not flying then
        k = k + 1
        ents[k], ids[k], names[k], forces[k] = e, e.unit_number, name, e.force_index
      end
    end
    idx.ents, idx.ids, idx.names, idx.forces = ents, ids, names, forces
    idx.x1, idx.y1, idx.x2, idx.y2 = x1, y1, x2, y2
    idx.tick = tick
    idx.nx1, idx.nx2, idx.ny1, idx.ny2 = pos.x, pos.x, pos.y, pos.y
  end
  return idx
end

local function scan(sep, vehicle, pos, stop_dist, my_id, tick)
  if sep.near and sep.near_ids and sep.scan_tick and (tick - sep.scan_tick) < SCAN_INTERVAL then return end
  sep.scan_tick = tick
  local radius = math.min(SCAN_MAX, SCAN_BASE + stop_dist)
  local near, ids = {}, {}
  local idx = shared_index(vehicle, sep, pos, tick)
  if idx.ids and pos.x - radius >= idx.x1 and pos.x + radius <= idx.x2
     and pos.y - radius >= idx.y1 and pos.y + radius <= idx.y2 then
    local my_force = vehicle.force_index
    local reach2 = (radius + 3) * (radius + 3)       -- the index may be a few ticks old
    local all_ents, all_ids, all_names, all_forces = idx.ents, idx.ids, idx.names, idx.forces
    for i = 1, #all_ids do
      local id = all_ids[i]
      if id ~= my_id then
        local rec = snapshot(all_ents[i], id, tick, all_names[i])
        if rec then
          local dx, dy = rec.x - pos.x, rec.y - pos.y
          if dx * dx + dy * dy <= reach2 then
            local their_force = all_forces[i]
            if their_force == my_force or not game.forces[my_force].is_enemy(game.forces[their_force]) then
              near[#near + 1] = all_ents[i]
              ids[#ids + 1] = id
            end
          end
        end
      end
    end
  else
    local found = vehicle.surface.find_entities_filtered{position = pos, radius = radius, type = "car"}
    local my_force = vehicle.force
    for i = 1, #found do
      local e = found[i]
      local id = e.unit_number
      if id ~= my_id and not is_flying_or_spider(e) and not my_force.is_enemy(e.force) then
        near[#near + 1] = e
        ids[#ids + 1] = id
      end
    end
  end
  sep.near, sep.near_ids = near, ids
end

-- The neighbours that matter to this vehicle this tick, as it sees them: the shared reading,
-- plus the things that depend on who is looking (does it give way to us, do we steer round it,
-- how close is touching).
--
-- Most neighbours do not matter. Vehicles driving along beside us at our own speed are the
-- common case, in a formation, and there is nothing to work out about them. One is kept if we
-- steer round its kind (parked, held up, oncoming), if it is close, or if we are closing on it
-- fast enough to be there within the time it takes to stop. Also returns the ones near enough
-- for a turn of our hull to reach.
local function observe(sep, state, my_id, my_d, px, py, my_vx, my_vy, my_speed, tick)
  local list = {}
  local close = nil
  local near, ids = sep.near, sep.near_ids
  local impatient = sep.impatient
  local in_convoy = state.drive_mode == "convoy" and state.convoy_id ~= nil
  local my_long = math.max(my_d.hl, my_d.hw)
  local my_r = my_d.r
  local hard_stop = my_speed * my_speed / (2 * ASSIST_MAX)
  if snap_tick ~= tick then snap_tick, snap = tick, {} end
  local readings = snap
  for i = 1, #near do
    local id = ids[i]
    local rec = readings[id]
    if rec == nil then rec = snapshot(near[i], id, tick) end
    -- First the cheapest test: far off and not getting any nearer. That is most of a formation.
    local dx, dy, dist2, closing
    if rec then
      dx, dy = rec.x - px, rec.y - py
      dist2 = dx * dx + dy * dy
      closing = dx * (my_vx - rec.vx) + dy * (my_vy - rec.vy)
      if dist2 > FAR_SKIP2 and closing <= 0 then rec = false end
    end
    if rec then
      local driven = rec.driven
      local same_convoy = false
      if in_convoy and driven then
        local ns = rec.state
        same_convoy = ns.drive_mode == "convoy" and state.convoy_id == ns.convoy_id
      end
      -- Centre distance at which we count as touching a vehicle that can still turn: both
      -- turning circles. Inside a convoy, nose to tail in one line.
      local reach = same_convoy and (my_long + math.max(rec.hl, rec.hw)) or (my_r + rec.r)

      -- Does it give way to us? Only a driven vehicle with a higher unit number does, and
      -- only until we have lost patience with it.
      local is_impatient = (impatient and impatient[id] and impatient[id] > tick) and true or false
      local yields = driven and id > my_id and not is_impatient
      -- Do we steer round it? Not inside a convoy and not if it gives way to us. Otherwise:
      --   standing or crawling   yes, it is an obstacle
      --   coming towards us      yes, pass on the right
      --   going our way          no, follow it (the speed cap drops us in behind)
      --   crossing our path      no, let it by (the speed cap again). Steering round where a
      --                          crossing vehicle is predicted to be swings the heading
      --                          about every time either of us changes speed.
      -- how its course lies against ours: 1 the same way, -1 head on (nil if either is standing)
      local along = nil
      local ns_speed = rec.abs_speed
      if ns_speed > SLOW and my_speed > SLOW then
        along = (rec.vx * my_vx + rec.vy * my_vy) / (ns_speed * my_speed)
      end
      local avoid
      if same_convoy or yields then
        avoid = false
      else
        avoid = true
        if driven and not is_impatient and along then
          avoid = along < -0.5
        end
      end
      -- What shape is it, for keeping clear of? A vehicle that may turn at any moment is
      -- its whole turning circle. A parked one is just its hull. So is one driving
      -- straight past us the other way: it is not about to turn across us, and allowing
      -- for a circle there made two columns in neighbouring lanes weave round each other
      -- when they had room to drive by. (If it does turn, its own turn check and ours
      -- still keep the hulls apart.)
      local boxed = rec.parked or (along ~= nil and along < PASSING_ALONG)

      local keep = avoid
      if not keep then
        local near_by = reach + NEAR_KEEP + hard_stop
        if dist2 <= near_by * near_by then
          keep = true
        else
          if closing > 0 then
            local dist = math.sqrt(dist2)
            keep = (dist - reach) <= (closing / dist) * CLOSING_TICKS + NEAR_KEEP
          end
        end
      end
      if keep then
        local n = setmetatable({
          same_convoy = same_convoy, reach = reach, yields = yields, avoid = avoid, boxed = boxed,
          box_x = rec.hw + my_r, box_y = rec.hl + my_r,
          strict = (sep.strict_id == id and sep.strict_until and sep.strict_until > tick) and true or false,
        }, rec.view)
        list[#list + 1] = n
      end
      local turn_reach = my_r + rec.r + 0.15
      if dist2 < turn_reach * turn_reach then
        close = close or {}
        close[#close + 1] = rec
      end
    end
  end
  return list, close
end

-- How far we can travel from (px, py) along (dx, dy) at speed v before we are too close to one
-- of the neighbours we steer round. t0 shifts moving neighbours forward in time first.
local function free_run(px, py, dx, dy, v, list, extra, limit, t0)
  local best, who = limit, nil
  local vx, vy = dx * v, dy * v
  for i = 1, #list do
    local n = list[i]
    if n.avoid then
      local nx, ny = n.x, n.y
      if t0 and t0 > 0 and not n.parked then
        n.x, n.y = nx + n.vx * t0, ny + n.vy * t0
      end
      local dist = time_to_hit(px, py, vx, vy, n, extra) * v
      n.x, n.y = nx, ny
      if dist < best then best, who = dist, n end
    end
  end
  return best, who
end

-- Is the ground at `point` somewhere this vehicle could be (ignoring other vehicles)?
local function world_clear(vehicle, state, point, my_r)
  local surface = vehicle.surface
  if AD_collision and AD_collision.is_water_tile and AD_collision.is_water_tile(surface, point) then
    return false
  end
  local avoid_rocks, avoid_trees
  if AD_vehicle and AD_vehicle.master_get_vehicle_buffer then
    local _, _, _, _, rocks, trees = AD_vehicle.master_get_vehicle_buffer(vehicle, state)
    avoid_rocks, avoid_trees = rocks, trees
  end
  local opts = {mtype = "ground", ignore_vehicles = true, avoid_rocks = avoid_rocks, avoid_trees = avoid_trees}
  local found = surface.find_entities_filtered{position = point, radius = my_r + 1.5}
  for i = 1, #found do
    local ent = found[i]
    if ent.valid and ent.type ~= "car" and AD_collision and AD_collision.master_is_obstacle(ent, vehicle, opts) then
      if Validator.dist_to_bbox(point, ent) < my_r then
        return false
      end
    end
  end
  return true
end

local function hull(pos, d, orientation, margin)
  return Geometry.get_obb(pos, d.w, d.l, orientation, margin)
end

-- Hulls that already overlap cannot be driven apart: the game blocks every move. This is the
-- one case that still needs a positional shift. The vehicle that gives way moves, a little
-- per tick, straight out along the axis of least overlap.
local function unpin(state, vehicle, pos, my_d, list, my_id)
  for i = 1, #list do
    local n = list[i]
    local dx, dy = n.x - pos.x, n.y - pos.y
    if dx * dx + dy * dy < (my_d.r + n.r) ^ 2 then
      local mine = hull(pos, my_d, vehicle.orientation, 0)
      local theirs = hull({x = n.x, y = n.y}, n, n.o, 0)
      local hit, depth, axis = Geometry.check_obb_intersection(mine, theirs)
      if hit and depth > 0.02 and (not n.driven or n.id < my_id) then
        local ax, ay
        if axis and (axis.x ~= 0 or axis.y ~= 0) then
          ax, ay = -axis.x, -axis.y          -- axis points from us to them
        else
          local len = math.sqrt(dx * dx + dy * dy)
          if len > 0.001 then ax, ay = -dx / len, -dy / len else ax, ay = 1, 0 end
        end
        local step = math.min(0.08, depth + 0.02)
        local target = {x = pos.x + ax * step, y = pos.y + ay * step}
        if Validator.is_valid_aura_shift(vehicle.surface, target, vehicle, n.id, "ground") then
          vehicle.teleport(target)
          state.sep.unpinned_tick = game.tick
          return true
        end
      end
    end
  end
  return false
end

local function settle(state, vehicle)
  state.has_reached_final_segment = true
  if AD_driving and AD_driving.master_hold_vehicle_stop then
    AD_driving.master_hold_vehicle_stop(state, vehicle, true)
  end
  local guard = 0
  while state.path and #state.path > 0 and guard < 500 do
    guard = guard + 1
    if AD_path and AD_path.remove_path_segment then
      AD_path.remove_path_segment(state)
    else
      table.remove(state.path, 1)
    end
  end
  local sep = state.sep
  if sep then
    sep.hold_since, sep.hold_by, sep.bias, sep.swerve, sep.pick = nil, nil, 0, nil, nil
  end
end

local function relax(sep)
  local bias = sep.bias or 0
  if bias > BIAS_FALL then
    bias = bias - BIAS_FALL
  elseif bias < -BIAS_FALL then
    bias = bias + BIAS_FALL
  else
    bias = 0
  end
  sep.bias = bias
  sep.swerve, sep.pick, sep.want, sep.want_since, sep.clear_since = nil, nil, nil, nil, nil
  sep.hold_since, sep.hold_by = nil, nil
end

return function(driving)
  local Sep = {}
  driving.separation = Sep

  -- Called once per tick for a vehicle that is following a path, before its speed and heading
  -- are decided. Fills state.sep with:
  --   bias   heading offset to add to the bearing of the next waypoint (orientation units)
  --   cap    highest speed allowed this tick, or nil for no limit
  -- Returns "parked" when the vehicle has just been parked short of an occupied goal, "skipped"
  -- when it dropped a waypoint that a vehicle is sitting on, "repath" when it has asked for a
  -- new route, "reversing" when it has started backing out of a wedge, otherwise nil. Any of
  -- these means: nothing more to do for it this tick.
  Sep.update = function(state, vehicle, waypoint, range)
    local sep = state.sep
    if not sep then
      sep = {bias = 0}
      state.sep = sep
    end
    local tick = game.tick
    sep.cap = nil
    sep.tick = tick

    if not is_enabled(tick) or state.is_spider or is_flying_or_spider(state) then
      sep.bias = 0
      sep.hold_since, sep.hold_by = nil, nil
      return nil
    end

    local my_id = state.id or vehicle.unit_number
    sep.id = my_id
    local me = snapshot(vehicle, my_id, tick)
    if not me then return nil end
    local pos = {x = me.x, y = me.y}
    local speed = me.s
    local abs_speed = me.abs_speed
    local my_d = me
    local my_r = me.r
    -- (the mod works braking strength out from the prototype each time it is asked;
    -- twice a second is often enough)
    local decel = sep.decel
    if not decel or (tick - (sep.decel_tick or 0)) >= 30 then
      decel = (driving.master_get_vehicle_deceleration and driving.master_get_vehicle_deceleration(vehicle, state)) or 0.0016
      -- A tank's own brakes take some 35 tiles to stop it from full speed. Planning round
      -- that would mean watching every vehicle for 50 tiles about. We brake as hard as this
      -- at least, adding to the engine's braking where it falls short (see further down).
      if decel < COMFORT_DECEL then decel = COMFORT_DECEL end
      sep.decel, sep.decel_tick = decel, tick
    end
    local stop_dist = abs_speed * abs_speed / (2 * decel)

    scan(sep, vehicle, pos, stop_dist, my_id, tick)
    if not sep.near or #sep.near == 0 then
      relax(sep)
      return nil
    end

    if sep.impatient then
      for id, expires in pairs(sep.impatient) do
        if expires <= tick then sep.impatient[id] = nil end
      end
      if not next(sep.impatient) then sep.impatient = nil end
    end

    local hx, hy = me.fx, me.fy
    local list, close = observe(sep, state, my_id, my_d, pos.x, pos.y, hx * speed, hy * speed, abs_speed, tick)
    turn_watch[my_id] = close         -- for can_turn_to, later this tick
    turn_watch_tick[my_id] = tick
    if #list == 0 then
      relax(sep)
      return nil
    end

    if unpin(state, vehicle, pos, my_d, list, my_id) then
      sep.cap = 0
      return nil
    end

    -- ---------------------------------------------------------------- steering
    local wx, wy = waypoint.x - pos.x, waypoint.y - pos.y
    local wlen = math.sqrt(wx * wx + wy * wy)
    local chosen = 0
    local no_way = false
    local squeeze = nil
    local terrain_ahead = false
    if wlen > 0.05 then
      wx, wy = wx / wlen, wy / wlen
      local eval_speed = math.max(abs_speed, 0.1)
      local look = math.max(10, math.min(40, stop_dist + 8))
      local need0 = math.min(look, wlen)

      -- Is the way to the next waypoint clear of the vehicles we must steer round? Once we
      -- have started to swerve it has to be clear by a wider margin, and stay clear, before
      -- we stop: otherwise the heading would flick back and forth at the edge.
      local margin0 = sep.swerve and (MARGIN + RELEASE_MARGIN) or MARGIN
      local run0, who0 = free_run(pos.x, pos.y, wx, wy, eval_speed, list, margin0, need0)
      local blocked = run0 < need0

      -- The blocker may be sitting on the waypoint itself. If that is the last one there is
      -- nothing to steer round to: drive up and stop. If the path goes on, steer round as
      -- usual and drop the waypoint once we are close, so we head for the one after it.
      local sits_on_it = false
      if blocked and who0 and covers(who0, waypoint.x, waypoint.y, MARGIN) then
        if state.path and #state.path > 1 then
          local seg = state.path[1]
          local plain = type(seg) == "table" and not (seg.is_loop_waypoint or seg.waypoint_id or seg.waypoint_idx
            or seg.target_idx or seg.is_throat_out or seg.is_patrol_approach)
          if plain and wlen < who0.reach + MARGIN + 3 and AD_path and AD_path.remove_path_segment then
            AD_path.remove_path_segment(state)
            return "skipped"
          end
          sits_on_it = not plain
        else
          sits_on_it = true
        end
      end

      if blocked and not sits_on_it then
        sep.clear_since = nil
        sep.swerve = true
        local base = math.atan2(wy, wx)
        local dev_look = math.max(6, 2 * (who0 and who0.reach or 2 * my_r) + 3)
        local bad = sep.bad
        local best_k = nil
        local current_free = false
        -- If the heading we picked stops being free, look on the same side first: never
        -- swing right round to the other side while this side still has a way through.
        -- And never swing over to the other side at speed: that sweeps the nose through
        -- everything in between. Slow right down first (the speed section does, when no
        -- heading is clear) and only then look the other way.
        local side = sep.pick and (OFFSETS[sep.pick] > 0 and 1 or -1) or nil
        local passes = 1
        if side and abs_speed <= SIDE_SWITCH_SPEED then passes = 2 end
        for pass = 1, passes do
        if best_k then break end
        for k = 1, #OFFSETS do
          local same_side = (not side) or ((OFFSETS[k] > 0 and 1 or -1) == side)
          if ((pass == 1) == same_side or not side) and not (bad and bad[k] and bad[k] > tick) then
            local a = base + OFFSETS[k] * TWO_PI
            local cx, cy = math.cos(a), math.sin(a)
            local run = free_run(pos.x, pos.y, cx, cy, eval_speed, list, MARGIN, dev_look)
            if run >= dev_look then
              local ok = true
              -- Free of vehicles: is the ground there usable? Asked when a heading is first
              -- considered, and again every so often while we drive along it, because a
              -- swerve can carry us well away from the route the pathfinder checked.
              local recheck = k == sep.pick and (tick - (sep.probe_tick or 0)) >= REPROBE_TICKS
              if k ~= sep.pick or recheck then
                local reach = math.min(dev_look, 2 * my_r + 1)
                ok = world_clear(vehicle, state, {x = pos.x + cx * reach, y = pos.y + cy * reach}, my_r)
                if ok and recheck then
                  -- and further out, as far as we would need to stop
                  local far = reach + math.min(8, stop_dist) + 2
                  ok = world_clear(vehicle, state, {x = pos.x + cx * far, y = pos.y + cy * far}, my_r)
                end
                if recheck then sep.probe_tick = tick end
                if not ok then
                  bad = bad or {}
                  bad[k] = tick + PROBE_TTL
                  sep.bad = bad
                  if k == sep.pick then terrain_ahead = true end
                end
              end
              if ok then
                if k == sep.pick then current_free = true end
                if not best_k then best_k = k end
                if current_free or k > (sep.pick or 0) then break end
              end
            end
          end
        end
        end
        -- Nothing at full clearance. Is there a gap we could thread with less room to spare?
        -- (Between two vehicles parked a formation's width apart there is, but only just.)
        if not best_k and not current_free then
          if free_run(pos.x, pos.y, wx, wy, eval_speed, list, SQUEEZE_MARGIN, need0) >= need0 then
            squeeze = "straight"
          else
            for k = 1, #OFFSETS do
              local same_side = (not side) or ((OFFSETS[k] > 0 and 1 or -1) == side)
              if (same_side or passes == 2) and not (bad and bad[k] and bad[k] > tick) then
                local a = base + OFFSETS[k] * TWO_PI
                local cx, cy = math.cos(a), math.sin(a)
                if free_run(pos.x, pos.y, cx, cy, eval_speed, list, SQUEEZE_MARGIN, dev_look) >= dev_look then
                  local reach = math.min(dev_look, 2 * my_r + 1)
                  if world_clear(vehicle, state, {x = pos.x + cx * reach, y = pos.y + cy * reach}, my_r) then
                    best_k = k
                    squeeze = "round"
                    break
                  else
                    bad = bad or {}
                    bad[k] = tick + PROBE_TTL
                    sep.bad = bad
                  end
                end
              end
            end
          end
        end
        if not best_k and not current_free and not squeeze then no_way = true end
        -- No heading is clear: keep the one we have and wait. Turning to whichever blocked
        -- heading looks least bad only makes a boxed-in vehicle swing about on the spot;
        -- the watchdog further down asks for a new route instead.

        -- Stay with the heading we already picked while it is still free. Take a different
        -- one only after it has been the better choice for a few ticks running.
        local pick = sep.pick
        if squeeze == "straight" then
          pick = nil
          sep.want, sep.want_since = nil, nil
        elseif not pick or not current_free then
          pick = best_k or pick
          sep.want, sep.want_since = nil, nil
        elseif best_k and best_k ~= pick then
          if sep.want ~= best_k then
            sep.want, sep.want_since = best_k, tick
          elseif tick - sep.want_since >= SWITCH_TICKS then
            pick = best_k
            sep.want, sep.want_since = nil, nil
          end
        else
          sep.want, sep.want_since = nil, nil
        end
        sep.pick = pick
        chosen = pick and OFFSETS[pick] or 0

        if DEBUG and sep.dbg ~= pick then
          sep.dbg = pick
          log(string.format("[sep] t=%d id=%d (%.1f,%.1f) blocked by %s run0=%.2f/%.2f pick=%s",
            tick, my_id, pos.x, pos.y, tostring(who0 and who0.id), run0, need0, tostring(chosen)))
        end
      elseif sep.swerve and not sits_on_it then
        -- clear again: hold the swerve a moment longer, then let go
        sep.clear_since = sep.clear_since or tick
        if tick - sep.clear_since >= RELEASE_TICKS then
          sep.swerve, sep.pick, sep.want, sep.want_since, sep.clear_since = nil, nil, nil, nil, nil
        else
          chosen = sep.pick and OFFSETS[sep.pick] or 0
        end
      else
        sep.swerve, sep.pick, sep.want, sep.want_since, sep.clear_since = nil, nil, nil, nil, nil
      end
    end

    local bias = sep.bias or 0
    local toward_zero = math.abs(chosen) < math.abs(bias) and chosen * bias >= 0
    local step = toward_zero and BIAS_FALL or BIAS_RISE
    if chosen > bias + step then
      bias = bias + step
    elseif chosen < bias - step then
      bias = bias - step
    else
      bias = chosen
    end
    sep.bias = bias

    -- ---------------------------------------------------------------- speed
    -- Along the way we are actually pointing, how far until we touch someone?
    local mx, my = hx, hy
    if speed < -0.005 then mx, my = -hx, -hy end
    local probe_speed = math.max(abs_speed, 0.05)
    local pvx, pvy = mx * probe_speed, my * probe_speed
    local run, who = stop_dist + COMFORT_BUFFER + 6, nil
    local hard_run, hard_who = INF, nil
    -- Look where we are about to go as well as where we are pointing. A vehicle swinging
    -- round at speed can have a clear view ahead until the tick its nose comes onto something,
    -- which is too late to brake for.
    if wlen > 0.05 then
      local aim = math.atan2(wy, wx) + bias * TWO_PI
      local ax, ay = math.cos(aim), math.sin(aim)
      if ax * mx + ay * my < 0.995 then
        local avx, avy = ax * probe_speed, ay * probe_speed
        for i = 1, #list do
          local n = list[i]
          if (n.x - pos.x) * ax + (n.y - pos.y) * ay > -0.5 then
            local buffer = n.yields and YIELDER_BUFFER or COMFORT_BUFFER
            local dist = time_to_hit(pos.x, pos.y, avx, avy, n, CONTACT_MARGIN) * probe_speed - buffer
            -- turning takes a moment, so this is a reason to slow down, not to stand still
            if dist < 0.6 then dist = 0.6 end
            if dist < run then run, who = dist, n end
          end
        end
      end
    end
    for i = 1, #list do
      local n = list[i]
      -- only what is ahead of us or alongside: the vehicle behind looks after its own nose
      if (n.x - pos.x) * mx + (n.y - pos.y) * my > -0.5 then
        -- a vehicle that gives way to us gets a smaller buffer, so of two vehicles closing on
        -- each other it is always the one that starts braking first and drops back
        local buffer = n.yields and YIELDER_BUFFER or COMFORT_BUFFER
        local dist = time_to_hit(pos.x, pos.y, pvx, pvy, n, CONTACT_MARGIN) * probe_speed - buffer
        if dist < run then run, who = dist, n end
        -- And if it stopped dead this tick (vehicles do, when they arrive)? We must still be
        -- able to pull up behind it, using the hard brake.
        if not n.parked and (n.vx ~= 0 or n.vy ~= 0) then
          local vx0, vy0 = n.vx, n.vy
          n.vx, n.vy = 0, 0
          local still = time_to_hit(pos.x, pos.y, pvx, pvy, n, CONTACT_MARGIN) * probe_speed - YIELDER_BUFFER
          n.vx, n.vy = vx0, vy0
          if still < hard_run then hard_run, hard_who = still, n end
        end
      end
    end
    if hard_who then
      local hard_cap = hard_run > 0 and math.sqrt(2 * ASSIST_MAX * hard_run) or 0
      local soft_cap = (who and run > 0) and math.sqrt(2 * decel * run) or (who and 0 or INF)
      if hard_cap < soft_cap then
        -- express it as a distance the normal braking model understands
        run, who = hard_cap * hard_cap / (2 * decel), hard_who
      end
    end
    local held_by = nil
    -- About to swing the nose a long way (a new swerve, or no heading is clear at all): do it
    -- slowly. The swing passes over headings nobody has checked.
    local reaim = math.abs(chosen - bias)
    local turn_cap = nil
    if no_way or terrain_ahead or reaim > 1 / 6 then
      turn_cap = 0.06
    elseif reaim > 1 / 12 or squeeze then
      turn_cap = 0.12             -- and thread a tight gap slowly too
    end
    if turn_cap and abs_speed > turn_cap + 0.01 then
      abs_speed = math.max(turn_cap, abs_speed - ASSIST_MAX)
      speed = speed >= 0 and abs_speed or -abs_speed
      vehicle.speed = speed
      moved_itself(my_id, tick, nil, speed)
    end
    if who then
      local cap = run > 0 and math.sqrt(2 * decel * run) or 0
      if cap < CREEP then
        cap = 0
        held_by = who
      end
      if turn_cap and turn_cap < cap then cap = turn_cap end
      sep.cap = cap
      -- The engine's own brakes are weak (a tank needs ~16 tiles from full speed). If that is
      -- not enough to stop short, add braking rather than ram.
      if abs_speed > cap + 0.01 then
        local room = (who == hard_who and hard_run < run) and hard_run or run
        local need = abs_speed * abs_speed / (2 * math.max(room + 0.2, 0.05))
        if need > decel then
          -- All of it ourselves: the engine's braking is not reliably applied the same tick.
          local slower = math.max(0, abs_speed - math.min(ASSIST_MAX, need))
          -- If contact is only a tick or two away even so, stop dead. The collision would
          -- stop us just as dead, and damage the other vehicle as well.
          local buffer = who.yields and YIELDER_BUFFER or COMFORT_BUFFER
          if room + buffer <= abs_speed * 2 then slower = 0 end
          vehicle.speed = speed >= 0 and slower or -slower
          moved_itself(my_id, tick, nil, speed >= 0 and slower or -slower)
        end
      elseif cap == 0 and abs_speed > 0 then
        -- Told to stop and nearly stopped: stop. Near its goal the mod only brakes gently,
        -- and a vehicle left to roll at a crawl ends up nose to tail with the one in front.
        vehicle.speed = 0
        moved_itself(my_id, tick, nil, 0)
      end
    elseif turn_cap then
      sep.cap = turn_cap
    end

    -- ---------------------------------------------------------------- waiting
    if held_by then
      if sep.hold_by ~= held_by.id or not sep.hold_since then
        sep.hold_by = held_by.id
        sep.hold_since = tick
      end
      local waited = tick - sep.hold_since

      -- Wedged: something is right in front of us, and we are so close to a vehicle that
      -- steering cannot turn the hull either. Nothing this module does while driving gets
      -- a vehicle into that position, but a jam left by the original mod does, and so can
      -- a player. The way out is the way a driver would take: straight back, if there is
      -- room behind. The mod's own override drives the reverse for a moment; after it we
      -- have room to turn.
      if waited >= REVERSE_AFTER and sep.turn_blocked and tick - sep.turn_blocked <= 2
         and (not sep.reverse_tick or tick - sep.reverse_tick >= REVERSE_AGAIN)
         and not (state.aura_override_ticks and state.aura_override_ticks > 0) then
        local bvx, bvy = -hx * 0.05, -hy * 0.05
        local room = REVERSE_ROOM + 1
        for i = 1, #list do
          local n = list[i]
          local d = time_to_hit(pos.x, pos.y, bvx, bvy, n, CONTACT_MARGIN) * 0.05
          if d < room then room = d end
        end
        if room >= REVERSE_ROOM
           and world_clear(vehicle, state, {x = pos.x - hx * (my_r + 1), y = pos.y - hy * (my_r + 1)}, my_r) then
          sep.reverse_tick = tick
          sep.hold_since, sep.hold_by = nil, nil
          state.aura_override_ticks = REVERSE_TICKS
          state.riding_state = {
            acceleration = defines.riding.acceleration.reversing,
            direction = defines.riding.direction.straight,
          }
          if DEBUG then log(string.format("[sep] t=%d id=%d wedged, backing out", tick, my_id)) end
          return "reversing"
        end
      end

      -- A parked vehicle is on our goal, or between us and a goal that is right here: this is
      -- as close as it gets, so park.
      local goal = (state.drive_mode == "convoy" and state.convoy_slot) or state.goal
      -- (a vehicle following a player or another vehicle has no goal of its own to park at)
      local is_last_order = not state.is_patrol and not is_escort(state)
        and not (state.order_queue and #state.order_queue > 0)
        and not (state.pending_extensions and #state.pending_extensions > 0) and not state.is_rescue_routing
      local near_goal = false
      if goal and is_last_order then
        local gx, gy = goal.x - pos.x, goal.y - pos.y
        local settle_radius = 2 * held_by.reach + 1
        near_goal = gx * gx + gy * gy <= settle_radius * settle_radius
      end

      if near_goal then
        -- This close to where we were going, shuffling for the last couple of tiles is worse
        -- than stopping a little short. Park at once behind a parked vehicle we cannot get
        -- round; behind anything else, give it a while to clear first.
        if (held_by.parked and waited >= SETTLE_TICKS and (covers(held_by, goal.x, goal.y, MARGIN) or not sep.pick))
           or waited >= SETTLE_ANYWAY_TICKS then
          settle(state, vehicle)
          return "parked"
        end
      else
        -- Held, yet steering sees nothing to go round: we are close alongside whatever it is,
        -- near enough that braking will not let us past but not so near that steering minds.
        -- Stop tolerating it: take a heading that does not close on it.
        if not sep.pick and waited >= STRICT_TICKS then
          sep.strict_id = held_by.id
          sep.strict_until = tick + 120
        end
        -- A driven vehicle has been in our way too long, whoever should have given way:
        -- treat it as an obstacle and go round.
        if held_by.driven and not held_by.same_convoy
           and (waited >= IMPATIENT_TICKS or (not sep.pick and waited >= STRICT_TICKS)) then
          sep.impatient = sep.impatient or {}
          sep.impatient[held_by.id] = tick + 600
        end
      end
    else
      sep.hold_since, sep.hold_by = nil, nil
    end

    -- ---------------------------------------------------------------- watchdog
    -- Swerving or waiting is fine as long as it gets us somewhere. If we have been at it for
    -- a while and are no nearer the goal, the route itself is the problem (vehicles have
    -- parked across it since it was planned): ask the mod's pathfinder for a new one, which
    -- plans round vehicles. If that has not helped twice over, stop here and say so.
    local goal = (state.drive_mode == "convoy" and state.convoy_slot) or state.goal
    if goal and (sep.swerve or held_by) and not state.is_rescue_routing and not is_escort(state) then
      if sep.wd_goal_x ~= goal.x or sep.wd_goal_y ~= goal.y then
        sep.wd_goal_x, sep.wd_goal_y = goal.x, goal.y
        sep.wd_tick, sep.wd_best, sep.wd_repaths = nil, nil, 0
      end
      local gx, gy = goal.x - pos.x, goal.y - pos.y
      local to_goal = math.sqrt(gx * gx + gy * gy)
      if not sep.wd_tick or to_goal < sep.wd_best - 1 then
        sep.wd_tick, sep.wd_best = tick, to_goal
      elseif tick - sep.wd_tick >= WATCHDOG_TICKS then
        sep.wd_tick, sep.wd_best = nil, nil
        sep.wd_repaths = (sep.wd_repaths or 0) + 1
        if DEBUG then log(string.format("[sep] WATCHDOG t=%d id=%d at (%.1f,%.1f) to_goal=%.1f repaths=%d", tick, my_id, pos.x, pos.y, to_goal, sep.wd_repaths)) end
        sep.swerve, sep.pick, sep.want, sep.want_since, sep.clear_since = nil, nil, nil, nil, nil
        sep.hold_since, sep.hold_by, sep.strict_id, sep.bias = nil, nil, nil, 0
        if sep.wd_repaths <= 2 and not state.is_patrol and state.drive_mode ~= "convoy" then
          if driving.master_hold_vehicle_stop then driving.master_hold_vehicle_stop(state, vehicle, true) end
          state.path = nil
          state.skip_direct_path = true
          state.repath_after_tick = tick + 5
          sep.repath_tick, sep.repath_x, sep.repath_y = tick, pos.x, pos.y
          return "repath"
        elseif not state.is_patrol and state.drive_mode ~= "convoy" then
          settle(state, vehicle)
          if AD_vehicle and AD_vehicle.notify then
            AD_vehicle.notify(state, {"AUTODRIVE-messages.no-space"})
          end
          return "parked"
        end
      end
    else
      sep.wd_tick, sep.wd_best = nil, nil
    end

    return nil
  end

  -- Would moving this vehicle to `target` (without turning it) put its hull into another
  -- vehicle's, or deeper into one it already overlaps? For the mod's own rescue and nudge
  -- teleports. Only vehicles are checked: those teleports exist to get a vehicle off
  -- scenery it is touching, so being next to scenery must not veto them.
  Sep.shift_into_vehicle = function(vehicle, target)
    local my_d = dims_of(vehicle)
    local found = vehicle.surface.find_entities_filtered{position = target, radius = my_d.r + 4, type = "car"}
    local my_id = vehicle.unit_number
    local now, after
    for i = 1, #found do
      local e = found[i]
      if e.valid and e.unit_number ~= my_id and not is_flying_or_spider(e) then
        after = after or hull(target, my_d, vehicle.orientation, 0.05)
        local theirs = hull(e.position, dims_of(e), e.orientation, 0.05)
        local hit_after, depth_after = Geometry.check_obb_intersection(after, theirs)
        if hit_after then
          now = now or hull(vehicle.position, my_d, vehicle.orientation, 0.05)
          local hit_now, depth_now = Geometry.check_obb_intersection(now, theirs)
          if not hit_now or depth_after > depth_now then return true end
        end
      end
    end
    return false
  end

  -- The watchdog asked for a new route. If the vehicle is still sitting where it asked some
  -- seconds later, no usable route came: the pathfinder found nothing, or keeps handing back
  -- a route that ends at once, which the mod would otherwise retry for ever. End the order
  -- here, the way the mod ends one it cannot route.
  Sep.check_route_limbo = function(state, vehicle)
    local sep = state.sep
    if not (sep and sep.repath_tick) then return false end
    local pos = vehicle.position
    local dx, dy = pos.x - (sep.repath_x or pos.x), pos.y - (sep.repath_y or pos.y)
    if dx * dx + dy * dy > 4 then
      sep.repath_tick = nil          -- it got going again
      return false
    end
    local waited = game.tick - sep.repath_tick
    -- the mod may already have dropped the goal itself, without marking the order finished
    local abandoned = waited > 60 and not state.goal and not state.path and not state.path_request
      and not state.is_awaiting_engine_path and not state.repath_after_tick
    if waited < ROUTE_LIMBO_TICKS and not abandoned then return false end
    if DEBUG then log("[sep] no usable route came, ending the order of " .. tostring(state.id)) end
    sep.repath_tick = nil
    state.goal = nil
    state.last_target_goal = nil
    state.path = nil
    state.repath_after_tick = nil
    state.path_request = nil
    state.is_awaiting_engine_path = nil
    state.arrived = true
    if AD_path and AD_path.remove_path_rendering then AD_path.remove_path_rendering(state) end
    if AD_vehicle and AD_vehicle.brake then AD_vehicle.brake(state, {allow_other_direction = true}) end
    if AD_vehicle and AD_vehicle.notify then AD_vehicle.notify(state, {"AUTODRIVE-messages.no-space"}) end
    return true
  end

  -- True while the vehicle is standing still on purpose because of traffic. Stuck detection
  -- must not count that as being stuck (until it has gone on far too long).
  Sep.is_waiting = function(state)
    local sep = state and state.sep
    if not (sep and sep.hold_since and sep.tick) then return false end
    local tick = game.tick
    if tick - sep.tick > 2 then return false end
    -- A follower held up behind the others round its leader is where it should be, however
    -- long it lasts: it sets off again when the leader moves.
    if is_escort(state) then return true end
    return (tick - sep.hold_since) < GIVE_UP_TICKS
  end

  -- Steering has just turned this vehicle: let the vehicles ticked after it this tick see
  -- its new heading rather than the one it started the tick with.
  Sep.turned = function(state, orientation)
    local sep = state.sep
    if sep and sep.id then moved_itself(sep.id, game.tick, orientation, nil) end
  end

  -- Would turning to `orientation` push this vehicle's hull into a neighbour's? The game does
  -- not check orientation writes, so we have to.
  Sep.can_turn_to = function(state, vehicle, orientation)
    local sep = state.sep
    local tick = game.tick
    if not (sep and sep.near and sep.near_ids and sep.id and sep.tick == tick) then return true end
    local me = snapshot(vehicle, sep.id, tick)
    if not me then return true end
    -- only the neighbours observe() found within a hull's turn of us this tick
    local close = turn_watch_tick[sep.id] == tick and turn_watch[sep.id] or nil
    if not close then return true end
    local pos, my_d = me, me
    local now, after
    for i = 1, #close do
      local rec = close[i]
      if rec then
        local dx, dy = rec.x - pos.x, rec.y - pos.y
        local reach = my_d.r + rec.r + 0.15
        if dx * dx + dy * dy < reach * reach then
          now = now or hull(pos, my_d, me.o, 0.05)
          after = after or hull(pos, my_d, orientation, 0.05)
          local theirs = hull(rec, rec, rec.o, 0.05)
          local hit_after, depth_after = Geometry.check_obb_intersection(after, theirs)
          if hit_after then
            local hit_now, depth_now = Geometry.check_obb_intersection(now, theirs)
            if not hit_now or depth_after > depth_now then
              sep.turn_blocked = tick        -- see the backing-out rule in update()
              return false
            end
          end
        end
      end
    end
    return true
  end
end
