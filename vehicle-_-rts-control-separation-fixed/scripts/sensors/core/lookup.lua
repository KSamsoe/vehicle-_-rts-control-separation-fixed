return function(sensors)
  sensors.sensor_list = {}

  
  sensors.follow = require("__vehicle-_-rts-control-separation-fixed__.scripts.sensors.follow")

  
  sensors.thought = require("__vehicle-_-rts-control-separation-fixed__.scripts.sensors.thought")

  sensors.get_installed_sensors = function(vehicle_or_grid)
    return {}
  end
end
