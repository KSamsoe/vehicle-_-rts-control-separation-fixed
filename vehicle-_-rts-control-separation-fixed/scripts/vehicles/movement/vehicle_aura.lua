


return function(common_vehicle)

  
  local AuraGeometry = require("scripts.vehicles.movement.aura_geometry")
  
  local AuraRescue   = require("scripts.vehicles.movement.aura_rescue")
  
  local Validator    = require("scripts.vehicle_groups.validator")

  
  local get_obb = AuraGeometry.get_obb
  local check_obb_intersection = AuraGeometry.check_obb_intersection

  
  common_vehicle.find_clear_rescue_point = AuraRescue.find_clear_rescue_point
  common_vehicle.can_start_rescue = AuraRescue.can_start_rescue
  common_vehicle.finish_rescue = AuraRescue.finish_rescue
  common_vehicle.request_rescue_slot = AuraRescue.can_start_rescue
  common_vehicle.release_rescue_slot = AuraRescue.finish_rescue
  common_vehicle.scan_surroundings = AuraRescue.scan_surroundings
  common_vehicle.is_in_hazard = AuraRescue.is_in_hazard
  common_vehicle.get_hazard_count = AuraRescue.get_hazard_count
  common_vehicle.is_rear_sector_clear = AuraRescue.is_rear_sector_clear

  
  
  
  
  
  
  
  
  
  local function has_active_movement_order(state)
    
    if not state then return false end
    
    
    
    
    return (state.goal ~= nil) or
           (state.saved_main_goal ~= nil) or
           (state.is_rescue_routing == true) or
           (state.path ~= nil and #state.path > 0) or
           (state.follow ~= nil) or
           (state.follow_vehicle_id ~= nil) or
           (state.follow_player_index ~= nil) or
           (state.drive_mode == "follow_player") or
           (state.drive_mode == "convoy" and state.convoy_status == "driving")
  end
  common_vehicle.has_active_movement_order = has_active_movement_order

  
  
  
  
  
  
  
  
  
  local function is_flying_or_spider(vehicle_or_state)
    
    if not vehicle_or_state then return false end
    
    local get_mtype = (AD_vehicle and AD_vehicle.master_get_vehicle_movement_type)
      or (common_vehicle and common_vehicle.master_get_vehicle_movement_type)
    if get_mtype then
      local mtype = get_mtype(vehicle_or_state)
      return mtype == "flying" or mtype == "spider"
    end
    return false
  end
  common_vehicle.is_flying_or_spider = is_flying_or_spider

  
  
  
  
  
  
  
  
  
  local function is_real_player_driver(ent)
    if not (ent and ent.valid) then return false end
    if ent.object_name == "LuaPlayer" then return true end
    if ent.object_name == "LuaEntity" then
      
      if AD and AD.is_dummy and AD.is_dummy(ent) then return false end
      return (ent.player ~= nil or ent.associated_player ~= nil)
    end
    return false
  end

  
  
  
  
  
  
  
  
  
  common_vehicle.has_active_aura_goal = function(state)
    if not state then return false end
    
    if is_flying_or_spider(state) then
      return false
    end

    
    if state.arrived then
      return false
    end

    
    
    
    
    
    if (state.hot_aura_ticks and state.hot_aura_ticks > 0)
       or (state.touch_push_ticks and state.touch_push_ticks > 0)
       or (state.aura_override_ticks and state.aura_override_ticks > 0)
       or state.is_rescue_routing then
      return true
    end

    
    
    
    if state.is_awaiting_engine_path or state.path_request or state.is_awaiting_extension_path or state.is_awaiting_queue or (state.status == "waiting_path") then
      return false
    end
    
    local gdata_aura = state.launch_group_id and mod.group_launches and mod.group_launches[state.launch_group_id]
    if gdata_aura and ((state.launch_group_index or 1) > (gdata_aura.current_index or 1)) then
      return false
    end
    
    if state.repath_after_tick and state.repath_after_tick > game.tick then
      
      if not (state.hot_aura_ticks and state.hot_aura_ticks > 0) and not state.is_rescue_routing then
        return false
      end
    end
    
    if state.initial_departure_delay and state.initial_departure_delay > game.tick then
      return false
    end
    
    if state.drive_mode == "convoy" and (state.convoy_status == "waiting_master_path" or state.convoy_status == "waiting_launch_turn" or state.convoy_status == "waiting_entry_path" or state.convoy_status == "waiting_departure") then
      return false
    end
    
    local is_escort = (state.follow or state.follow_vehicle_id or state.drive_mode == "follow_player" or state.drive_mode == "follow_vehicle")
    
    if is_escort and not (state.path and #state.path > 0) then
      return false
    end

    
    
    
    
    
    if (state.rescue_target or (state.rescue_ticks and state.rescue_ticks > 0) or (state.active_stuck_push and state.active_stuck_push > 0) or (state.stuck_ticks and state.stuck_ticks > 0)) then
      return true
    end

    
    local has_movement_task = (state.goal and (state.path and #state.path > 0))
      or ((state.follow or state.follow_vehicle_id or state.follow_player_index or state.drive_mode == "follow_player" or state.drive_mode == "follow_vehicle" or state.drive_mode == "convoy") and (state.path and #state.path > 0))
    if has_movement_task then
      local vehicle = state.entity
      
      if vehicle and vehicle.valid and vehicle.speed and math.abs(vehicle.speed) > 0.05 then
        return false
      end

      
      local stuck_score
      if AD_driving and AD_driving.get_stuck_level then
        stuck_score = AD_driving.get_stuck_level(state, vehicle)
      else
        stuck_score = state.stuck_level or 0
      end

      
      if stuck_score >= 4 then
        return true
      end
    end

    return false
  end

  
  
  
  
  
  
  
  
  
  
  
  common_vehicle.can_run_hot_aura = function(state, vehicle)
    if not (state and mod) then return false end
    vehicle = vehicle or state.entity
    
    if is_flying_or_spider(state or vehicle) then
      return false
    end

    
    if mod.hot_aura_tick ~= game.tick then
      mod.hot_aura_tick = game.tick
      mod.hot_aura_count = 0
    end
    mod.hot_aura_count = mod.hot_aura_count or 0

    
    if state.last_hot_aura_tick and (game.tick - state.last_hot_aura_tick < 1) then
      return false
    end

    
    
    local is_convoy_head = state.convoy_index and (state.convoy_index <= 2)
    local is_priority = is_convoy_head or (state.stuck_level and state.stuck_level >= 380) or state.is_rescue_routing

    
    if is_priority then
      if mod.hot_aura_count < 10 then
        mod.hot_aura_count = mod.hot_aura_count + 1
        state.last_hot_aura_tick = game.tick
        return true
      end
    else
      
      if mod.hot_aura_count < 10 then
        mod.hot_aura_count = mod.hot_aura_count + 1
        state.last_hot_aura_tick = game.tick
        return true
      end
    end

    return false
  end

  
  
  
  
  
  
  common_vehicle.apply_vehicle_separation_aura = function(state)

    
    
    
    
    local vehicle = state and state.entity
    if not (vehicle and vehicle.valid) then return end

    
    local driver_a = vehicle.get_driver()
    if is_real_player_driver(driver_a) and not (state.path and #state.path > 0) then
      return
    end

    
    if is_flying_or_spider(state or vehicle) then
      state.hot_aura_ticks = nil
      state.touch_push_ticks = nil
      state.aura_override_ticks = nil
      state.stuck_points = 0
      state.stuck_level = 0
      state.stuck_ticks = 0
      state.stationary_ticks = 0
      state.is_rescue_active = nil
      if state.aura_render_id and state.aura_render_id.valid then
        state.aura_render_id.destroy()
        state.aura_render_id = nil
      end
      if state.stuck_gauge_ids and AD_driving and AD_driving.clear_stuck_gauge then
        AD_driving.clear_stuck_gauge(state)
      end
      return
    end

    
    if not (mod.vehicles and vehicle.unit_number and mod.vehicles[vehicle.unit_number]) then
      return
    end

    
    local is_escort = (state.follow or state.follow_vehicle_id or state.drive_mode == "follow_player" or state.drive_mode == "follow_vehicle")
    if is_escort and not (state.path and #state.path > 0) then
      if state.stuck_ticks and state.stuck_ticks > 0 then
        state.stuck_ticks = 0
        state.stuck_points = 0
      end
      if state.stuck_gauge_ids and AD_driving and AD_driving.clear_stuck_gauge then
        AD_driving.clear_stuck_gauge(state)
      end
      return
    end

    
    local stuck_level = (AD_driving and AD_driving.get_stuck_level and AD_driving.get_stuck_level(state, vehicle)) or (state.stuck_level or 0)

    
    if state.touch_push_ticks and state.touch_push_ticks > 0 and stuck_level < 4 then
      stuck_level = 4
    end
    if state.hot_aura_ticks and state.hot_aura_ticks > 0 and stuck_level < 4 then
      stuck_level = 4
    end
    if state.is_rescue_routing and stuck_level < 300 then
      stuck_level = 300
    end
    if stuck_level >= 300 and (not state.hot_aura_ticks or state.hot_aura_ticks < 40) then
      state.hot_aura_ticks = 40
    end

    
    if stuck_level < 4 then
      state.is_rescue_active = nil
      if state.aura_render_id and state.aura_render_id.valid then
        state.aura_render_id.destroy()
        state.aura_render_id = nil
      end
      if AD_sensors and AD_sensors.thought and AD_sensors.thought.clear_state then
        AD_sensors.thought.clear_state(state, "stuck")
      end
      return
    end

    
    if not common_vehicle.has_active_aura_goal(state) then
      if state.aura_render_id and state.aura_render_id.valid then
        state.aura_render_id.destroy()
        state.aura_render_id = nil
      end
      if AD_sensors and AD_sensors.thought and AD_sensors.thought.clear_scanner_debug then
        AD_sensors.thought.clear_scanner_debug(state)
      elseif state.scanner_debug_renderings then
        for _, rid in ipairs(state.scanner_debug_renderings) do
          if rid and rid.valid then rid.destroy() end
        end
        state.scanner_debug_renderings = nil
      end
      state.hot_aura_ticks = nil
      state.touch_push_ticks = nil
      state.aura_override_ticks = nil
      state.riding_state = nil
      common_vehicle.brake(state, {allow_other_direction = true})
      return
    end

    
    
    
    local surface = vehicle.surface
    local pos_a = vehicle.position

    
    local mtype = (AD_vehicle and AD_vehicle.master_get_vehicle_movement_type and AD_vehicle.master_get_vehicle_movement_type(vehicle))
      or (common_vehicle and common_vehicle.master_get_vehicle_movement_type and common_vehicle.master_get_vehicle_movement_type(vehicle))
      or "ground"

    
    local m_a = common_vehicle.master_get_vehicle_metrics(vehicle, state)
    local v_w_a = m_a and m_a.width or 3.0
    local v_h_a = m_a and m_a.height or 3.0
    local v_size_a = m_a and m_a.size or 3.0

    
    local is_hot_timer = (state.hot_aura_ticks and state.hot_aura_ticks > 0) or false
    local is_severe_a = state.severe_stuck or (stuck_level >= 380) or false
    local is_hot = is_hot_timer or (stuck_level >= 300) or is_severe_a

    
    if is_hot then
      local d = state.occupants and state.occupants.dummy
      if not (d and d.valid) and AD_vehicle and AD_vehicle.update_vehicle_dummy then
        AD_vehicle.update_vehicle_dummy(vehicle, state)
      end
    end

    
    
    
    -- Fork: upstream pushed touching vehicles apart here with teleport() and halved their
    -- speed every tick. Vehicles now keep apart while driving (scripts/driving/separation.lua),
    -- which also unpins hulls that already overlap, so nothing is left to do at this point
    -- except drop the old marker.
    if state.aura_render_id and state.aura_render_id.valid then
      state.aura_render_id.destroy()
      state.aura_render_id = nil
    end
    state.touch_push_ticks = nil

    
    
    
    local rescue_pt = nil
    if stuck_level >= 300 then
      if AuraRescue and AuraRescue.can_start_rescue and AuraRescue.can_start_rescue(vehicle, state) then
      
      if (state.unstick_attempts or 0) >= 6 then
        state.is_rescue_active = nil
        state.stuck_points = 0
        state.stuck_ticks = 0
        state.unstick_attempts = 0
        state.riding_state = nil
        state.aura_override_ticks = nil
        state.repath_after_tick = nil
        state.rescue_candidates = nil
        state.rescue_origin = nil
        state.last_unstick_attempt_tick = nil
        state.last_reverse_attempt_tick = nil
        if AD_sensors and AD_sensors.thought and AD_sensors.thought.clear_state then
          AD_sensors.thought.clear_state(state, "stuck")
        end
        if common_vehicle.brake then
          common_vehicle.brake(state)
        end
        return
      end

      
      if not state.is_rescue_active then
        state.is_rescue_active = true
        if AD_sensors and AD_sensors.thought and AD_sensors.thought.request_state then
          AD_sensors.thought.request_state(state, "stuck", 60)
        end
      end

      
      local method, pull_vec, pull_dist
      if state.is_rescue_routing and state.goal then
        rescue_pt = state.goal
        local dx = rescue_pt.x - pos_a.x
        local dy = rescue_pt.y - pos_a.y
        local d = math.sqrt(dx * dx + dy * dy)
        pull_dist = d
        pull_vec = (d > 0.001) and { x = dx / d, y = dy / d } or { x = 0, y = 0 }
      else
        rescue_pt, method, pull_vec, pull_dist = AuraRescue.find_clear_rescue_point(vehicle, state)
      end

      
      if rescue_pt and pull_vec and (pull_vec.x ~= 0 or pull_vec.y ~= 0) then
        local push_step = 0.10
        local cand_pos = {
          x = pos_a.x + pull_vec.x * push_step,
          y = pos_a.y + pull_vec.y * push_step
        }
        local cur_d = pull_dist or math.sqrt((rescue_pt.x - pos_a.x)^2 + (rescue_pt.y - pos_a.y)^2)
        local cand_d = math.sqrt((rescue_pt.x - cand_pos.x)^2 + (rescue_pt.y - cand_pos.y)^2)
        -- Fork: the rescue pull must not drag a hull into another vehicle. The game does
        -- not check teleports, and overlapping hulls cannot move at all. (Scenery is not
        -- checked: getting off scenery is what this pull is for.)
        local into_vehicle = AD_driving and AD_driving.separation and AD_driving.separation.shift_into_vehicle
        if cand_d < cur_d and not (into_vehicle and into_vehicle(vehicle, cand_pos)) then
          vehicle.teleport(cand_pos)
          pos_a = cand_pos
        end

        local forward_x = math.sin((vehicle.orientation or 0) * 2 * math.pi)
        local forward_y = -math.cos((vehicle.orientation or 0) * 2 * math.pi)
        local dot = forward_x * pull_vec.x + forward_y * pull_vec.y
        local accel = (dot < -0.2) and defines.riding.acceleration.reversing or defines.riding.acceleration.accelerating
        local steer = defines.riding.direction.straight
        if not (state.aura_override_ticks and state.aura_override_ticks > 0) then
          state.aura_override_ticks = (accel == defines.riding.acceleration.reversing) and 6 or 2
          state.riding_state = { acceleration = accel, direction = steer }
        end
      end

      
      if not rescue_pt and stuck_level < 380 then
        if not state.last_reverse_attempt_tick or (game.tick - state.last_reverse_attempt_tick >= 45) then
          if not (state.aura_override_ticks and state.aura_override_ticks > 0) then
            if AuraRescue.is_rear_sector_clear and AuraRescue.is_rear_sector_clear(vehicle, state) then
              state.aura_override_ticks = 30
              state.riding_state = {
                acceleration = defines.riding.acceleration.reversing,
                direction = defines.riding.direction.straight
              }
              state.last_reverse_attempt_tick = game.tick
              state.unstick_attempts = (state.unstick_attempts or 0) + 1
            end
          end
        end
      end
      end
    end

    
    
    
    if stuck_level >= 380 then
      if not (state.is_rescue_routing and state.path) and AuraRescue and AuraRescue.can_start_rescue and AuraRescue.can_start_rescue(vehicle, state) then
        state.unstick_attempts = (state.unstick_attempts or 0) + 1
        local routed_to_rescue = false
        if rescue_pt and AD_path then
          local main_goal = state.saved_main_goal or state.goal
          state.saved_main_goal = main_goal
          state.is_rescue_routing = true
          state.rescue_routing_start_tick = game.tick
          state.goal = rescue_pt
          state.last_target_goal = rescue_pt
          state.stuck_ticks = 60
          state.rescue_target = nil
          state.rescue_ticks = nil
          state.stuck_monitoring_until = game.tick + 180

          AD_path.render_target(state)
          if AD_path.start_driving_path then
            state.riding_state = nil
            state.aura_override_ticks = nil
            AD_path.start_driving_path(state, vehicle, { { position = rescue_pt } })
            routed_to_rescue = true
          end
        end

        if not routed_to_rescue and state.path and #state.path > 0 then
          state.path_index = math.min(#state.path, (state.path_index or 2) + 2)
        end

        if state.is_patrol and AD_path and AD_path.invalidate_loop_cache then
          AD_path.invalidate_loop_cache(state)
        end
        if not routed_to_rescue then
          state.repath_after_tick = game.tick + 35
        else
          state.repath_after_tick = nil
        end
      end
    end

    
    
    
    if (stuck_level == nil or stuck_level == 0) and not (state.hot_aura_ticks and state.hot_aura_ticks > 0) then
      state.unstick_attempts = 0
      state.last_unstick_attempt_tick = nil
      state.last_reverse_attempt_tick = nil
      if AD_sensors and AD_sensors.thought and AD_sensors.thought.clear_state then
        AD_sensors.thought.clear_state(state, "stuck")
      end
    end

  end

  
  common_vehicle.apply_aura = common_vehicle.apply_vehicle_separation_aura
  common_vehicle.apply_unified_vehicle_aura = common_vehicle.apply_vehicle_separation_aura

end
