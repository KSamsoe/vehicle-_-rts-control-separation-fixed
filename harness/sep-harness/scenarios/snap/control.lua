-- Engine fact: does the game snap a car's orientation to the 8 compass directions when a
-- script writes a value close to one? Writes a series of orientations and reads them back.
local lines = {}
local tank
local probes = {0.2400, 0.2450, 0.2480, 0.2520, 0.2550, 0.2600, 0.2700, 0.1200, 0.1300, 0.1900}
script.on_event(defines.events.on_tick, function(e)
  local t = e.tick
  if t == 1 then
    local s = game.create_surface("lab")
    s.generate_with_lab_tiles = true
    s.request_to_generate_chunks({0, 0}, 2)
    s.force_generate_chunk_requests()
    tank = s.create_entity{name = "tank", position = {0, 0}, force = "player"}
    lines[#lines + 1] = "rotation_snap_angle = " .. tostring(prototypes.entity["tank"].rotation_snap_angle)
  elseif t >= 2 and t % 3 == 2 and probes[(t - 2) / 3 + 1] then
    tank.orientation = probes[(t - 2) / 3 + 1]
    lines[#lines + 1] = string.format("wrote %.4f  same tick reads %.4f", probes[(t - 2) / 3 + 1], tank.orientation)
  elseif t >= 3 and t % 3 == 0 and probes[(t - 3) / 3 + 1] then
    lines[#lines + 1] = string.format("   next tick reads %.4f", tank.orientation)
  elseif t == 40 then
    -- and while moving
    tank.orientation = 0.2450
    tank.speed = 0.1
  elseif t == 41 then
    lines[#lines + 1] = string.format("moving: wrote 0.2450, next tick reads %.4f", tank.orientation)
    helpers.write_file("snap.txt", table.concat(lines, "\n") .. "\n", false)
    script.finish_test(true)
  end
end)
