-- Separation scenarios. Spawns tanks on a lab surface, gives them move orders through the
-- mod's own remote interface, and measures what the hulls do every tick.
--
--   --test-arg <case>     one of the names in `cases` below
--
-- Output (script-output/): sep_<case>.txt with key = value metrics, trace_<case>.csv.

local geom = require("__sep-harness__/scenarios/sep/geom")

-- --test-arg is <case>, <case>:time or <case>:idle. The last two measure nothing about the
-- hulls: they time a fixed window of ticks instead (idle: vehicles spawned, no orders given).
-- (HARNESS_ARG: set by a wrapper scenario for runs that cannot take --test-arg, see midorder.
-- A real --test-arg wins, so that a save made by such a run can be loaded for another purpose.)
local CASE, MODE = (script.test_arg or rawget(_G, "HARNESS_ARG") or "funnel"):match("^([^:]+):?(.*)$")
local TIMING = MODE == "time" or MODE == "idle"
local ORDER_TICK = 60
local HARD_LIMIT = 5400        -- ticks after the order before giving up (90 s)
local DEADLOCK_STILL = 600     -- everyone motionless this long = deadlock
local DONE_STILL = 60

local CONTACT_GAP = 0.05       -- hulls touching
local CROWD_GAP = 0.6          -- sprites visibly on top of each other
local SLOT_RADIUS = 2.0        -- "reached its slot"

local S = {tanks = {}, m = {}}

-- ---------------------------------------------------------------- cases
-- Each case returns {tanks = {{x, y, orientation, target = {x, y}?}, ...}, rocks = {...}?,
-- one_call = {x, y}?}. Orientation 0 = north, 0.25 = east.
local cases = {}

