return function(common_path)
  AD.entered_file()

  
  local function is_mandatory_point(pt)
    return pt and (pt.wait_seconds or pt.is_loop_waypoint or pt.waypoint_id or pt.waypoint_idx)
  end

  
  
  
  
  
  
  
  
  
  
  
  
  common_path.smooth_path = function(path, vehicle, state)
    if not (path and #path > 2 and vehicle and vehicle.valid) then
      return path
    end

    
    local mtype = AD_vehicle and AD_vehicle.master_get_vehicle_movement_type and AD_vehicle.master_get_vehicle_movement_type(vehicle) or "ground"
    if mtype == "flying" or mtype == "spider" or (vehicle.type == "spider-vehicle") then
      return path
    end

    local validate_direct = common_path.master_validate_direct_path
    if not validate_direct then
      return path
    end

    state = state or (mod.vehicles and vehicle.unit_number and mod.vehicles[vehicle.unit_number])

    local total_pts = #path
    local smoothed = { path[1] }
    local anchor = 1

    while anchor < total_pts do
      if anchor + 1 == total_pts then
        table.insert(smoothed, path[total_pts])
        break
      end

      
      local max_search = total_pts
      for i = anchor + 1, total_pts do
        if is_mandatory_point(path[i]) then
          max_search = i
          break
        end
      end

      
      if max_search == anchor + 1 then
        table.insert(smoothed, path[anchor + 1])
        anchor = anchor + 1
      else
        local p_anchor = path[anchor]
        local step = 16
        local curr_target = math.min(max_search, anchor + step)
        local last_clear = nil
        local first_blocked = nil

        
        while true do
          local test_segment = { p_anchor, path[curr_target] }
          local is_clear = validate_direct(test_segment, vehicle, state)

          if is_clear then
            last_clear = curr_target
            if curr_target >= max_search then
              break
            end
            step = step * 2
            curr_target = math.min(max_search, curr_target + step)
          else
            first_blocked = curr_target
            break
          end
        end

        local best_candidate = anchor + 1

        if last_clear and not first_blocked then
          best_candidate = last_clear
        elseif last_clear and first_blocked then
          best_candidate = last_clear
          local low = last_clear + 1
          local high = first_blocked - 1
          while low <= high do
            local mid = math.floor((low + high) / 2)
            local test_segment = { p_anchor, path[mid] }
            if validate_direct(test_segment, vehicle, state) then
              best_candidate = mid
              low = mid + 1
            else
              high = mid - 1
            end
          end
        else
          
          local low = anchor + 1
          local high = curr_target - 1
          while low <= high do
            local mid = math.floor((low + high) / 2)
            local test_segment = { p_anchor, path[mid] }
            if validate_direct(test_segment, vehicle, state) then
              best_candidate = mid
              low = mid + 1
            else
              high = mid - 1
            end
          end
        end

        table.insert(smoothed, path[best_candidate])
        anchor = best_candidate
      end
    end

    return smoothed
  end

  AD.entered_file("leave")
end
