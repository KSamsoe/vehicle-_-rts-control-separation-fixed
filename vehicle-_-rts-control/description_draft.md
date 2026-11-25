> **Modular Vehicle Ecosystem:**  
> * [Vehicle -_- RTS Control](https://mods.factorio.com/mod/vehicle-_-rts-control): core RTS remote control, pathfinding, and convoy formations.  
> * [Vehicle -_- Auto-Shooting](https://mods.factorio.com/mod/vehicle-_-auto-shooting): automatic targeting and shooting with target filters.  
> * [Vehicle -_- Auto-Repair](https://mods.factorio.com/mod/vehicle-_-auto-repair): automatic onboard vehicle repair modules.  
> * [Vehicle -_- Tree & Rock Cleaver](https://mods.factorio.com/mod/vehicle-_-tree-cleaver): clearing trees and obstacles ahead of vehicles.
> * [Vehicle -_- Auto-Supply & Logistics](https://mods.factorio.com/mod/vehicle-_-auto-supply): vehicle fuel/ammo supply and logistics.  


### Mod Features
* **One Remote for Every Vehicle Type**: control cars, tanks, spidertrons, helicopters, and modded vehicles with a single unified remote control.  
  ![One Remote for Every Vehicle Type](https://github.com/dzafar/AutoDrive_gif/blob/main/One%20Remote%20for%20Every%20Vehicle%20Type.gif?raw=true)
* **Full RTS-style Control**: intuitive vehicle selection and quick move orders via right-click (RMB).  
  ![Quick Commands](https://github.com/dzafar/AutoDrive_gif/blob/main/Quick%20short-range%20commands.gif?raw=true)
* **Command Queue (Shift + RMB)**: queue waypoints and sequential task chains.  
  ![Command Queue](https://github.com/dzafar/AutoDrive_gif/blob/main/Command%20queue%20(Shift%20+%20RMB).gif?raw=true)
* **Patrol Orders (Ctrl + Shift + RMB)**: cyclical waypoint patrolling along designated patrol routes.  
  ![Patrol Order](https://github.com/dzafar/AutoDrive_gif/blob/main/Patrol%20Order%20Ctrl%20+%20Shift%20+%20RMB.gif?raw=true)
* **Long-Range Convoy Movement**: robust vehicle formation navigation over extended distances.  
  ![Convoy Movement](https://github.com/dzafar/AutoDrive_gif/blob/main/Long-range%20convoy%20movement.gif?raw=true)
* **Follow & Escort Mode**: simply select vehicles with the remote and click (RMB) directly on yourself (the player character) or on another vehicle - they will automatically escort and protect their leader, maintaining formation distances and defensive angles (flexible formation and distance settings available in GUI).
* **Smooth Vehicle Separation (Aura)**: vehicles keep their distance, avoid clumping into a mess, and smoothly navigate past each other without twitching, jittering, or abrupt teleports.
* **Moving and Arriving in Formation**: vehicle groups won't clump into a single pixel - they neatly spread out in formation across the area.
* **Honest Collision and Destruction Physics**: the mod does not alter or bypass the base game physics engine - everything works honestly, with real collisions, tree crushing, and no cheat magic.

---

### Remote Control API for Mod Developers
If you are developing a mod and want RTS Control to handle vehicle navigation and dispatch from point A to point B, you can integrate with its Remote API:  
* [Vehicle RTS Control Remote API Documentation & Discussion](https://mods.factorio.com/mod/vehicle-_-rts-control/discussion/6ae35459db6cb40e92a96ebc)

---

### Useful Tips and Lifehacks
* **Quick Remote Access**: rapidly pressing "Q" three times with an empty hand immediately puts the remote control in your hands - very convenient once you get used to it.
* **Command Queue (Shift + RMB)**: chains waypoints of any length to navigate around obstacles or biter nests. A regular RMB click instantly resets the whole queue.
* **Patrol Loop (Ctrl + Shift + RMB)**: connects waypoints into an endless loop. Ideal for automated, 24/7 perimeter base defense.
* **Escort & Follow Command**: select your vehicles and RMB directly on your character or another vehicle. To stop following, simply right-click anywhere on the ground to issue a new move order.
* **Gates and Narrow Passages**: vehicles open gates automatically. Path corridor width is calculated as twice the vehicle's largest dimension plus the configurable safety buffer. Due to the engine's non-rotating bounding square, diagonal movement expands the required corridor by another 1.41x (for example, a standard car requires 6 tiles straight and ~8.5 tiles diagonally). Build gate openings and bridges wider, especially for diagonal routes.
* **Colorblind Accessibility and Visual Customization**: by default, all visual overlays except primary path lines are disabled, but they can be toggled on and customized in mod settings. You can fully customize colors for path lines, patrol routes, and stuck arcs to match your preferences, adjust line thickness and dash spacing, or disable visuals entirely.
* **Vehicle Freight Logistics**: pairing with the [Vehicle Loading Dock](https://mods.factorio.com/mod/vehicle-loading-dock) mod enables automated cargo logistics between outposts. Important note: loading docks only activate when a vehicle remains stationary on the dock for a few seconds. Therefore, the dock must be either the final destination of a movement order (not a pass-through queue waypoint), or in patrol mode, you must click LMB (while holding the remote) on the station's waypoint to assign a wait timer for loading and unloading.

---

### Aircraft and Helicopter Support
* **Helicopters ([HelicopterRevival](https://mods.factorio.com/mod/HelicopterRevival?from=search))**: fully supported!
* **Other mods with custom takeoff mechanics**: supporting each mod requires manual adaptation of its takeoff and landing mechanics. I plan to gradually add support for new mods - if you want support for a specific mod, be sure to request it in the discussions!

---

### Performance and Optimization
Passively, the mod creates virtually no background load. Short-term dips may only occur when dispatching large groups of vehicles (30+ vehicles). Over time, I will polish optimization to perfection.

---

### AI Used, but No AI Slop or Vibe-Coding
While the code is written with AI, I manually oversee all architecture, logic, and code quality. A tremendous amount of effort, time, and nerve went into this mod: countless physics tests, vehicle behavior debugging, and fine-tuning mechanics. I strive to make it perfect.

---

### Origin and Credits
This project is a fork of the original **AutoDrive** mod, heavily overhauled, redesigned, and improved across the board. A huge thank you to the original authors of AutoDrive for the great foundation and original idea!

---

### Safe Mod Removal / Disabling
You can remove or disable the mod at any time. However, if any vehicles are actively en route when the mod is disabled, an internal dummy driver will remain inside them, preventing you from entering or picking up the vehicle into your inventory. Therefore, it is recommended to stop all vehicles first before disabling or removing the mod.
