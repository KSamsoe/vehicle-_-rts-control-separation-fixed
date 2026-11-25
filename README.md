# Vehicle RTS Control: separation fork

A fork of the Factorio mod [Vehicle -_- RTS Control](https://mods.factorio.com/mod/vehicle-_-rts-control)
2.1.61 (MIT, by dorfl and Pi-C) in which vehicles keep apart while they drive.

The original advertises "Smooth Vehicle Separation (Aura)". In practice vehicles drive into each
other, get shoved apart by teleports, ram each other for damage, and can end up frozen on top of
one another. This fork replaces that with real traffic behaviour.

## What is in here

| Path | What |
| --- | --- |
| `vehicle-_-rts-control/` | The mod. First commit is upstream 2.1.61 untouched, so `git diff a1b2dd2 -- vehicle-_-rts-control` shows every change. |
| `upstream/` | The upstream zip the first commit was unpacked from. |
| `harness/` | Headless test scenarios, runner, and result tables. |
| `dist/` | The built zip, ready for the mods folder. |

## Why the original behaves the way it does

Measured with the harness, base game only (`harness/sep-harness/scenarios/engine`, `.../snap`):

1. **The game does not collision-check a script's change to a vehicle's heading or position.**
   `entity.orientation = x` and `entity.teleport()` both succeed straight into another hull.
2. **Two overlapping hulls cannot move at all.** A tank given speed while overlapping another
   moved 0.0 tiles in 35 ticks; a free one moved 6.7.
3. **Ramming is real.** A tank driving into a parked tank at 62 km/h stops dead and takes 657
   health off the parked one.
4. While a car is moving, the game snaps its heading to the nearest compass direction when it is
   within the prototype's `rotation_snap_angle` (3.6 degrees for the tank).

The mod steers by writing `orientation` directly, up to 14 degrees a tick, without looking at
what is beside the vehicle. So a vehicle turning next to another overlaps it (fact 1) and both
freeze (fact 2). The "aura" that is meant to separate vehicles only runs once a vehicle already
counts as stuck, it is switched off near the goal, for moving vehicles and for parked ones, and
when it does run it moves vehicles with `teleport()`. Nothing looks at other vehicles when
choosing a speed, so they ram first (fact 3).

## What the fork does instead

New module `scripts/driving/separation.lua`, called once per tick for each driven ground vehicle
before its speed and heading are chosen:

- **Keeps room to turn.** Each vehicle keeps its whole turning circle clear of other vehicles
  (of a parked vehicle's actual hull, of a moving vehicle's turning circle).
- **Steers round** parked vehicles and oncoming ones, picking the smallest change of heading
  that is clear and staying with it until it is past.
- **Follows** traffic going its way and **gives way** to crossing traffic, by speed rather than
  by swerving. Between two driven vehicles the higher unit number gives way.
- **Brakes** so it can stop short of whatever is ahead, including if the vehicle in front stops
  dead, and brakes hard rather than ram.
- **Parks beside** an occupied destination instead of pushing onto it.
- **Never turns a hull into a neighbour** (the check the game does not do).
- If swerving gets it nowhere it asks the mod's pathfinder for a new route, and if none comes
  the order ends with the mod's own "No space at target!" message instead of hanging.

Removed: the aura's teleport pushes and per-tick speed halving. The two teleports that remain
(obstacle rescue, departure nudge) are refused if they would end inside a vehicle or obstacle.
Fixed: stuck detection treated any vehicle slower than 0.1 tiles per tick as stationary, and
"rescued" vehicles that were only driving slowly.

There is one map setting, **Vehicles avoid each other while driving** (on by default).

## Results

Fifteen scenarios, tanks unless noted, driven through the mod's own `give_order` remote call.
Unmodified 2.1.61 is the worst of three runs (it varies run to run; the fork does not). The fork
column was run against the built zip. Full tables are in `harness/results/`.

| Scenario | 2.1.61 | Fork |
| --- | --- | --- |
| 5 tanks to slots round a rock (the bug report video) | deadlock, 0/5 arrive, 1,124 rams, 665 ticks of teleporting | done in 7.7 s, no contact |
| 5 tanks to one point | deadlock, 1,373 rams | done in 6.6 s, parked round the point |
| 3 v 3 head on | 53.5 s, 58 rams | 6.2 s, no contact |
| 2 tanks past a parked one | fine | fine |
| 3 x 3 crossing | 36 rams | no contact |
| 5 tanks across a circle | 23.8 s, 1,141 ticks of teleporting | 6.6 s |
| 5 tanks regrouping at close quarters | deadlock, 1,304 rams | 3.3 s |
| 12 tanks, crossing formation | deadlock, 6/12 arrive, 2,084 rams | 12/12 arrive, 16.8 s |
| 6 cars crossing | 24 rams | no contact |
| convoy of 5 | fine | identical |
| 2 v 2 head on in a walled corridor, one parked by the wall | deadlock, 733 rams, hulls overlapping | 4/4 arrive in 8.0 s, no wall touched |
| 2 tanks past a parked one between huge rocks | 1 ram | no contact, no rock touched |
| park against a rock and a wall, then leave | fine | fine |
| 15 v 15 head on | deadlock, 0/30 arrive, 9,189 rams | all orders end in 27 s, 29/30 within 3 tiles of their slot |
| 3 tanks following the player | 5 rams | no contact |

In the fourteen move-order scenarios the fork has no hull overlap, no contact, no teleports, no
ramming damage and nothing driven into scenery, and hulls are never closer than half a tile.
Cost per tick with thirty tanks is the same as upstream's within measurement.

## Known limits, and what has not been tested

- **Nobody has watched it in the game yet.** Everything above is measured headless.
- **Orders were given through the remote call, not by a player.** A player's group order goes
  through the mod's formation and group-launch code, which these tests do not reach. The first
  thing to try in the game is the scenario from the video.
- **Steering still makes small corrections.** Counting reversals of turn direction within four
  ticks, the fork is lower than 2.1.61 where 2.1.61 jams and higher where it does not: 42
  against 30 with twelve tanks, 340 against 0 with thirty (where upstream's tanks are not
  steering at all, they are stuck). The teleport jitter is gone; whether dense groups look
  wobbly is unverified by eye.
- **In a dense arrival** some vehicles park a tile or two short of their exact slot rather than
  shuffle for it.
- **A vehicle wedged** so that it can neither turn nor go forward does not back out by itself.
  After a few seconds its order ends with "No space at target!".
- **Scenery.** A swerve checks the ground it is heading for when it starts and every ten ticks
  after, but braking only looks at vehicles. Steering still does not check a turn against rocks
  and buildings, as upstream does not: a hull turned into one is pinned until the mod's rescue
  pulls it off.
- **Convoy mode** gives a result identical to upstream, which shows it is not broken, not that
  separation does anything inside a convoy (members follow the convoy's own spacing).
- **Follow mode**: followers keep apart, but the mod's own stuck rescue still slides one now and
  then (69 ticks against upstream's 104 in the test). **Patrol** is untested.
- **The setting, when off,** means no separation of any kind: the old pushes are removed, not
  kept as a fallback.
- Only ground cars and tanks take part. Spidertrons and aircraft are left alone, as upstream.

## Running the tests

```bash
python harness/suite.py fork --wide --cases funnel same_point head_on parked crossing circle regroup big cars convoy corridor rocks hug thirty follow
```

`harness/run.py` starts Factorio with `--test-scenario` in an isolated instance under
`.instance/` with its own config and mods folder. It copies the four companion mods from your
mods folder and writes nothing to `%APPDATA%/Factorio`. Each run takes a couple of seconds and
opens no window. (Steam will show you as in the game while one runs.)

`harness/plot.py` draws a run's `trace_*.csv` as a PNG. `python harness/build.py` rebuilds the zip,
and `python harness/run.py dist sep --arg funnel` runs a scenario against it.

## Installing

Copy `dist/vehicle-_-rts-control_2.1.6100.zip` into `%APPDATA%/Factorio/mods`. It keeps the
upstream mod name, so saves, settings and the companion mods carry on as before, and the high
version number wins over the upstream zip and stops the mod portal replacing it. To go back,
delete the zip.