-- The video's third order: five tanks sent to slots around a huge rock from one side.
cases.funnel = function()
  local slots = {{-3, -5.5}, {3.5, -5.5}, {7.5, 0}, {-7, 0.5}, {-4, 6}}
  local starts = {{20, 13}, {25, 15}, {21, 18}, {26, 20}, {22, 23}}
  local tanks = {}
  local taken = {}
  for _, s in ipairs(starts) do          -- greedy nearest free slot, to be fair to the mod
    local best, best_d
    for i, slot in ipairs(slots) do
      if not taken[i] then
        local d = (slot[1] - s[1]) ^ 2 + (slot[2] - s[2]) ^ 2
        if not best_d or d < best_d then best, best_d = i, d end
      end
    end
    taken[best] = true
    tanks[#tanks + 1] = {s[1], s[2], 0.875, target = slots[best]}
  end
  return {
    tanks = tanks,
    rocks = {{"huge-rock", 0, 0}, {"big-rock", -3, 2}, {"big-rock", -1.5, 3.5}, {"big-rock", 1, 4}},
  }
end

-- Five tanks, one destination, one give_order call (the API's own multi-vehicle form).
cases.same_point = function()
  local tanks = {}
  for _, y in ipairs({-8, -4, 0, 4, 8}) do
    tanks[#tanks + 1] = {-25, y, 0.25}
  end
  return {tanks = tanks, one_call = {10, 0}}
end

-- Two groups of three swap sides through each other in the same lanes.
cases.head_on = function()
  local tanks = {}
  for _, y in ipairs({-5, 0, 5}) do
    tanks[#tanks + 1] = {-22, y, 0.25, target = {22, y}}
    tanks[#tanks + 1] = {22, y, 0.75, target = {-22, y}}
  end
  return {tanks = tanks}
end

-- A parked tank sits on the straight line two others must drive.
cases.parked = function()
  return {tanks = {
    {0, 0, 0},
    {-22, 0, 0.25, target = {22, 0}},
    {-28, 0.5, 0.25, target = {28, 0.5}},
  }}
end

-- Two groups cross at right angles at the same moment.
cases.crossing = function()
  local tanks = {}
  for _, c in ipairs({-4.5, 0, 4.5}) do
    tanks[#tanks + 1] = {c, -22, 0.5, target = {c, 22}}
    tanks[#tanks + 1] = {-22, c, 0.25, target = {22, c}}
  end
  return {tanks = tanks}
end

-- Five tanks on a ring each drive to the point opposite: every path crosses the centre.
cases.circle = function()
  local tanks, n, r = {}, 5, 14
  for i = 0, n - 1 do
    local a = i / n * 2 * math.pi
    local x, y = r * math.cos(a), r * math.sin(a)
    tanks[#tanks + 1] = {x, y, (i / n + 0.75) % 1, target = {-x, -y}}
  end
  return {tanks = tanks}
end

-- Regroup at close quarters: five parked tanks 5 tiles apart re-form as a column beside them.
-- Short moves, a lot of turning next to each other. The end of the video in miniature.
cases.regroup = function()
  local from = {{-5, -3}, {0, -3}, {5, -3}, {-2.5, 2}, {2.5, 2}}
  local to = {{9, 8}, {9, -8}, {9, 0}, {9, 4}, {9, -4}}
  local tanks = {}
  for i = 1, 5 do
    tanks[#tanks + 1] = {from[i][1], from[i][2], 0, target = to[i]}
  end
  return {tanks = tanks}
end

-- Twelve tanks in three rows drive to a block of slots turned through a right angle, so
-- every path crosses several others.
cases.big = function()
  local tanks = {}
  for row = 0, 2 do
    for col = 0, 3 do
      tanks[#tanks + 1] = {-30 + row * 7, -10.5 + col * 7, 0.25,
        target = {14 + col * 7, -7 + row * 7}}
    end
  end
  return {tanks = tanks}
end

-- The crossing case with cars: smaller, quicker, and they are damaged by impacts.
cases.cars = function()
  local def = cases.crossing()
  def.vehicle = "car"
  return def
end

-- Scenery. A walled corridor: two pairs of tanks meet head on in it, with a fifth parked
-- against one wall. Any swerve has a wall next to it. (Narrower than this and the mod's
-- own pathfinder, which wants two tiles clear of every obstacle, finds no way through.)
cases.corridor = function()
  return {
    tanks = {
      {4, -6, 0.25},
      {-20, 0, 0.25, target = {20, 0}},
      {20, 0.5, 0.75, target = {-20, 0.5}},
      {-27, 1, 0.25, target = {27, 1}},
      {27, -0.5, 0.75, target = {-27, -0.5}},
    },
    walls = {{-34, -8.5, 34, -8.5}, {-34, 8.5, 34, 8.5}},
  }
end

-- A parked tank on the path with huge rocks either side of it: going round means going
-- round the rocks as well, not between.
cases.rocks = function()
  return {
    tanks = {
      {0, 0, 0},
      {-22, 0, 0.25, target = {22, 0}},
      {-28, 0.5, 0.25, target = {28, 0.5}},
    },
    rocks = {{"huge-rock", 0, -5}, {"huge-rock", 0, 5}, {"huge-rock", 1, -9}, {"huge-rock", -1, 9},
             {"big-rock", 3, -3.5}, {"big-rock", -3, 3.5}},
  }
end

-- Park hard up against a huge rock and a wall, then drive away again: the mod's own nudge
-- and rescue for a vehicle touching scenery must still work.
cases.hug = function()
  return {
    tanks = {
      {-18, 0, 0.25, target = {-3.2, 0}, target2 = {-18, 6}},
      {-18, 12, 0.25, target = {4, 9.2}, target2 = {-18, 14}},
    },
    rocks = {{"huge-rock", 0, 0}},
    walls = {{-4, 11.5, 12, 11.5}},
    second_at = 480,
  }
end

-- Three tanks follow the player, who then moves: followers must set off again, not stay
-- parked where they first stopped. Distances are to the player's two positions.
cases.follow = function()
  return {
    tanks = {
      {-20, -5, 0.25, target = {0, 0}, target2 = {30, 10}},
      {-20, 0, 0.25, target = {0, 0}, target2 = {30, 10}},
      {-20, 5, 0.25, target = {0, 0}, target2 = {30, 10}},
    },
    follow_player = true,
    second_at = 600,
  }
end

-- Timing. A block of tanks all driving the same way, seven tiles apart: plenty of
-- neighbours to watch and nothing to avoid, so this is what separation costs when it has
-- nothing to do. The window ends while they are all still driving.
local function lanes(rows, cols)
  local tanks = {}
  for row = 0, rows - 1 do
    for col = 0, cols - 1 do
      local y = -(cols - 1) * 3.5 + col * 7
      tanks[#tanks + 1] = {-60 - row * 7, y, 0.25, target = {60 - row * 7, y}}
    end
  end
  return {tanks = tanks, window = 420}
end
cases.lanes30 = function() return lanes(3, 10) end
cases.lanes60 = function() return lanes(6, 10) end

-- Thirty tanks, two blocks of fifteen swapping sides through each other. For timing.
cases.thirty = function()
  local tanks = {}
  for row = 0, 2 do
    for col = 0, 4 do
      local y = -14 + col * 7
      tanks[#tanks + 1] = {-40 - row * 7, y, 0.25, target = {40 + row * 7, y}}
      tanks[#tanks + 1] = {40 + row * 7, y + 3.5, 0.75, target = {-40 - row * 7, y + 3.5}}
    end
  end
  return {tanks = tanks}
end

-- Five tanks sent as a convoy: the mod's own column mode, which keeps its own spacing.
cases.convoy = function()
  local tanks = {}
  for _, y in ipairs({-8, -4, 0, 4, 8}) do
    tanks[#tanks + 1] = {-40, y, 0.25}
  end
  return {tanks = tanks, one_call = {40, 0}, convoy = true}
end

-- ---------------------------------------------------------------- helpers
local function iface()
  for _, name in ipairs({"rts_control", "vehicle-_-rts-control", "autodrive"}) do
    if remote.interfaces[name] and remote.interfaces[name].give_order then return name end
  end
end

local function mod_status(unit_number)
  local ok, st = pcall(remote.call, S.iface, "get_order_status", unit_number)
  if ok and st then return st end
end

local function bump(key, by) S.m[key] = (S.m[key] or 0) + (by or 1) end

local function setup()
  local def = cases[CASE]
  if not def then error("unknown case " .. tostring(CASE)) end
  def = def()
  S.def = def
  S.iface = iface()
  if not S.iface then error("no rts-control remote interface with give_order") end

  local surface = game.create_surface("lab")
  surface.generate_with_lab_tiles = true
  surface.always_day = true
  surface.request_to_generate_chunks({0, 0}, 6)
  surface.force_generate_chunk_requests()
  S.surface = surface

  for _, r in ipairs(def.rocks or {}) do
    surface.create_entity{name = r[1], position = {r[2], r[3]}}
  end
  for _, w in ipairs(def.walls or {}) do            -- {x1, y1, x2, y2}: a straight run of wall
    local steps = math.max(math.abs(w[3] - w[1]), math.abs(w[4] - w[2]))
    for s = 0, steps do
      local f = steps == 0 and 0 or s / steps
      surface.create_entity{name = "stone-wall", force = "player",
        position = {w[1] + (w[3] - w[1]) * f, w[2] + (w[4] - w[2]) * f}}
    end
  end

  local kind = def.vehicle or "tank"
  local cb = prototypes.entity[kind].collision_box
  S.hw = (cb.right_bottom.x - cb.left_top.x) / 2
  S.hl = (cb.right_bottom.y - cb.left_top.y) / 2

  local player = game.players[1]
  for i, t in ipairs(def.tanks) do
    local e = surface.create_entity{name = kind, position = {t[1], t[2]}, force = "player"}
    e.orientation = t[3] or 0
    e.get_inventory(defines.inventory.fuel).insert{name = "rocket-fuel", count = 20}
    if player then e.last_user = player end
    local target = t.target or def.one_call
    S.tanks[i] = {
      entity = e, id = e.unit_number, index = i,
      target = target and {x = target[1], y = target[2]} or nil,
      still = 0, travel = 0,
    }
  end
end

local function give_orders()
  local def = S.def
  if def.follow_player then
    local player = game.players[1]
    if not player then log("[sep] no player to follow") bump("order_failures") return end
    player.teleport({0, 0}, S.surface)
    local list = {}
    for _, t in ipairs(S.tanks) do list[#list + 1] = t.entity end
    local ok, err = remote.call(S.iface, "give_order", {vehicles = list, action = "follow", target = player})
    if not ok then log("[sep] follow order failed: " .. tostring(err)) bump("order_failures") end
    log("[sep] player character=" .. tostring(player.character ~= nil) .. " pos=" .. serpent.line(player.position))
    return
  end
  if def.one_call then
    local list = {}
    for _, t in ipairs(S.tanks) do list[#list + 1] = t.entity end
    local ok, err = remote.call(S.iface, "give_order",
      {vehicles = list, action = "move", target = {x = def.one_call[1], y = def.one_call[2]},
       convoy = def.convoy or nil})
    if not ok then log("[sep] give_order failed: " .. tostring(err)) bump("order_failures") end
  else
    for _, t in ipairs(S.tanks) do
      if t.target then
        local ok, err = remote.call(S.iface, "give_order",
          {vehicles = {t.entity}, action = "move", target = {x = t.target.x, y = t.target.y}})
        if not ok then log("[sep] give_order failed: " .. tostring(err)) bump("order_failures") end
      end
    end
  end
end

local trace = {"tick,index,x,y,orientation,speed,driving,dist_to_target"}
local events = {"tick,index,kind,detail"}

local function measure(tick)
  local m = S.m
  local hulls = {}
  local all_done, all_still = true, true

  for i, t in ipairs(S.tanks) do
    local e = t.entity
    if not e.valid then
      bump("destroyed")
      t.dead = true
    end
  end

  for i, t in ipairs(S.tanks) do
    if not t.dead then
      local e = t.entity
      local p, o, v = e.position, e.orientation, e.speed
      hulls[i] = geom.hull(p, o, S.hw, S.hl)
      if t.prev then
        local dx, dy = p.x - t.prev.x, p.y - t.prev.y
        local step = math.sqrt(dx * dx + dy * dy)
        t.travel = t.travel + step
        if step > (m.max_step or 0) then m.max_step = step end

        -- A car cannot move farther in one tick than its speed. If it did, a script moved it.
        -- (Heading can't be used for this: the mod rewrites orientation every tick, so the
        -- heading a move was made on is not observable from here. Positions are 1/256 tile.)
        local fastest = math.max(math.abs(v), math.abs(t.prev.v))
        if step > fastest + 0.01 then
          bump("teleport_ticks")
          bump("teleport_distance", step)
          if #events < 400 then
            events[#events + 1] = string.format("%d,%d,teleport,step=%.4f v=%.4f v_prev=%.4f",
              tick, i, step, v, t.prev.v)
          end
        end

        if math.abs(v - t.prev.v) > 0.02 then bump("speed_jerks") end

        local dv = v
        if math.abs(dv) > 0.005 then
          local sign = dv > 0 and 1 or -1
          if t.gear and t.gear ~= sign then bump("gear_flips") end
          t.gear = sign
        end

        local turn = (o - t.prev.o + 0.5) % 1 - 0.5
        if math.abs(turn) > 0.002 then
          local sign = turn > 0 and 1 or -1
          if t.turn_sign and t.turn_sign ~= sign and (tick - (t.turn_tick or 0)) <= 30 then
            bump("steer_flips")
            -- a reversal within a few ticks of the last turn is twitch, not a manoeuvre
            if (tick - (t.turn_tick or 0)) <= 4 then bump("steer_twitches") end
          end
          t.turn_sign, t.turn_tick = sign, tick
        end

        if step < 0.002 and math.abs(turn) < 0.0005 then t.still = t.still + 1 else t.still = 0 end
      end
      t.prev = {x = p.x, y = p.y, o = o, v = v}

      if t.target then
        local st = mod_status(t.id)
        t.driving = st and (st.is_driving or (st.action ~= "idle" and not st.arrived)) or false
        t.dist = math.sqrt((p.x - t.target.x) ^ 2 + (p.y - t.target.y) ^ 2)
        if t.driving then
          all_done = false
          t.done_tick = nil
        elseif not t.done_tick then
          t.done_tick = tick
        end
        if t.still < DONE_STILL then all_done = false end
        if t.still < DEADLOCK_STILL then all_still = false end
      end
      trace[#trace + 1] = string.format("%d,%d,%.3f,%.3f,%.4f,%.4f,%s,%.2f",
        tick, i, p.x, p.y, o, v, tostring(t.driving or false), t.dist or -1)
    end
  end

  local n = #S.tanks
  for i = 1, n - 1 do
    for j = i + 1, n do
      if hulls[i] and hulls[j] then
        local gap = geom.gap(hulls[i], hulls[j])
        if not m.min_gap or gap < m.min_gap then
          m.min_gap = gap
          local a, b = S.tanks[i].entity, S.tanks[j].entity
          S.closest = string.format("tick %d pair %d-%d gap %.3f centre %.2f | %d at (%.2f %.2f) o=%.3f v=%.3f driving=%s | %d at (%.2f %.2f) o=%.3f v=%.3f driving=%s",
            tick, i, j, gap, math.sqrt((a.position.x - b.position.x) ^ 2 + (a.position.y - b.position.y) ^ 2),
            i, a.position.x, a.position.y, a.orientation, a.speed, tostring(S.tanks[i].driving),
            j, b.position.x, b.position.y, b.orientation, b.speed, tostring(S.tanks[j].driving))
        end
        if gap < 0 then bump("overlap_pair_ticks") end
        if gap < CONTACT_GAP then
          bump("contact_pair_ticks")
          local key = i .. "-" .. j
          S.contact_seen = S.contact_seen or {}
          if not S.contact_seen[key] or tick - S.contact_seen[key] > 60 then
            local a, b = S.tanks[i].entity, S.tanks[j].entity
            events[#events + 1] = string.format("%d,%d,contact,with=%d gap=%.3f a=(%.2f %.2f o%.3f v%.3f) b=(%.2f %.2f o%.3f v%.3f) centre=%.2f",
              tick, i, j, gap, a.position.x, a.position.y, a.orientation, a.speed, b.position.x, b.position.y, b.orientation, b.speed,
              math.sqrt((a.position.x - b.position.x) ^ 2 + (a.position.y - b.position.y) ^ 2))
          end
          S.contact_seen[key] = tick
        end
        if gap < CROWD_GAP then bump("crowd_pair_ticks") end
      end
    end
  end
  return all_done, all_still
end

local function finish(tick, reason)
  local m = S.m
  local lines = {}
  local function put(k, v) lines[#lines + 1] = k .. " = " .. tostring(v) end
  local function num(k, fmt) put(k, string.format(fmt or "%d", m[k] or 0)) end

  local reached, stalled, last_done, far = 0, 0, 0, 0
  local dists = {}
  for _, t in ipairs(S.tanks) do
    if t.target and not t.dead then
      dists[#dists + 1] = string.format("%.1f", t.dist or -1)
      if (t.dist or 99) <= SLOT_RADIUS then reached = reached + 1 else far = far + 1 end
      if t.driving then stalled = stalled + 1 end
      if t.done_tick and t.done_tick > last_done then last_done = t.done_tick end
    end
  end
  -- final hull state
  local final_overlaps, final_min = 0, math.huge
  for i = 1, #S.tanks - 1 do
    for j = i + 1, #S.tanks do
      local a, b = S.tanks[i], S.tanks[j]
      if not a.dead and not b.dead then
        local gap = geom.gap(geom.hull(a.entity.position, a.entity.orientation, S.hw, S.hl),
                             geom.hull(b.entity.position, b.entity.orientation, S.hw, S.hl))
        if gap < 0 then final_overlaps = final_overlaps + 1 end
        if gap < final_min then final_min = gap end
      end
    end
  end

  put("case", CASE)
  put("ended", reason)
  put("ticks_after_order", tick - ORDER_TICK)
  put("seconds_until_all_done", reason == "all_done" and string.format("%.1f", (last_done - ORDER_TICK) / 60) or "never")
  put("reached_slot", reached .. "/" .. (reached + far))
  put("still_driving_at_end", stalled)
  put("final_distances", table.concat(dists, " "))
  put("min_hull_gap", string.format("%.3f", m.min_gap or -99))
  put("closest", S.closest or "-")
  put("final_min_hull_gap", string.format("%.3f", final_min))
  put("final_overlapping_pairs", final_overlaps)
  num("overlap_pair_ticks")
  num("contact_pair_ticks")
  num("crowd_pair_ticks")
  num("teleport_ticks")
  num("teleport_distance", "%.2f")
  put("max_single_tick_step", string.format("%.3f", m.max_step or 0))
  num("speed_jerks")
  num("gear_flips")
  num("steer_flips")
  num("steer_twitches")
  num("impact_hits")
  num("impact_damage", "%.0f")
  num("destroyed")
  num("scenery_hits")
  num("scenery_damage", "%.0f")
  num("scenery_destroyed")
  num("order_failures")
  if S.m.vehicles_found then num("vehicles_found") num("drivers_found") end

  helpers.write_file("sep_" .. CASE .. ".txt", table.concat(lines, "\n") .. "\n", false)
  helpers.write_file("trace_" .. CASE .. ".csv", table.concat(trace, "\n") .. "\n", false)
  helpers.write_file("events_" .. CASE .. ".csv", table.concat(events, "\n") .. "\n", false)
  script.finish_test(true)
end

script.on_event(defines.events.on_entity_damaged, function(event)
  local e = event.entity
  if not (e and e.valid and event.damage_type and event.damage_type.name == "impact") then return end
  if e.type == "car" then
    bump("impact_hits")
    bump("impact_damage", event.final_damage_amount or 0)
  else
    -- a vehicle drove into scenery: a rock, a wall, a building
    bump("scenery_hits")
    bump("scenery_damage", event.final_damage_amount or 0)
  end
end)

script.on_event(defines.events.on_entity_died, function(event)
  local e = event.entity
  if e and e.valid and e.type ~= "car" then bump("scenery_destroyed") end
end)

script.on_event(defines.events.on_tick, function(event)
  local tick = event.tick
  if TIMING then
    -- Wall-clock time for a fixed window after the order, everything included: the game,
    -- the mod, its companions. The harness itself does nothing in the window.
    if tick == 2 then
      setup()
    elseif tick == ORDER_TICK then
      if MODE == "time" then give_orders() end
      S.profiler = helpers.create_profiler()
    elseif S.def and tick == ORDER_TICK + (S.def.window or 600) then
      S.profiler.stop()
      local moving = 0
      for _, t in ipairs(S.tanks) do
        if t.entity.valid and math.abs(t.entity.speed) > 0.01 then moving = moving + 1 end
      end
      helpers.write_file("perf_" .. CASE .. "_" .. MODE .. ".txt",
        {"", "ticks = ", tostring(S.def.window or 600), "\nvehicles = ", tostring(#S.tanks),
         "\nstill_moving_at_end = ", tostring(moving), "\ntotal = ", S.profiler, "\n"}, false)
      script.finish_test(true)
    end
    return
  end
  -- <case>:save   run the case, autosave while every vehicle is in the middle of its order, stop.
  -- <any>:resume  for a save made that way and loaded under another build of the mod: whatever
  --               state the vehicles were left in, send them all somewhere new and measure as usual.
  if MODE == "save" and S.def and tick == ORDER_TICK + 150 then
    game.server_save("midorder")      -- only a server saves on request; see harness/midorder.py
  elseif MODE == "save" and S.def and tick == ORDER_TICK + 200 then
    script.finish_test(true)
    return
  end
  if MODE == "resume" then
    if not S.resumed then
      S.resumed = tick
      S.iface = iface()
      S.surface = game.surfaces["lab"]
      local cb = prototypes.entity["tank"].collision_box
      S.hw = (cb.right_bottom.x - cb.left_top.x) / 2
      S.hl = (cb.right_bottom.y - cb.left_top.y) / 2
      S.def = {tanks = {}}
      local found = S.surface.find_entities_filtered{type = "car"}
      table.sort(found, function(a, b) return a.unit_number < b.unit_number end)
      for i, e in ipairs(found) do
        S.tanks[i] = {entity = e, id = e.unit_number, index = i,
          target = {x = -21 + 7 * i, y = 24}, still = 0, travel = 0}
      end
      S.m.vehicles_found = #found
      S.m.drivers_found = 0
      for _, t in ipairs(S.tanks) do
        if t.entity.get_driver() then S.m.drivers_found = S.m.drivers_found + 1 end
      end
      return
    elseif tick == S.resumed + 30 then
      for _, t in ipairs(S.tanks) do
        local ok, err = remote.call(S.iface, "give_order", {vehicles = {t.entity}, action = "move", target = t.target})
        if not ok then log("[sep] resume order failed: " .. tostring(err)) bump("order_failures") end
      end
      S.order_tick = tick
      return
    elseif not S.order_tick then
      return
    end
    local all_done, all_still = measure(tick)
    if tick > S.order_tick + 120 then
      if all_done then
        finish(tick, "all_done")
      elseif all_still then
        finish(tick, "deadlock")
      elseif tick >= S.order_tick + HARD_LIMIT then
        finish(tick, "timeout")
      end
    end
    return
  end
  if tick == 2 then
    setup()
  elseif tick == ORDER_TICK then
    give_orders()
  elseif S.def and S.def.second_at and tick == ORDER_TICK + S.def.second_at then
    if S.def.follow_player then
      game.players[1].teleport({30, 10}, S.surface)
      for i, t in ipairs(S.tanks) do t.target = {x = 30, y = 10} t.done_tick = nil end
      S.second_given = tick
      return
    end
    -- a second order, for cases that need a vehicle to leave the place it was sent to
    for i, t in ipairs(S.tanks) do
      local again = S.def.tanks[i].target2
      if again and not t.dead then
        t.target = {x = again[1], y = again[2]}
        t.done_tick = nil
        remote.call(S.iface, "give_order", {vehicles = {t.entity}, action = "move", target = t.target})
      end
    end
    S.second_given = tick
  elseif tick > ORDER_TICK then
    local all_done, all_still = measure(tick)
    local waiting_for_second = S.def.second_at and not (S.second_given and tick > S.second_given + 120)
    if tick > ORDER_TICK + 120 and not waiting_for_second then
      if all_done then
        finish(tick, "all_done")
      elseif all_still then
        finish(tick, "deadlock")
      elseif tick >= ORDER_TICK + HARD_LIMIT then
        finish(tick, "timeout")
      end
    end
  end
end)
