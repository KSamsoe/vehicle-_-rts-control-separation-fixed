# Vehicle -_- RTS Control: Smooth Vehicle Separation Fixed

A fork of the Factorio mod [Vehicle -_- RTS Control](https://mods.factorio.com/mod/vehicle-_-rts-control)
2.1.61 (MIT, by dorfl and Pi-C) in which vehicles keep apart while they drive. Its internal name
is `vehicle-_-rts-control-separation-fixed`.

The changes are offered back to the original: everything is in one new file and a handful of
small hooks (see "What the fork does instead"), and `git diff a1b2dd2` shows all of it.

The original advertises "Smooth Vehicle Separation (Aura)". In practice vehicles drive into each
other, get shoved apart by teleports, ram each other for damage, and can end up frozen on top of
one another. This fork replaces that with real traffic behaviour.

## What is in here

| Path | What |
| --- | --- |
| `vehicle-_-rts-control-separation-fixed/` | The mod. The first commit is upstream 2.1.61 untouched (in a folder then called `vehicle-_-rts-control/`), so `git diff a1b2dd2` shows every change. |
| `upstream/` | The upstream zip the first commit was unpacked from. |
| `harness/` | Headless test scenarios, runner, and result tables. |
| `dist/` | The built zip, ready for the mods folder. |
| `pictures/` | Tracks of six scenarios, original beside fork. |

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
"rescued" vehicles that were only driving slowly. It did the same to a follower standing still
beside its leader.

There is one map setting, **Vehicles avoid each other while driving** (on by default).

## Results

Fifteen scenarios, tanks unless noted, driven through the mod's own `give_order` remote call.
Unmodified 2.1.61 is the worst of three runs (it varies run to run; the fork does not). The fork
column was run against the built zip. Full tables are in `harness/results/`.

| Scenario | 2.1.61 | Fork |
| --- | --- | --- |
| 5 tanks to slots round a rock (the bug report video) | deadlock, 0/5 arrive, 1,124 rams, 665 ticks of teleporting | done in 6.3 s, no contact |
| 5 tanks to one point | deadlock, 1,373 rams | done in 10.6 s, parked round the point |
| 3 v 3 head on | 53.5 s, 58 rams | 6.1 s, no contact |
| 2 tanks past a parked one | fine | fine |
| 3 x 3 crossing | 36 rams | no contact |
| 5 tanks across a circle | 23.8 s, 1,141 ticks of teleporting | 6.2 s |
| 5 tanks regrouping at close quarters | deadlock, 1,304 rams | 3.3 s |
| 12 tanks, crossing formation | deadlock, 6/12 arrive, 2,084 rams | 10/12 arrive, 2 give up with "No space at target!", 16.7 s |
| 6 cars crossing | 24 rams | no contact |
| convoy of 5 | fine | identical |
| 2 v 2 head on in a walled corridor, one parked by the wall | deadlock, 733 rams, hulls overlapping | 4/4 arrive in 9.1 s, no wall touched |
| 2 tanks past a parked one between huge rocks | 1 ram | no contact, no rock touched |
| park against a rock and a wall, then leave | fine | fine |
| 15 v 15 in alternating lanes | deadlock, 0/30 arrive, 9,189 rams | all orders end in 29 s, 28/30 within 3 tiles of their slot |
| 3 tanks following the player | 5 rams, 104 ticks of teleporting | no contact, no teleports |

In all fifteen the fork has no hull overlap, no contact, no teleports, no ramming damage and
nothing driven into scenery, and hulls are never closer than 0.46 tiles.

## Pictures

`pictures/` has the tracks of six scenarios, original on the left and fork on the right, same
scale. Each line is one vehicle from its start (dot) to where it ended (hull outline, white dot
on the nose). Made with `harness/compare.py`.

![Five tanks sent to slots round a rock: original left, fork right](pictures/funnel.png)

![Three against three head on: original left, fork right](pictures/head_on.png)

- `funnel.png`: the scenario from the video. The saw-tooth lines on the left are vehicles being
  teleported sideways. On the right one tank (blue) takes a long way round.
- `head_on.png`, `corridor.png`: where the two groups meet, shoving on the left, swerves on the
  right.
- `twelve.png`: on the left the tanks stop in a heap short of their slots. On the right late
  arrivals loop round the outside of the block to get in, and two park short.
- `thirty.png`: two blocks of fifteen in lanes 3.5 tiles apart. Both builds drive straight
  through each other in the middle. At the far end the original stops nose to tail in the
  lane; the fork sorts itself into the block, late arrivals going round the outside.
- `same_point.png`: five tanks sent to one spot.

## Performance

Wall-clock time for the whole game update, median of five runs, with the harness measuring
nothing during the window (`harness/timing.py`, table in `harness/results/timing.txt`). "Idle" is
the same vehicles with no orders: 0.1 ms in both builds, so nearly all of each figure is the mod.

| Scenario | 2.1.61 | Fork | |
| --- | --- | --- | --- |
| 30 tanks driving in formation, nothing to avoid | 1.81 ms per tick | 2.61 ms | +44% |
| 60 tanks driving in formation | 3.54 ms | 5.35 ms | +51% |
| 15 v 15, first ten seconds | 2.18 ms | 2.60 ms | +19% |

Per driven vehicle that is about 0.06 ms a tick for the original and 0.09 ms for the fork, and
the fork's cost grows in step with the number of vehicles. A 60 UPS tick is 16.7 ms.

The first version of the fork was far worse (5.5 ms for 30 tanks, 16.6 ms for 60, growing with
the square of the count). Three things fixed it: each vehicle's position and heading are read
from the game once a tick and shared; the search for nearby vehicles is done once per surface
instead of once per vehicle; and a tank no longer plans round its own brakes, which need 35
tiles to stop it, so it watches about 20 tiles around itself instead of 50.

## Known limits, and what has not been tested

- **Nobody has watched it in the game yet.** Everything above is measured headless.
- **Orders were given through the remote call, not by a player.** A player's group order goes
  through the mod's formation and group-launch code, which these tests do not reach. The first
  thing to try in the game is the scenario from the video.
- **Oncoming traffic** is passed on hull width when it is driving straight past (courses
  within about 35 degrees of opposite), which needs lanes at least 3.2 tiles apart for tanks.
  Closer than that, or meeting at more of an angle, a vehicle still wants a full turning
  circle clear and swerves. An earlier version always did, and two columns in neighbouring
  lanes wove round each other.
- **Steering still makes small corrections.** Counting reversals of turn direction within four
  ticks, the fork is lower than 2.1.61 where 2.1.61 jams and higher where it does not: 62
  against 30 with twelve tanks, 238 against 0 with thirty (where upstream's tanks drive dead
  straight and then sit stuck). In the fork nearly all of it happens while tanks thread into
  a block that is already half parked. The teleport jitter is gone; whether a dense arrival
  looks wobbly is unverified by eye.
- **A slot in the middle of a block that is already parked** can be out of reach: the gap
  between two parked tanks is just wide enough, and a late arrival does not always find it. It
  then asks the mod's pathfinder, which wants two clear tiles either side and finds nothing,
  and the order ends with "No space at target!" (2 of 12 in the twelve-tank test).
- **In a dense arrival** some vehicles park a tile or two short of their exact slot rather than
  shuffle for it.
- **A vehicle wedged** against another, unable to turn or go forward, backs straight out if
  there is room behind it. If there is not, after a few seconds its order ends with "No space
  at target!".
- **Scenery.** A swerve checks the ground it is heading for when it starts and every ten ticks
  after, but braking only looks at vehicles. Steering still does not check a turn against rocks
  and buildings, as upstream does not: a hull turned into one is pinned until the mod's rescue
  pulls it off.
- **Convoy mode** gives a result identical to upstream, which shows it is not broken, not that
  separation does anything inside a convoy (members follow the convoy's own spacing).
- **Patrol** is untested.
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

`python harness/midorder.py` checks moving over from the original: it saves a game under
unmodified 2.1.61 while five tanks are jammed nose to nose in mid-order, loads it under the
fork, and sends them somewhere new. They back out of the jam and all five arrive (about 8 s,
no teleports; `harness/results/midorder.txt`). It runs a headless server on 127.0.0.1 for a
few seconds to make the save.

## Installing

Copy `dist/vehicle-_-rts-control-separation-fixed_2.1.6100.zip` into `%APPDATA%/Factorio/mods`,
then in the game's mod list switch the original Vehicle -_- RTS Control off and this one on.
The two define the same things and cannot be enabled together (the game will say so).

Moving a save over from the original:

- Vehicles, items, research and mod settings carry over: the fork defines the same prototypes
  and settings under the same names. The four companion mods carry on unchanged.
- Orders in progress do not. The game keeps each mod's own data under the mod's name, so the
  fork starts without the original's. Give the vehicles their orders again.
- Other mods that call the original's remote interface by name still work: the fork answers
  to `vehicle-_-rts-control` as well as to its own name.

The version is 2.1.6100 because it began as a drop-in replacement under the original's name
and had to outrank it. Under its own name any version would do.
