return function(common_vehicle)
  
  
  
  common_vehicle.calculate_cornering_target_speed = function(vehicle, state, speed_max)
    if not (vehicle and vehicle.valid and state and speed_max and speed_max > 0) then
      return speed_max or 0
    end

    
    local pdata = (common_vehicle.master_get_prototype_data and common_vehicle.master_get_prototype_data(vehicle, state))
    local mtype = (pdata and pdata.mtype) or (common_vehicle.master_get_vehicle_movement_type and common_vehicle.master_get_vehicle_movement_type(vehicle)) or "ground"
    if mtype == "flying" or (pdata and pdata.is_spider) or state.is_spider or vehicle.type == "spider-vehicle" then
      return speed_max
    end

    local path = state.path
    local path_idx = state.path_index or 1

    
    if not (path and #path >= path_idx) then
      return speed_max
    end

    local p0 = vehicle.position
    local p1 = path[path_idx] and path[path_idx].position
    if not p1 then return speed_max end

    
    local u_x = p1.x - p0.x
    local u_y = p1.y - p0.y
    local len_u = math.sqrt(u_x * u_x + u_y * u_y)

    if len_u < 0.1 then
      return speed_max
    end

    
    local rot_speed = (pdata and pdata.rotation_speed) or 0.015
    local weight = (pdata and pdata.weight) or 1000.0
    local rot_factor = (pdata and pdata.rot_factor) or math.min(1.0, rot_speed / 0.025)

    
    local min_turn_speed = math.max(5.0 / 216.0, speed_max * rot_factor * 0.05)

    
    
    local orient_rad = (vehicle.orientation or 0) * 2 * math.pi
    local h_x = math.sin(orient_rad)
    local h_y = -math.cos(orient_rad)
    local dot_heading = (h_x * u_x + h_y * u_y) / len_u
    dot_heading = math.max(-1.0, math.min(1.0, dot_heading))
    local norm_heading = math.max(0.0, dot_heading)
    local k_heading = 0.1 + 0.9 * (norm_heading * norm_heading)

    local d_to_turn = AD_calc and AD_calc.get_distance and AD_calc.get_distance(p0, p1) or len_u

    
    local p2 = path[path_idx + 1] and path[path_idx + 1].position
    local entry_speed = speed_max

    if p2 then
      
      local v_x = p2.x - p1.x
      local v_y = p2.y - p1.y
      local len_v = math.sqrt(v_x * v_x + v_y * v_y)

      if len_v >= 0.1 then
        
        local dot = (u_x * v_x + u_y * v_y) / (len_u * len_v)
        dot = math.max(-1.0, math.min(1.0, dot))

        
        
        
        
        
        local norm_dot = (1.0 + dot) / 2.0
        local k_turn = norm_dot * norm_dot * norm_dot * norm_dot * norm_dot

        
        local v_vertex = min_turn_speed + (speed_max - min_turn_speed) * k_turn

        
        
        
        if dot <= 0.0 then
          v_vertex = math.min(v_vertex, 0.04)
        elseif dot <= 0.707 then
          v_vertex = math.min(v_vertex, 0.08)
        end

        
        local current_speed = (vehicle.speed >= 0) and vehicle.speed or math.abs(vehicle.speed)
        local v_target, in_braking_zone = (AD_driving and AD_driving.master_calculate_deceleration_limit and AD_driving.master_calculate_deceleration_limit(vehicle, current_speed, d_to_turn, v_vertex, 0.0))
        if in_braking_zone and v_target then
          entry_speed = math.min(speed_max, math.max(v_vertex, v_target))
        end
      end
    end

    
    local exit_recovery_speed = speed_max
    if path_idx > 1 and path[path_idx - 1] and path[path_idx - 1].position then
      local p_prev = path[path_idx - 1].position
      local d_from_prev = math.sqrt((p0.x - p_prev.x)^2 + (p0.y - p_prev.y)^2)

      local p_prev2 = (path_idx > 2 and path[path_idx - 2]) and path[path_idx - 2].position or nil
      if p_prev2 then
        local pu_x = p_prev.x - p_prev2.x
        local pu_y = p_prev.y - p_prev2.y
        local pv_x = p1.x - p_prev.x
        local pv_y = p1.y - p_prev.y
        local plen_u = math.sqrt(pu_x * pu_x + pu_y * pu_y)
        local plen_v = math.sqrt(pv_x * pv_x + pv_y * pv_y)

        if plen_u >= 0.1 and plen_v >= 0.1 then
          local pdot = (pu_x * pv_x + pu_y * pv_y) / (plen_u * plen_v)
          pdot = math.max(-1.0, math.min(1.0, pdot))
          local pnorm_dot = (1.0 + pdot) / 2.0
          local pk_turn = pnorm_dot * pnorm_dot * pnorm_dot
          local v_prev_vertex = min_turn_speed + (speed_max - min_turn_speed) * pk_turn

          
          local a_decel = (AD_driving and AD_driving.master_get_vehicle_deceleration and AD_driving.master_get_vehicle_deceleration(vehicle)) or 0.0015
          local v_recovery_sq = v_prev_vertex * v_prev_vertex + 2.0 * a_decel * d_from_prev
          local v_recovery = math.sqrt(math.max(0, v_recovery_sq))
          exit_recovery_speed = math.min(speed_max, math.max(v_prev_vertex, v_recovery))
        end
      end
    end

    local path_speed = math.min(entry_speed, exit_recovery_speed)
    local heading_speed = math.max(min_turn_speed, path_speed * k_heading)
    return math.min(path_speed, heading_speed)
  end
end
