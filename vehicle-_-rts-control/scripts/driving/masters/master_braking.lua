




return function(driving)

  
  
  
  
  
  driving.master_get_vehicle_deceleration = function(vehicle, state)
    if state and state.dynamic_decel and state.dynamic_decel >= 0.0003 and state.dynamic_decel <= 0.0150 then
      return state.dynamic_decel
    end
    if not (vehicle and vehicle.valid) then return 0.0016 end

    local proto = vehicle.prototype
    local weight = (proto and proto.weight) or 1000.0
    local b_force = (proto and proto.braking_force) or 1000.0

    
    local f_mod = (vehicle.type == "car" and vehicle.friction_modifier) or 1.0
    f_mod = (f_mod ~= nil) and math.max(0.0, math.min(10.0, f_mod)) or 1.0

    
    local brake_ratio = b_force / math.max(400.0, weight)
    local a_brake = 0.0012 * math.sqrt(math.max(0.1, brake_ratio / 4.76))

    
    local grip_factor = math.max(0.1, math.min(2.5, f_mod))
    local a_friction = 0.0004 * grip_factor

    local a_total = a_brake + a_friction
    return math.max(0.0004, math.min(0.0040, a_total))
  end

  
  
  
  
  
  
  
  
  
  
  
  driving.master_calculate_path_distance = function(vehicle_pos, path, target_wpt, max_lookahead)
    if not vehicle_pos then return 0.0 end
    local max_dist = max_lookahead or 200.0

    local function get_xy(pt)
      if not pt then return nil end
      local pos = pt.position or pt
      return pos.x, pos.y
    end

    local tgt_x, tgt_y = get_xy(target_wpt)

    if not (path and #path > 0) then
      if tgt_x and tgt_y then
        local dx = tgt_x - vehicle_pos.x
        local dy = tgt_y - vehicle_pos.y
        return math.sqrt(dx * dx + dy * dy)
      end
      return 0.0
    end

    local total_dist = 0.0
    local prev_x = vehicle_pos.x
    local prev_y = vehicle_pos.y

    for i = 1, #path do
      local node = path[i]
      local nx, ny = get_xy(node)
      if nx and ny then
        local dx = nx - prev_x
        local dy = ny - prev_y
        local d = math.sqrt(dx * dx + dy * dy)
        total_dist = total_dist + d
        prev_x = nx
        prev_y = ny

        if total_dist > max_dist then
          return total_dist
        end

        if tgt_x and tgt_y then
          local d_tgt = math.sqrt((nx - tgt_x)^2 + (ny - tgt_y)^2)
          if d_tgt <= 1.8 then
            return total_dist
          end
        end
        if node == target_wpt
           or (target_wpt and target_wpt.id and (node.waypoint_id == target_wpt.id or node.id == target_wpt.id))
           or (node.is_loop_waypoint and target_wpt and target_wpt.waypoint_idx and node.waypoint_idx == target_wpt.waypoint_idx) then
          return total_dist
        end
      end
    end

    if tgt_x and tgt_y then
      local dx = tgt_x - prev_x
      local dy = tgt_y - prev_y
      total_dist = total_dist + math.sqrt(dx * dx + dy * dy)
    end

    return total_dist
  end

  
  
  
  
  
  
  
  
  
  
  
  
  driving.master_calculate_deceleration_limit = function(vehicle, current_speed, dist_to_target, target_end_speed, margin, state)
    target_end_speed = target_end_speed or 0.0
    margin = margin or 0.0
    dist_to_target = math.max(0.0, dist_to_target or 0.0)

    local a_decel = driving.master_get_vehicle_deceleration(vehicle, state)
    local v_curr = math.max(0.0, current_speed or 0.0)

    
    local delta_v_sq = math.max(0.0, v_curr * v_curr - target_end_speed * target_end_speed)
    local brake_dist = delta_v_sq / (2.0 * a_decel)
    local lookahead = math.max(15.0, brake_dist + 5.0)

    if dist_to_target > lookahead then
      return nil, false
    end

    local d_eff = math.max(0.0, dist_to_target - margin)
    local v_kinematic_sq = target_end_speed * target_end_speed + 2.0 * a_decel * d_eff
    local v_kinematic = math.sqrt(math.max(0.0, v_kinematic_sq))

    return v_kinematic, true
  end

  
  
  
  
  
  
  
  
  
  
  driving.master_get_braking_distance = function(vehicle, current_speed, target_speed, state)
    target_speed = target_speed or 0.0
    local cur_spd = math.abs(current_speed or (vehicle and vehicle.speed) or 0.0)
    if cur_spd <= target_speed then return 0.0 end

    local a_decel = driving.master_get_vehicle_deceleration(vehicle, state)
    local delta_v_sq = math.max(0.0, cur_spd * cur_spd - target_speed * target_speed)
    local dist = delta_v_sq / (2.0 * a_decel)
    return dist + 1.0
  end

  
  
  
  
  
  
  
  
  
  
  
  
  driving.master_apply_flying_friction = function(vehicle, state, pdata, dist, is_hard_stop, target_speed)
    if not (vehicle and vehicle.valid) then return end
    pdata = pdata or (AD_vehicle and AD_vehicle.master_get_prototype_data and AD_vehicle.master_get_prototype_data(vehicle, state))
    local base_f = (pdata and pdata.base_friction) or (AD_vehicle and AD_vehicle.get_base_friction and AD_vehicle.get_base_friction(vehicle, state)) or 1.0
    local cur_f = vehicle.friction_modifier or base_f

    local target_f = base_f
    if is_hard_stop then
      target_f = 20.0
    elseif dist and dist <= 12.0 then
      local progress = math.max(0.0, math.min(1.0, 1.0 - (dist / 12.0)))
      target_f = base_f + (22.0 - base_f) * (progress * progress)
    elseif target_speed and target_speed > 0 then
      local cur_v_spd = math.abs(vehicle.speed or 0)
      if cur_v_spd > target_speed then
        local speed_ratio = math.min(1.0, (cur_v_spd - target_speed) / math.max(0.01, cur_v_spd))
        target_f = base_f + (15.0 - base_f) * speed_ratio
      end
    end

    local max_step = is_hard_stop and 2.0 or 0.8
    local next_f = cur_f
    if cur_f < target_f then
      next_f = math.min(target_f, cur_f + max_step)
    elseif cur_f > target_f then
      next_f = math.max(target_f, cur_f - (max_step * 1.5))
    end

    if math.abs(next_f - cur_f) > 0.01 then
      pcall(function() vehicle.friction_modifier = next_f end)
    end
  end

  
  
  
  
  
  
  
  
  driving.master_restore_flying_friction = function(vehicle, state, pdata)
    if not (vehicle and vehicle.valid) then return end
    pdata = pdata or (AD_vehicle and AD_vehicle.master_get_prototype_data and AD_vehicle.master_get_prototype_data(vehicle, state))
    local base_f = (pdata and pdata.base_friction) or (AD_vehicle and AD_vehicle.get_base_friction and AD_vehicle.get_base_friction(vehicle, state)) or 1.0
    local cur_f = vehicle.friction_modifier or base_f
    if cur_f > base_f then
      local next_f = math.max(base_f, cur_f - 1.5)
      pcall(function() vehicle.friction_modifier = next_f end)
    end
  end

  
  
  
  
  
  
  
  
  
  
  
  
  driving.master_brake_to_speed = function(state, vehicle, target_speed, dist_to_target, is_hard_stop, flags)
    if not (vehicle and vehicle.valid) then return false, true end
    target_speed = target_speed or 0.0

    local pdata = AD_vehicle and AD_vehicle.master_get_prototype_data and AD_vehicle.master_get_prototype_data(vehicle, state)
    local mtype = (pdata and pdata.mtype) or (AD_vehicle and AD_vehicle.master_get_vehicle_movement_type and AD_vehicle.master_get_vehicle_movement_type(vehicle)) or "ground"
    local is_spider = (pdata and pdata.is_spider) or (state and state.is_spider) or (vehicle.type == "spider-vehicle")
    local cur_spd = vehicle.speed or 0.0
    local abs_spd = math.abs(cur_spd)

    
    
    if mtype == "flying" then
      driving.master_apply_flying_friction(vehicle, state, pdata, dist_to_target, is_hard_stop, target_speed)
      if is_spider then
        if target_speed <= 0.005 and (is_hard_stop or abs_spd <= 0.005 or (dist_to_target and dist_to_target <= 1.0)) then
          vehicle.autopilot_destination = nil
          if vehicle.stop_spider then vehicle.stop_spider() end
          return false, true
        end
        return true, false
      end
    end

    
    if is_spider and mtype ~= "flying" then
      if target_speed <= 0.005 and (is_hard_stop or abs_spd <= 0.005 or (dist_to_target and dist_to_target <= 1.0)) then
        vehicle.autopilot_destination = nil
        if vehicle.stop_spider then vehicle.stop_spider() end
        return false, true
      end
      return true, false
    end

    
    if vehicle.type == "car" then
      
      if target_speed <= 0.005 and (is_hard_stop or abs_spd <= 0.005 or (state and state.arrived)) then
        driving.master_hold_vehicle_stop(state, vehicle, true)
        return false, true
      end

      local deadband = 0.003
      
      if abs_spd > target_speed + deadband then
        local brake_accel = defines.riding.acceleration.braking
        local allow_dir = flags and flags.allow_other_direction
        local dir = (allow_dir and vehicle.riding_state) and vehicle.riding_state.direction or defines.riding.direction.straight

        vehicle.riding_state = {
          acceleration = brake_accel,
          direction = dir
        }
        if state then
          state.last_autodrive_rs = vehicle.riding_state
        end
        return true, false

      
      else
        local allow_dir = flags and flags.allow_other_direction
        local dir = (allow_dir and vehicle.riding_state) and vehicle.riding_state.direction or defines.riding.direction.straight
        vehicle.riding_state = {
          acceleration = defines.riding.acceleration.nothing,
          direction = dir
        }
        if state then
          state.last_autodrive_rs = vehicle.riding_state
        end
        return false, true
      end
    end

    return false, true
  end

  
  
  
  
  
  driving.master_hold_vehicle_stop = function(state, vehicle, force_zero)
    if not (vehicle and vehicle.valid) then return end
    local is_spider = state and (state.is_spider or vehicle.type == "spider-vehicle")
    if is_spider then
      vehicle.autopilot_destination = nil
      if vehicle.stop_spider then
        vehicle.stop_spider()
      end
      return
    end

    if vehicle.type == "car" then
      local cur_speed = math.abs(vehicle.speed or 0)
      local mtype = AD_vehicle and AD_vehicle.master_get_vehicle_movement_type and AD_vehicle.master_get_vehicle_movement_type(vehicle) or "ground"

      if force_zero or (state and state.arrived) or cur_speed <= 0.005 then
        vehicle.speed = 0
        if mtype == "flying" then
          pcall(function() vehicle.friction_modifier = 50.0 end)
        elseif AD_vehicle and AD_vehicle.restore_base_friction then
          AD_vehicle.restore_base_friction(vehicle, state)
        end

        local driver = vehicle.get_driver()
        local has_real_driver = driver and driver.valid and not (AD and AD.is_dummy and AD.is_dummy(driver))
        local hold_accel = has_real_driver and defines.riding.acceleration.nothing or defines.riding.acceleration.braking

        vehicle.riding_state = {
          acceleration = hold_accel,
          direction = defines.riding.direction.straight
        }
        if state and has_real_driver then
          state.riding_state = nil
        end
      else
        
        driving.master_brake_to_speed(state, vehicle, 0.0, nil, false)
      end
    end
  end

end
