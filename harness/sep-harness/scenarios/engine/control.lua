-- Engine facts: what does Factorio itself do when car hulls meet?
-- Run with base only. Answers, by measurement:
--   A. does teleport() refuse a destination that overlaps another car?
--   B. does writing .orientation refuse a rotation into another car?
--   C. can a car that overlaps another one still drive out?
--   D. what happens when a moving car drives into a parked one?
--   E. can a car in contact rotate, and reverse away?

local lines = {}
local function rec(key, value)
  local text = key .. " = " .. tostring(value)
  lines[#lines + 1] = text
  log("[engine] " .. text)
end

local function fmt_pos(p)
  return string.format("(%.3f, %.3f)", p.x, p.y)
end

local S = {}

local function spawn(surface, x, y, orientation)
  local tank = surface.create_entity{name = "tank", position = {x, y}, force = "player"}
  tank.orientation = orientation or 0
  return tank
end

local function setup()
  local surface = game.create_surface("lab")
  surface.generate_with_lab_tiles = true
  surface.always_day = true
  surface.request_to_generate_chunks({0, 0}, 6)
  surface.force_generate_chunk_requests()
  S.surface = surface

  local proto = prototypes.entity["tank"]
  local cb = proto.collision_box
  rec("tank.collision_box", string.format("x %.2f..%.2f  y %.2f..%.2f", cb.left_top.x, cb.right_bottom.x, cb.left_top.y, cb.right_bottom.y))

  -- A: teleport into overlap
  S.a1 = spawn(surface, 0, 0, 0)
  S.a2 = spawn(surface, 10, 0, 0)
  local ok = S.a2.teleport({0.5, 0})
  rec("A.teleport_into_overlap.returned", ok)
  rec("A.teleport_into_overlap.position", fmt_pos(S.a2.position))

  -- B: orientation write into overlap. Side by side, 0.2 apart; turning 90 degrees must overlap.
  S.b1 = spawn(surface, 20, 0, 0)
  S.b2 = spawn(surface, 22, 0, 0)
  S.b2.orientation = 0.25
  rec("B.orientation_into_overlap.result", S.b2.orientation)

  -- control for C: a free tank given the same speed
  S.c_free = spawn(surface, 30, 20, 0.25)

  -- D: moving tank into a parked one. Orientation 0 faces north (negative y).
  S.d_moving = spawn(surface, 40, 0, 0)
  S.d_parked = spawn(surface, 40, -8, 0.25)
  S.d_parked_start = S.d_parked.position
end

script.on_event(defines.events.on_tick, function(event)
  local t = event.tick
  if t == 1 then
    setup()
  elseif t == 5 then
    -- C: overlapped car tries to drive straight away from its partner (east).
    S.a2.orientation = 0.25
    S.a2_start = S.a2.position
    S.a2.speed = 0.2
    S.c_free_start = S.c_free.position
    S.c_free.speed = 0.2
    S.d_moving.speed = 0.3
  elseif t == 6 then
    rec("C.overlapped.moved_after_1_tick", string.format("%.4f", S.a2.position.x - S.a2_start.x))
    rec("C.free.moved_after_1_tick", string.format("%.4f", S.c_free.position.x - S.c_free_start.x))
    rec("C.overlapped.speed_after_1_tick", S.a2.speed)
  elseif t == 40 then
    rec("C.overlapped.moved_after_35_ticks", string.format("%.4f", S.a2.position.x - S.a2_start.x))
    rec("C.free.moved_after_35_ticks", string.format("%.4f", S.c_free.position.x - S.c_free_start.x))
  elseif t > 5 and t < 60 then
    -- D: one shove at tick 5, then watch. Log the tick the speed collapses.
    if not S.d_hit_tick and S.d_moving.valid and S.d_parked.valid then
      local v = S.d_moving.speed
      if S.d_prev_speed and S.d_prev_speed > 0.05 and v < S.d_prev_speed * 0.5 then
        S.d_hit_tick = t
        rec("D.impact.tick", t)
        rec("D.impact.speed_before", string.format("%.4f", S.d_prev_speed))
        rec("D.impact.speed_after", string.format("%.4f", v))
      end
      S.d_prev_speed = v
    end
  elseif t == 60 then
    if not (S.d_moving.valid and S.d_parked.valid) then
      rec("D.moving.valid", S.d_moving.valid)
      rec("D.parked.valid", S.d_parked.valid)
      helpers.write_file("engine.txt", table.concat(lines, "\n") .. "\n", false)
      script.finish_test(true)
      return
    end
    local gap = S.d_moving.position.y - S.d_parked.position.y
    rec("D.moving.final_pos", fmt_pos(S.d_moving.position))
    rec("D.center_distance_at_contact", string.format("%.3f", gap))
    rec("D.parked.displaced", string.format("%.4f", math.abs(S.d_parked.position.y - S.d_parked_start.y) + math.abs(S.d_parked.position.x - S.d_parked_start.x)))
    rec("D.moving.speed_after_contact", S.d_moving.speed)
    rec("D.moving.health", S.d_moving.health)
    rec("D.parked.health", S.d_parked.health)
    S.e_orient_start = S.d_moving.orientation
  elseif t > 60 and t <= 66 then
    -- E: rotate while in contact, the way the mod steers (0.04 per tick)
    S.d_moving.speed = 0
    S.d_moving.orientation = (S.d_moving.orientation + 0.04) % 1
  elseif t == 67 then
    rec("E.rotation_in_contact.requested_total", 0.24)
    rec("E.rotation_in_contact.actual_total", string.format("%.3f", (S.d_moving.orientation - S.e_orient_start) % 1))
    S.e_pos = S.d_moving.position
    S.d_moving.speed = -0.15
  elseif t == 90 then
    local p = S.d_moving.position
    rec("E.reverse_after_rotation.moved", string.format("%.3f", math.sqrt((p.x - S.e_pos.x) ^ 2 + (p.y - S.e_pos.y) ^ 2)))
    helpers.write_file("engine.txt", table.concat(lines, "\n") .. "\n", false)
    script.finish_test(true)
  end
end)
