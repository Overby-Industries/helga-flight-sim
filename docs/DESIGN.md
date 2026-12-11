# Design notes

## Vision

A large, deep **aerospace flight simulator**, built to scale, not a
rocket-part sandbox: one real vehicle -- Overby Industries' Starlifter II
("Project Helga") -- flown by the player as its test pilot through the
whole envelope, from the runway through hypersonic flight to orbit and
back. Think DCS-level fidelity (real lift/drag/AoA, stall, spin, no
arcade shortcuts) applied to a hypersonic SSTO instead of a jet fighter,
with orbital mechanics, a planet-scale world and high-quality graphics to
match. Every flight is a test: instrument it, measure it, change the
aircraft from what the numbers say, and fly it again.

Big on purpose. This used to say small and lightweight, like Asteroid
Miner. Orbital flight mechanics make the sim complex in itself, so since
2026-12-08 it's meant to grow into a large, beautiful project: superb
flying and high-quality graphics, both measured, the flying against
reference aircraft (the SR-71, the X-15, the Shuttle) and the visuals
against photographs.

Canon for the vehicle itself lives on the public site, not in this
repo -- treat these as source material:
- https://overbyindustries.space/aerospace (program overview)
- https://overbyindustries.space/aerospace/propulsion (hybrid ABEP /
  MHD-Lorentz / ionic-liquid afterburner / solar-wind propulsion)
- https://overbyindustries.space/aerospace/operating-systems
  (triple-redundant flight computer, sensor fusion, 1kHz control loop)
- https://overbyindustries.space/aerospace/flight-controls (fly-by-wire,
  dynamic control-surface mixing across the speed envelope)
- https://overbyindustries.space/aerospace/airframe (blended wing body,
  double-delta, high-AoA reentry posture, ionic-liquid thermal
  management)

## What we cut from the original pitch

- **No assembly/VAB.** The original pitch reused Aevoria Simulator's
  `PartDefinition`/`PartAssembler`/socket system to let the player
  build Helga. That's gone. In this game, a handful of Starlifter II
  prototypes already exist in-universe -- the player is a test pilot
  assigned to fly a finished airframe, not an engineer assembling one.
- **No mining economy.** The original "ferry asteroid miners to the
  belt" mission arc is out of scope. Missions are short **prototype
  flight-test sorties**, not logistics runs.
- **No multi-vehicle sandbox.** Still one vehicle, one flight model.

## Core loop

A single sortie, playable start to finish in one sitting:

1. **Preflight** -- systems checklist against Helga's actual avionics
   (confirm FC-A/FC-B/FC-C health, sensor fusion lock, propulsion
   controller status) before requesting taxi.
2. **Ground ops & comms** -- taxi clearance from ground, runway
   handoff to tower, departure clearance. Real phraseology, real
   readbacks.
3. **Takeoff & climb** -- conventional runway departure, becomes a
   climb-out under departure control.
4. **Cruise -> ascent** -- subsonic cruise through transonic/supersonic
   into the hypersonic upper-atmosphere transition, propulsion
   handoff from ABEP-dominant to MHD-Lorentz-boost-dominant per the
   real propulsion phase table.
5. **Orbital insertion & LEO ops** -- level off, insertion burn, then
   orbital flight for real: orbital mechanics, station keeping against
   the thin air's drag with Helga's ABEP units, and test objectives
   (station-keeping, a sensor pass) rather than cargo/mining tasks.
6. **Reentry & aerobraking** -- the centerpiece (see below).
7. **Approach & landing** -- comms-cleared approach, possibly through
   dynamic weather, to a conventional runway landing.
8. **Debrief** -- a flight-test data summary, not a score screen (see
   Data Collection below).

## Flight computer FSM

Do **not** reuse Aevoria Simulator's CUR compliance FSM (table-driven
transitions over compliance/governance axes) -- that pattern is fully
bespoke to legal/compliance logic and doesn't fit a flight computer.

Instead, Helga's flight computer follows the **integer-based
extensible FSM architecture** (see the separate FSM Concept & Reference
Guide and FSM Extensibility Guide -- the actual C++ implementation is
being built independently as a C++/FSM learning exercise, not authored
in this doc):

- A small, closed, compiler-checked **core enum** holds the certified
  baseline flight phases -- the states every sortie is guaranteed to
  pass through in order. For Helga that's phase-of-flight, not a
  generic rocket profile:
  `PREFLIGHT, TAXI, TAKEOFF, CLIMB, CRUISE, ASCENT, ORBIT, REENTRY,
  APPROACH, LANDING, FAULT`
  (`ASCENT` covers the upper-atmosphere transition through orbital
  insertion burn; there's no discrete "MECO" the way a staged rocket
  has one, since Helga's hybrid propulsion tapers/hands off rather
  than cutting off).
- The FSM's state variable is a plain `int`, not the enum type itself.
  New states discovered during development -- contingencies the core
  enum was never meant to enumerate -- get added as `constexpr int`
  values numbered past the enum's range, **without editing or
  recompiling the core enum**. Real GA/test-flight contingencies are
  natural fits here: `ABORT_TAKEOFF`, `GO_AROUND`, `HOLDING_PATTERN`,
  `DIVERT`, `SHALLOW_REENTRY_CONTINGENCY`, `POST_LANDING_SYSTEMS_CHECK`.
- `transitionTo()`, `onStateEntry()`, `onStateExit()` all take `int`
  so core and extended states share one pipeline; a `default:` case in
  the main dispatch always falls back to `FAULT` on an unrecognized
  state id.
- Every legal transition (from-state, condition, to-state) gets
  documented in a transition table as it's added, and every extended
  state needs at least one path to `FAULT`.
- Trade-off, explicitly accepted: the core enum keeps compiler
  switch-exhaustiveness checking for the certified baseline; the
  extended states trade that safety for the ability to add
  operationally-discovered contingencies without a recompile-and-
  reverify pass on the whole state machine.

This state machine is what departure/approach comms, mission scoring,
and the aerobraking sequence all key off of -- e.g. a tower clearance
only "counts" once the FSM is in `TAXI` with preflight complete; the
aerobraking minigame only arms once the FSM enters `REENTRY`.

Not everything that happens in a phase is a state of its own. Station
keeping and the reaction jets' attitude hold are modes *within* `ORBIT`
(see "Orbit, thin air, station keeping and reaction control"): they
switch on and off without changing the phase of flight, and the ORBIT ->
REENTRY transition needs a periapsis below the 120 km entry interface as
well as a descent, now that an eccentric orbit descends for half of
every revolution.

## ATC & comms

The player is a private pilot in real life -- comms should read as
authentic to someone who already knows real phraseology, not a
simplified guessing game:

- **Ground**: taxi clearance, routing, hold-short instructions.
- **Tower**: runway assignment, takeoff clearance, landing clearance.
- **Departure**: climb-out handoff, vectors/altitude assignments up
  through the upper-atmosphere transition.
- **Approach**: handoff back from orbital/reentry ops into the
  terminal area, sequencing, approach clearance.
- Real clearance/readback structure, but a **small, curated phrase
  set** -- this is not a full ATC simulator, just enough exchanges to
  make taxi-out, departure, and arrival feel like real flying instead
  of a menu.
- **Spoken** (`radio_voice.gd`): each call is read aloud by the
  computer's own text-to-speech voices (Windows' on Windows), one voice
  for the controllers and another for Helga's readback, which plays when
  T is pressed. Numbers are spoken digit by digit ("two seven"). Calls
  queue as on one frequency, pause with the game and stop on leaving the
  flight. With no English voice installed the comms are text only. The
  speech plays outside the game's audio mix, so there is no radio effect.
- **The departure** (`comms_controller.gd`) runs as at a towered field.
  Parked at stand 1 with the preflight checklist done, the pilot calls
  Ground (T) and is cleared to Runway 27 via Alpha and Alpha 1, to hold
  short. Stopped at the holding position, the pilot reports holding short,
  ready for departure (T). With final clear (the sim has no other
  traffic, so it always is), Tower clears the takeoff at once. Holding
  short at another connector, Tower clears an intersection departure where
  at least 1,500 m of Runway 27 is left ahead (Alpha 2, with 2,200 m). At
  Alpha 3 to 5 it sends Helga on to Alpha 1. Helga lifts off about 730 m
  down the runway. Each clearance is read back with T. If the pilot
  doesn't call, Ground clears the taxi once the aircraft moves, and Tower
  the takeoff once it rolls onto the runway or opens up to takeoff power,
  so the exchange can't get stuck.
- **A readback is made at once, or lapses.** A readback still owed 20 s
  after its clearance lapses as soon as a call falls due (ready for
  departure, or final), and T makes the call. Until 2026-12-08, holding
  short with Ground's taxi clearance never read back, T sent that
  readback instead. "... hold short Runway 27, Helga" sounds like the
  report, so the pilot waited, and Tower never answered. A fresh readback
  still comes first, as when Approach's instruction arrives with Helga
  already on final.
- **The arrival**: entering the approach, Approach says to expect the ILS
  Runway 27. Lined up inbound on the final approach course (inside the
  glideslope's 8 degree sector, tracking within 30 degrees of 270) and
  within 15 km of the threshold, the pilot reports final (T) and Tower
  clears the landing. Without a call, Tower clears it 3 km out, or in the
  flare at the latest. A go-around needs a fresh clearance. After the
  landing roll, Ground sends Helga back to stand 1 via Alpha.

### Full ATC, tower and altimeter (2026-12-10)

Asked for as "full air traffic controllers and a control tower", which
replaces the earlier "curated phrase set, not a full ATC sim" limit. It is
still a phrase set, with no other traffic, but ATC now covers the whole
flight and reacts to it:

- **Positions** (`comms_controller.gd` STATIONS): ATIS 127.85, Ground
  121.9, Tower 118.3, Departure 124.35, Approach 119.2 and Overby Control
  259.7, each with a controller and a voice pitch. Frequencies are
  labels: there is no radio to tune.
- **Watching the flight**: taxi speed over 18 m/s, gear not down within
  2.5 km of the threshold, and more than 0.7 degrees below the glide path
  draw a call. Entering the runway, taking off or landing without having
  called, taxiing too fast and taking off with the altimeter unset are
  recorded as violations, which flight-test missions mark down. The
  clearances still arrive by themselves, so nothing gets stuck.
- **A circuit landing** now moves the flight computer to the post-landing
  check (it never passes through APPROACH, so it didn't before), which
  gives the taxi-in call and the debrief.
- **Space**: Overby Control calls orbit, sunset, sunrise and the battery
  reserve, and goes silent in the plasma blackout above 25% of the heat
  limit.
- **Radio menu** (`radio_menu.gd`, Tab).
- **Altimeter** (`altimeter.gd`): the indicated height is the true height
  plus (setting - field pressure) x 304.8 m per inHg. The field pressure
  is random per flight (29.70 to 30.30). It is the instrument only; the
  air the aircraft flies in doesn't change.
- **Tower** (`control_tower.gd`): north of the apron's west end, 30 m cab
  with the controllers at their positions, beacon and radar, and two
  cameras. Looks only, no collision.

## Missions, training and awards

- `mission_library.gd` holds every lesson and mission as data (start,
  objectives, scored metrics, failure conditions);
  `mission_director.gd` runs one; `flight_monitor.gd` reads the aircraft
  once a tick and detects lift off, touchdown (sink rate from the last
  airborne tick) and hull strikes; `award_tracker.gd` and `profile.gd`
  keep awards, records and the logbook. All GDScript.
- Air starts are trimmed, measured level flight: 800 m and 150 m/s at
  3.2 degrees pitch, trim 0.25, throttle 20%; 5,000 m and 200 m/s at 3.1
  degrees, trim 0.2, throttle 25.5%.
- Scripted tests pass `-- --profile=<file>` so they don't write into the
  player's profile.

### Found while building the missions

- **Every deorbit ended in FAULT in space (fixed 2026-12-10).** The flight
  computer says REENTRY as soon as a lowered periapsis has the aircraft
  descending, still at 300 km, where the flight path is far under the 2
  degree "shallow" limit: SHALLOW 5 s later, FAULT 30 s after that.
  Arming at the 120 km interface would not have been enough (a 60 km
  periapsis crosses it at about 0.9 degrees), so the shallow check now arms
  below `shallow_check_altitude_m`, 60 km (`reentry_system.h`). Above it,
  climbing again while fast returns to ORBIT. Measured after: 36 minutes
  from the burn to 59 km with no warning, then thermal overload and FAULT
  at 54.6 km, which is the open item below.
- **No survivable orbital-speed entry (fixed 2026-12-11).** The pitch law
  stops near 10 degrees angle of attack, where Helga glided so well that it
  still had 7.7 km/s at 60 km and burned up. Chosen fix: more drag at high
  angle of attack, flying belly-first (below).

### The entry law (2026-12-11)

- `entry_law.gd` engages in a reentry below 120 km while still faster than
  3.5 km/s, so only a return from orbit gets it; ordinary flight and the
  55 km entry mission are unchanged. It holds 40 degrees angle of attack
  (stick: 28 to 52) and a bank about the flight path (roll stick, +/-90),
  and stands the reaction jets down.
- `HelgaAerodynamics.entry_trim` moves the surfaces' forces to the centre of
  mass (the flight computer trims their moments) and adds the 217 m^2 of
  lifting body the surface panels leave out, Newtonian Cn = 2 sin^2(alpha).
  Lift over drag is about 1.2 at 40 degrees.
- Simplification: the law's turning torque is not limited by dynamic
  pressure and uses no propellant.
- The shallow check is off while the law flies: its glide reaches 60 km
  nearly level at about 1.7 km/s. The nose comes down between 2.5 and
  1.3 km/s and the ordinary laws take back at 1.2 km/s, near 50 km.
- Scripted returns from 300 km (periapsis 60 or 20 km; stick neutral, full
  forward, or full back with 60 degrees of bank) all reached APPROACH at
  3 km with no thermal or shallow warning: peak heat 11 to 14% of the limit,
  peak about 3 g.
- Still open: with wings level it skips several times and takes about 70
  minutes from 120 km to 3 km; heating no longer threatens a return from
  orbit, so "too steep overheats" only applies to steeper starts; and
  nothing guides the entry back to the runway.

## Flight dynamics fidelity target

- Full 6DOF aerodynamics: lift, drag, angle of attack, stall, spin,
  all modeled for real -- comparable in spirit to DCS's flight
  modeling, not an arcade space-launch toy.
- Helga's actual aerodynamic quirks are gameplay, not flavor: the
  double-delta/cranked-leading-edge planform's high-AoA control
  authority, passive dihedral stability, and the fly-by-wire system's
  continuous blending of aerodynamic and thrust-vectored control
  across the speed envelope (per the Flight Controls page) should all
  be felt by the pilot, not hidden behind a flight-assist layer.
- **Reentry & aerobraking is the hardest, most impactful skill in the
  game.** Helga reenters belly-first at a controlled high AoA, using
  its lower surface as an active (ionic-liquid-managed) heat shield
  rather than a disposable ablative one. The player flies the entry
  corridor: too shallow and the vehicle skips out and has to try
  again; too steep and thermal loads exceed the shield's management
  capacity. This should be tuned as a genuine, replayable piloting
  challenge, not a scripted cutscene.

## Graphics & environment

- **Procedural surface generation**: port/adapt Aevoria Simulator's
  `ProceduralArtGenerator` (CPU-side, `FastNoiseLite` cellular-noise
  field posterized into a dark/base/highlight palette, baked once to
  an `ImageTexture`) for Helga's skin/material generation, so ship
  visuals stay consistent with the flagship title and any purchased
  skin "recipes" reproduce identically here. This is a texturing tool,
  not a renderer -- it doesn't by itself deliver the "top-tier
  graphics" bar.
- **High-quality graphics are core work now**, in custom shaders on
  Godot's Forward+ renderer: the planet and sky (below) came first. Still
  to come: volumetric clouds and dynamic weather for the terminal area
  (which the approach/landing comms should react to), reentry plasma and
  heating glow for the aerobraking sequence, day and night.
- **The planet and the sky** (`godot/shaders/planet_sky.gdshader` and
  `planet.gdshaderinc`, set up by `HelgaAtmosphere`): the sky is a shader
  that casts a ray from the camera for every pixel. The planet is a sphere
  of Earth's radius with its surface at y = 0 under the camera, so the
  horizon dips and curves with altitude (7 degrees down at 50 km, 20 at
  400 km) and from orbit the planet is a ball with a thin blue limb. Rays
  that reach it see the ground, the sea (with the sun's glint) and the
  clouds through the air; rays that miss it see the sky's scattered light,
  then the sun's disc and the stars, which therefore only ever show where
  the planet isn't.
- **The atmosphere**: single scattering by the air (Rayleigh) and haze
  (Mie), with exponential density (scale heights 8 km and 1.2 km), Earth's
  scattering coefficients, and the sunlight's path through the air from
  the Chapman function, so the sky darkens to black with altitude and long
  paths redden the light. Light scattered more than once is stood in for
  by brightening the scattered light by half. White balance follows the
  camera's altitude: the sunlight reaching the camera comes out white,
  matching the scene's white DirectionalLight3D, so on the runway the sun
  is a little yellow next to the sky, and from orbit the haze is pale blue
  over slightly warm ground. Sea-level visibility works out at about
  125 km, a clear day.
- **The ground's look** (`ground_albedo`): one map, shared by the planet
  and the terrain. Sea with a lighter shelf off the coasts, ice caps past
  about 60 degrees, deserts in the subtropical belts, grassland, farmland
  and woods in a patchwork, mountain ranges. It's laid out on the sim's
  flat world plane in true world metres (the floating origin passes its
  offset to the shaders as the global shader parameter
  `planet_world_offset`) and wrapped around the planet. Every pattern
  repeats after one circumference (40,030 km), so flying all the way
  round comes back over the same ground. The airfield sits at 35 degrees
  north, inland on a continent a few thousand kilometres across. Clouds
  appear on the far ground from 12 km up (fully by 30 km); near the
  airfield the weather stays clear VFR.
- **Terrain and planet together**: `HelgaTerrain` (relief and collision
  out to about 38 km, rebuilt as the grid moves, about 3 ms each time in
  the release build) draws with `terrain.gdshader`, which colours and
  hazes the ground exactly as the sky's planet does just beyond it, so
  there's no seam. Above 20 km it blends into the planet as the sky draws
  it, matching by 29 km, and hides at 30 km. The terrain alone covers the
  airfield: the flat 4 km ground plane that sat on top of it (and
  coincided with it, at y = 0) is gone. The sea lies flat in looks only:
  the collision terrain doesn't know about the sea yet.
- **Haze on everything else** (the aircraft, the airfield's buildings and
  markings): Godot's fog with aerial perspective, so its colour comes from
  the sky behind each object, and its density is the air's average between
  the camera's altitude and the ground, so it thins out as Helga climbs.
- **Stars** (in the sky shader): two layers of points on a cube-face grid,
  thousands in all, mostly faint, a few bright, tinted from bluish to
  orange, and a faint Milky Way. Each is a point about a pixel across at
  any zoom. A bright sky washes them out, so they appear from about 25 km
  up. The sky turns overhead as the aircraft travels round the planet, one
  turn per circumference, as in orbit.
- **The sun** is fixed among the stars (`src/sun.h`, see "Day and night"
  under "Orbit, thin air, station keeping and reaction control"). It starts
  where the scene's light is (30 degrees up, to the north-east) and moves
  across the sky as the aircraft goes round the planet: hardly at all in
  ordinary flight, once round per orbit, with sunsets, nights in the
  Earth's shadow and sunrises over the limb.
- **Cost**: on the development laptop's Intel Iris Xe at 1920x1200, 102 to
  114 FPS with vsync off from the runway to orbit, the same as the old flat
  sky (100 to 112). Two things got it there from a first 39 to 57:
  - the sky's costly part (20 samples of the air per pixel, the ground and
    clouds) runs in a half-resolution pass, and the full-resolution pass
    only adds the sun's disc and the stars, so those stay sharp;
  - the terrain works its colour, haze and sunlight out per vertex (every
    200 m near the aircraft, 800 m beyond), as its height colours always
    were. Per pixel, its two ground-colour lookups cost about 8 ms a frame.
  The reflection and ambient cubemap (256 per face, redrawn every frame
  because the sky moves with the camera) takes 8 samples, three octaves
  of ground, and no clouds, glint, sun's disc or stars.
- **Airframe visual pipeline**: the SSTO-44's hull started as a
  procedural C++ mesh (`HelgaAirframe`, see `src/airframe.h`) as a
  functional placeholder, but true visual realism (smooth compound
  curves, panel lines, proper materials) is a better fit for real
  modeling tools than hand-coded parametric geometry. Plan: wing/
  fuselage geometry built and aero-validated in XFLR5, refined and
  detailed in Blender, exported as glTF into `godot/models/`, and
  swapped in via `HelgaAirframeVisual` (`godot/scripts/
  airframe_visual.gd`) -- a thin wrapper that shows the procedural mesh
  until an `imported_model` PackedScene is assigned, then hides it in
  favor of the real one. The simulation code (aerodynamics/propulsion/
  gear/flight computer) never references the visual mesh directly, so
  this swap doesn't touch any of it. XFLR5's own wind-tunnel analysis
  on the real geometry is also a source of real Cl/Cd/stall data to
  replace `HelgaAeroSurface`'s currently-estimated tuning constants.

## Propulsion units, landing gear and windscreens

- **Four units, two per side**, each rated at a fictional 30,000 lbf
  (sea level, IL afterburner lit): 30% ABEP, 40% MHD-Lorentz, 30%
  afterburner. Whether real hardware could do this is an open question;
  the figure holds until real-world testing replaces it. Thrust lives in
  `src/propulsion.cpp`; nacelles, plumes, louvers and the movable inlet
  spikes in `godot/scripts/engine_nacelles.gd`. Spikes retract with Mach
  (1.6 to 5.0); **I** cycles auto / forward / aft for inspection. The spike
  tips sit at station 9.5 (meters aft of the model origin), halfway along
  the wing root; the nozzles are at the tail, station 20.4.
- **Over-the-wing mounting**, after the HondaJet: each unit rides above
  the wing on a short swept pylon (shorter where it meets the wing, which
  it does ahead of the plain flaps' hinge). The gap between a nacelle's
  underside and the wing's top skin is 0.38-0.79 m (1.2-2.6 ft) from the
  inlet back to the trailing edge, inside the pilot's 3 ft limit. The
  wing's top falls about 0.75 m toward the trailing edge there, so the
  nacelles are tilted 3.5 degrees nose-up to follow it; level ones would
  stand 1.2 m clear at the trailing edge. The pylons' feet are fitted to
  the wing model at load. There are no splitter plates and no louvers
  underneath. The aero model has no nacelle drag, so this moves only the
  balance (below), not the drag. The thrust line is still kept through the
  center of mass, as if the nozzles were vectored a few degrees, so power
  changes don't pitch the aircraft.
- **Balance**: the center of mass is where the airframe balances with no
  aerodynamics, computed from its geometry as a solid of even density
  (`tools/airframe_balance.gd`): the model's body, wing (closed at its open
  roots) and elevator, plus the nacelles, spikes, pylons and webs, placed
  as `engine_nacelles.gd` places them. It is at station 4.43, height 0.34
  m: 55% of the way back from the nose and 2.1 m aft of mid-length.
  Raising the nacelles onto pylons moved it 2 cm aft and 14 cm up, which
  left the pitch trim and takeoff unchanged in testing. Pinned on a single
  pivot with air and engines off, the aircraft stays level there. Longer
  nacelles move it aft only slightly (spike tips at station 6.5 would give
  4.80). Rerun the tool and retune pitch if the model or nacelles change.
  The tool also gives the inertia of that solid at 44 t: pitch 4.37e6, yaw
  4.89e6 and roll 6.1e5 kg·m². The old placeholder collision box, which also
  gave the previous balance point (station 0.01), had less than half that
  roll inertia.
- **Afterburner**: lights above 85% throttle and stays lit while the
  throttle is there; the HUD shows A/B ON or OFF. The published design's
  power reserve is not modeled: it faded the afterburner out about 8
  seconds after full throttle. ABEP still weakens as the air thins, so
  full-throttle thrust falls with altitude.
- **Gear**: twin-wheel nose gear and four-wheel main bogies
  (`landing_gear.gd`) in wheel-well bays (`wheel_bay.gd`). The bays are
  cut from the imported model at load time, so a re-exported `.glb`
  keeps them as long as the belly stays about where it is. The wheels'
  lowest point is 4.2 m below the aircraft origin, 1 m more than before,
  for landing in a crosswind with a wing held low. With full aileron in,
  the airframe clears the runway up to 13 degrees of pitch with the flaps
  up and 11.8 with landing flaps (7.9 and 6.5 on the old gear). At 6
  degrees of pitch the wing can be banked 11.8 degrees before anything
  but a wheel touches (7.3 before), and at 9 degrees 9.5 (the old gear
  allowed none). The balance point now stands 4.54 m up and 2.03 m inside
  the line from the nosewheel to either main wheel: an overturn angle of
  about 66 degrees, past the usual 63 degree guideline, so the nosewheel
  steering limits how hard the aircraft can turn (ground handling,
  below).
- **Cockpit windows** (`windscreens.gd`, after the pilot's sketches): two
  teardrops, one each side of the nose's centre line. Each is drawn in the
  front view: a broad, rounded front low and inboard (a flat bottom 0.38 m
  across at y 1.2, from x 0.36 to 0.74, with 9 cm corners, so the two
  fronts are 0.76 m apart), swelling to a 0.4 m round end high and
  outboard (centred at x 1.02, y 1.88), mirrored for the left, and
  projected onto the nose, which slopes up going aft. So from the side
  each reads as a swept teardrop from station -15.9 to -10.4, and from the
  front the pair look like eyes. The openings are cut from the hull at
  load and framed; the glass is dark from outside and nearly clear from
  inside. The cockpit camera, at the left (pilot) seat 0.7 m left of the
  centre line and 1.85 m up, looks straight ahead through the left window
  and out of the right one across the centre. The outline's numbers are
  exported properties. No panel or seats yet.
- **Livery** (`godot/shaders/livery.gdshaderinc`, `livery.gd`), after
  the Space Shuttle orbiter's thermal protection, and it matches where the
  heat sensors find the skin hottest. White on top: quilted blankets, with
  white tiles along the forward fuselage's sides. Black tiles underneath,
  up to a chine line along the fuselage that sweeps up over the chin, and
  over the top of the wing for 1.6 m behind its leading edge. Dark grey
  carbon-carbon on the nose cap and along the leading edges. Black tiles
  frame both windows. It's procedural and worked out in aircraft space, so
  it needs no UV maps and follows the model if it changes. Each moving
  panel is laid out from its rest pose (a stowed control surface, a closed
  gear door), so the pattern rides with it when it moves. Tile joints fade
  where a tile is only a few pixels across, so they never shimmer. The
  nacelles' cowls and pylons wear it; inlets, coils and nozzles stay bare
  metal.
- **Control surfaces** (`control_surfaces.gd`, after the pilot's sketch):
  cut from the wing at load, so they sit flush when stowed. Clamshell
  flaperons outboard of the nacelles do roll (25 degrees at full stick),
  the wing's share of pitch (10) and 20 degrees of flap droop, and for yaw
  the turning side's pair splits 35 degrees each way as a drag rudder.
  Plain flaps under the nacelles (35 degrees of travel) and slats on the
  outer leading edge follow the flap lever, which uses half that travel:
  landing flaps (F twice) are 17.5 degrees of plain flap, 10 of flaperon
  droop and the slats half out, and takeoff flaps (F once) half that
  again. With the whole travel the wing made its lift on the approach at
  a negative angle of attack, which held the tail close to its own stall,
  and a firm pull could stall the tail and drop the nose: a scripted
  approach at 90 m/s pitched down through 20 degrees with the stick held
  fully back. At half travel, full back stick takes the tail just to its
  stall and no further. Two spoiler panels per wing, just
  ahead of the flaperons, rise 55 degrees. The center tail moves with
  pitch. In the aero model, flaps, slats (extra stall margin), flaperons
  and the drag rudder act through the two wing surfaces; raised spoilers
  cut their lift by 60% and add 0.12 drag coefficient. The drag rudder's
  coefficient (0.1, on the whole wing surface) is sized to the flaperons it
  opens. Flap drag grows with the square of the setting, so takeoff flaps
  cost far less than landing flaps. Slats and spoilers are placed by
  reading the sketch.
- **Ground handling** (`ground_handling.gd`): to the physics engine the
  wheels are plain spheres, so this adds what tyres do. Each touching wheel
  grips sideways in proportion to its slip angle (0.12 of its load per
  degree, up to 0.8), on its share of the weight less what the wing is
  lifting. With the mains behind the balance point the aircraft tracks
  straight; on the nosewheel alone it swings round, as a real one does.
  Nosewheel steering comes from the rudder (stick twist, or A/D): up to
  55 degrees at walking pace, narrowing with speed so a full turn never
  asks for more than 2.5 m/s² sideways (24 degrees at 10 m/s, 2.9 at 30).
  In scripted tests, full twist and then a sudden full reversal at 5 to
  60 m/s, with or without the brakes, never lifted a wheel or touched the
  airframe down. Full twist at 5 m/s turns in a 20 m radius. Wheel brakes
  on the main gear (B, or the stick's trigger) have anti-skid, up to 0.45
  of the wheel load: a 10 m/s taxi stops within 20 m.
- **Weight on wheels** (`weight_on_wheels.gd`): one switch per gear leg,
  working only with the gear down and locked; it closes after 0.05 s of
  contact and opens after 0.3 s clear. "On the ground" means both main
  legs. The HUD shows it.
- **Ground spoilers** are automatic: they rise with weight on both mains,
  the throttle at idle and more than 25 m/s (a landing or rejected
  takeoff), and stow when the throttle opens, below 5 m/s, or after 2 s
  airborne. In scripted tests they stopped clean landings from bouncing.
- **Drag**: the aircraft body has Godot's default linear damping turned
  off, so only the aero model, the wheels and the brakes slow it. Without
  brakes, from 100 m/s, landing flaps and the spoilers slow the roll to
  20 m/s in about 2.1 km, and with the flaps up it takes 3 km. With the
  brakes, the scripted landing below came down from 90 m/s at touchdown
  to 5 m/s in 884 m and 20 s. The flat area reaches 2 km each way from
  the field.

## Takeoff and high-speed flight

- **Trim**: the wing's lift acts behind the center of mass, so the tail is
  set 5.5 degrees nose-up (`incidence_deg` on the tail surface). With the
  stick centered it holds level near 200 m/s clean, and close to level in
  the climb past Mach 5; faster, the nose rises, and slower, it sinks. With
  landing flaps and the gear down, holding level takes 43% back stick at
  108 m/s and 92% at 92 m/s.
- **Pitch trim**: the stick's hat moves the elevator command that a
  centered stick gives (pull the hat back for nose up), up to 60% of full
  elevator at 10% a second. Full stick either way is still full elevator
  and no more, so trim can't take the aircraft past the full-stick limits.
  In scripted tests, 42% nose-up trim held level hands-off at 130 m/s,
  and takeoff on full nose-up trim lifted off at 114 m/s with no tail
  strike. The HUD shows the setting, and the autopilot ignores it. There
  is no keyboard trim.
- **Flaps and speed**: at full power the clean aircraft passes 270 m/s
  within 30 s of brake release. Takeoff flaps (F once) hold it near
  225 m/s and landing flaps (F twice) near 170 m/s. Hands off at full
  power with takeoff flaps out, the nose climbs about 3 degrees a second
  once past the trim speed and goes over the top about 50 s after brake
  release, so retract them after takeoff. (With the old flap travel, drag
  held takeoff flaps near 170 m/s, below where that starts.)
- **Roll and yaw**: at 200 m/s full stick rolls about 100 degrees per
  second and half stick about 30. The aero model has no fin, so above
  30 m/s the flight computer damps yaw with the drag rudders, from yaw
  rate and sideslip (`aircraft_control.gd`). Banked turns keep 1-2 degrees
  of sideslip, and full twist for 10 s at 200 m/s turns the nose about 20
  degrees.
- **Landing**: a scripted pilot flying through the HOTAS input path
  held a 3 degree ILS approach with landing flaps at 92 m/s: pitch -0.5
  degrees, angle of attack 2.5, 31% throttle, and 75% back stick (the hat
  trims up to 60%). Flaring from 14 m with power on until 1.5 m, it
  touched down mains first at 90 m/s and +1.8 degrees, sinking 2.5 m/s
  (the debrief read 2.2 g), and lowered the nose 2.5 s later. Pitch
  authority is thin at landing speed: the flare took 94% back stick and
  raised the nose only 2.3 degrees.
- **Slowest level flight** (gear down, takeoff and pattern law, a
  scripted pilot holding height while the speed bleeds off): with
  landing flaps the stick passes 90% at 93 m/s and height can't be held
  below 86 m/s; with takeoff flaps 99 and 91 m/s; clean 106 and 98 m/s.
  It's the elevator that runs out, not the wing: full stick reaches only
  4 degrees angle of attack with landing flaps (8 clean), against a wing
  stall near 16. So the 92 m/s approach has only 6 m/s in hand, where
  airliners keep 23% over the stall. More elevator travel in pattern
  law, a bigger tail or a balance point further aft would all widen it.
- **Takeoff**: the main wheels sit 4.6 m aft of the center of mass; takeoff
  law moves the tail 0.275 rad and the wing elevons -0.06 at full stick.
  The ground-contact hull follows the airframe. In scripted tests, 30-100%
  stick lifted off at 109-141 m/s within 0.9 km with no tail strikes, even
  at full stick. With the stick centered it lifts off by itself near
  195 m/s.
- **Pitch law** (`pitch_law.gd`, shown on the HUD): takeoff law until a
  cruise climb is established (gear and flaps up, 300 m or more above the
  ground, 170 m/s or faster, climbing 5 m/s or more, pitch and bank within
  20 degrees, held 5 s), then flight law over 5 s. Flight law adds the full
  elevator travel progressively toward full stick, so switching doesn't move
  the nose around trim. Pattern law (the takeoff travel again) engages below
  600 m when within 15 km of the field at 190 m/s or less and not climbing,
  or with gear down or flaps out. A go-around that becomes a cruise climb
  returns to flight law; nose and main wheels on the ground reset to
  takeoff law. Full stick reaches about 10.5 degrees angle of attack in
  flight law and 8 in takeoff and pattern law.
- **Top speed**: Jolt's `max_linear_velocity` is 12,000 m/s (default 500).
  At full throttle, a test pilot holding about 18 kPa dynamic pressure
  passed Mach 5 at about 6 minutes and Mach 7 at about 8, at 43.4 km and
  495 km downrange. Up there a unit makes about 21,000 lbf, because ABEP
  has little air to work with. Mach uses the standard-atmosphere speed of
  sound.
- **Stability**: above density x airspeed = 250 the aero forces are
  sub-stepped. Without that, dives back into dense air blew up numerically.
- **Floating origin** (`floating_origin.gd`): the world re-centers on the
  aircraft every 4 km (horizontal only, so y is still altitude). Anything
  that stores positions across frames must use `to_world()`.
- **Terrain collision** is one mesh for the whole grid. One body per tile
  snagged the wheels at tile seams and threw the nose around.
  `get_height_at()` gives the height of these triangles. It used to give
  the smooth noise between them, which on some hillsides made the
  below-ground safety reset catch a resting aircraft again and again.

## Orbit, thin air, station keeping and reaction control

Since 2026-12-08 Helga flies real orbits. A 300 km circular orbit holds its
altitude and keeps its Kepler period, an eccentric one follows the ABEP Ion
Propulsion Simulator's own propagator, drag brings an orbit down at the rate
that library's lifetime model gives, the ABEP units hold it up again, and
X-15-style reaction jets turn the aircraft where the air is too thin for
its control surfaces. Before this, Helga at orbital speed simply fell: put
at 300 km at 7,730 m/s it was down to 235 km two minutes later, sinking at
1,080 m/s, because gravity pulled straight down on a flat world and speed
along the ground relieved none of it.

The ABEP library (Overby Industries' own; Apache-2.0, header-only C++17) is
vendored unchanged under `thirdparty/abep/`: release 0.2.0, commit 9f207ed
(`thirdparty/abep/README.md`). Helga uses its constants and orbit elements,
its propagator (as the reference in tests), its 1976 standard atmosphere,
its ABEP thrust model, its power model and its flight-mode machine.

### Gravity over a round Earth (`src/gravity.h`)

The world stays flat, with y the altitude, and is read as the local-level
frame of a round Earth carried along under the aircraft. In that frame a
curved Earth adds two accelerations to gravity's mu / r^2 (r = R + h):

- up, v_h^2 / r, where v_h is the speed along the ground. This is what keeps
  an orbit up: at v_h = sqrt(mu / r) it equals gravity, and level flight is a
  circular orbit (`get_orbital_velocity_ms()`, which the ASCENT->ORBIT guard
  uses, is that speed).
- along the horizontal velocity, -v_h v_r / r, where v_r is the vertical
  speed: climbing trades speed for height as on a real orbit (angular
  momentum is conserved).

With gravity these are the two-body equations in polar form, so periods,
apoapses and periapses are a point-mass Earth's. mu is WGS 84's
3.986004418e14 m^3/s^2, the ABEP library's constant, and R the mean radius,
6,371 km, the sphere the sky shader draws. Surface gravity follows at
9.8203 m/s^2 (it was a round 9.81, 0.1% less). The new terms matter below
orbit too: at Mach 7 at 38.6 km, v_h^2 / r takes 8% off the weight, at
Mach 12 a fifth.

Left out for now: the Earth doesn't rotate (no Coriolis, no 465 m/s of free
speed at the equator, and the air stands still); no J2, Moon or Sun; x/z is
distance flown at altitude, so the ground under a high, fast aircraft
passes 4.5% too fast at 300 km; and attitude stays referenced to the
horizon, so an aircraft with no rate holds its pitch to the horizon round an
orbit (an orbiter's LVLH hold), where one holding still in inertial space
would see the horizon turn at v_h / r, 0.066 deg/s.

### 64-bit orbits in a 32-bit physics engine

Godot's physics (Jolt, in a single-precision build) keeps positions and
velocities in 32-bit floats. At 7.7 km/s a velocity changes in steps of
0.5 mm/s and at 300 km the altitude in steps of 3 cm, so a tick's worth of
orbital drag (about 1e-9 m/s) is rounded away entirely and a vertical speed
under 0.9 m/s never moves the aircraft at all. Flown by Jolt alone (32-bit,
first-order steps), a 300 x 511 km orbit drifted 5.7 km in altitude, 7.5 m/s
in speed and 23.6 km along the track from the true one within a revolution.

So above 30 km (`precise_above_m`) HelgaGravity carries the centre of mass's
altitude and velocity in 64 bits and integrates them itself, by RK4 over
each tick, from gravity, the two curved-world terms and the forces that
HelgaAerodynamics, HelgaPropulsion and HelgaReactionControl report applying,
then hands the result back to the body every tick; the body differs from it
by at most Jolt's last rounding. Rotation, and every force's moment, stay
Jolt's. Anything else that moves the aircraft (a script setting its
velocity, a teleport, a collision) shows up as a step those forces don't
explain, and the 64-bit state starts again from the body's: it is never a
second truth, only the body's own state carried more precisely. A new force
on the aircraft must report itself the same way, or above 30 km anything
under about 5 kN of it is lost to rounding. Scripts that start a flight in
orbit use `HelgaGravity.place()`, which sets the 64-bit state exactly: a
32-bit velocity is up to 0.25 mm/s off at 7.7 km/s, enough to make a
"circular" orbit 0.8 m eccentric.

### Thin air (`src/air_density.h`, `src/aerodynamics.h`)

The flight model's air was an exponential atmosphere, 1.225 kg/m^3 at sea
level with an 8,500 m scale height: fair low down, but 7x the 1976 standard
at 86 km, 17x at 100 km, and at 300 km 6e-16 kg/m^3 where the standard has
1.9e-11, 33,000 times as much, so an orbit would never have decayed. It is
unchanged below 86 km. Above 100 km the density is the U.S. Standard
Atmosphere 1976 as the ABEP library tabulates it (100 to 1000 km, log-linear
between the printed rows, an exponential tail above); between 86 and 100 km
the two blend in log(density), the standard side being the table's first
interval carried down (within 4% of the printed 86 km value). It is one
profile, for moderate solar activity: real density at 300 km swings about
8x between solar minimum and maximum, and the library's four solar-activity
profiles are there to bracket it later. Below 86 km the old model is still
2.6x the standard at 38 km, where Helga cruises at Mach 7; replacing it is a
separate decision, because it would change every high-altitude handling and
heating result.

Thin air isn't continuum air either. In low orbit a molecule crosses the
aircraft without meeting another and gives up its momentum when it hits; the
usual estimate is a drag coefficient of 2.2 on the area presented to the
flow (Romano et al. 2018, as the ABEP library uses it), with next to no
lift. The surfaces' continuum aerodynamics give a nose-first Helga a drag
area of about 5 m^2 in orbit; free-molecular flow gives 2.2 x 51.8 =
114 m^2, 22 times as much. So HelgaAerodynamics fades the surfaces' lift and
drag out, and a free-molecular drag in, with the Knudsen number (mean free
path over 10 m) across the usual sine-squared bridge: it starts at 92 km,
is half-way at 111 km and complete at 169 km, and below 92 km nothing
changed. The free-molecular drag acts at the centre of mass along the flow,
on the projected area of a box with Helga's measured silhouettes: 51.8 m^2
from ahead, 456.8 m^2 from above and 132.3 m^2 from the side (every visible
mesh rasterized, gear up). Each degree of angle of attack adds 8 m^2 of
planform: 15% more drag.

Flown at 300 km with drag on, the orbit loses 13.878 m of semi-major axis in
a revolution, against 13.878 m from the circular decay equation with the
drag the model reports; a lifetime of 184.4 days down to 120 km by that
equation. The ABEP library's own lifetime code, given Helga's numbers (44 t,
51.8 m^2, C_D 2.2; equatorial, J2 off, air not turning, as here) loses
13.91 m in its first orbit and comes down in 184.1 days (it measures
altitude from the equatorial radius, 7 km further out); from 250 km in
48 days, from 200 km in 8.4.

One more thing the orbit turned up: the "solar wind capture" in
HelgaPropulsion pushed 500 N wherever the air was thin, a steady
0.011 m/s^2 that in orbit is 60 m/s per revolution, raising a 300 km orbit by
about 100 km each time round. The solar wind doesn't reach inside the
magnetosphere, whose boundary stands about 10 Earth radii out on the sunward
side, so it is now zero below `magnetopause_altitude_m` (57,000 km).

### ABEP in thin air (`src/propulsion.h`)

Below 86 km the ABEP share is still the fictional atmospheric figure (30% of
the 30,000 lbf per unit, in proportion to the air's density). From 86 to
100 km it blends into what an air-breathing electric thruster is in orbit,
`abep::IntakeThruster`: electrical power times a thrust density, or the air
the inlets collect times the exhaust velocity, whichever is less,

    F = min( tau * P , eta_c * rho * v * A_in * c_e )

with the four inlet lips (radius 0.90 m, 10.18 m^2 in all) as A_in and v the
speed into them along the nose. P comes from the aircraft's electrical bus:
the throttle times `abep_electric_power_max_w`, or what station keeping asks
for, and never more than the bus can give.

| Knob (HelgaPropulsion) | Default | Source |
|---|---|---|
| `abep_thrust_density_mn_per_kw` (tau) | 13.7 mN/kW | JAXA's air-breathing ion engine concept, as Romano et al. (2018) report it |
| `abep_capture_efficiency` (eta_c) | 0.46 | the same concept; studies range 0.35 to 0.90, all design assumptions, not measurements |
| `abep_exhaust_velocity_ms` (c_e) | 120 km/s | an open input: see below |
| `abep_intake_area_m2` (A_in) | 10.18 m^2 | the inlet lips (`engine_nacelles.gd`) |
| `abep_electric_power_max_w` | 30 kW | Helga's own sizing |

Whether the inlets can ever beat drag doesn't depend on altitude, since both
go with density: it needs eta_c * c_e above C_D v A_front / (2 A_in). Helga's
inlets are a fifth of its frontal area (the ABEP library's example intake is
twice its satellite's), so nose-first in low orbit that is 43 km/s: an
exhaust velocity of 94 km/s at JAXA's 46% capture. The default 120 km/s gives
the intake 28% more than the drag; at 13.7 mN/kW it implies a thruster
efficiency of 82%, more than flown gridded ion engines manage (about
60-70%), and unproven for an air-breathing one. With the library's own
example, 20 km/s, Helga's inlets collect a fifth of what the drag takes and
station keeping can only slow the decay. The engineering options, for
margin without the optimism: a dedicated ABEP intake (one as big as the
frontal area brings the need down to 8.5 km/s), a better capture (0.9 is one
study's assumption), or less frontal area.

### Station keeping (`src/station_keeping.h`)

An ORBIT-phase mode rather than a flight-computer state: it runs inside
ORBIT, switched with **K** (on by default), only with the throttle at idle.
Opening the throttle hands the engines to the pilot (MANUAL); closing it
holds the orbit wherever it then is. The mode machine is the ABEP library's
(`abep/flight.hpp`): SAFE, CHARGE, COAST, THRUST and FAULT, from the
battery's state of charge, sunlight, the air's density, the thruster's
temperature and a fault flag. Power is its `power.hpp`: a solar array and an
ideal battery, minus the bus load, which drops in SAFE and FAULT; a brownout
is a fault. Helga's battery is its heat shield: the ionic liquid in a tank
near the bottom of the airframe stores the energy as well as carrying the
reentry heat away. So whatever station keeping draws at night is charge the
heat shield won't have at reentry, and the mode machine's thrust-stop level
is that reserve: below 20% the ABEP stops and the tank only recharges (only
the bus, shed in SAFE, goes lower, and only without sun). The HUD's IL BATT
line turns amber below it. In THRUST the ABEP is asked for the thrust that holds the
orbit's semi-major axis (its mean radius) where it was when station keeping
took over,

    F = D + m mu (a_target - a) / (2 a^2 v T)

which cancels the drag D and takes out any error with time constant T. It
holds the mean radius, not the altitude, because thrust only changes the
orbit's energy; an eccentric orbit's altitude still swings. The reaction
jets meanwhile hold the nose prograde, which the ABEP's intake needs.

| Knob (HelgaStationKeeping) | Default | What it is |
|---|---|---|
| `hold_time_constant_s` (T) | 1800 s | how fast an error in the orbit is taken out |
| `solar_array_area_m2`, `solar_array_efficiency` | 60 m^2, 0.295 | 24.1 kW in sunlight (29.5%: Romano et al.'s beginning-of-life figure) |
| `bus_load_w`, `safe_load_w` | 5 kW, 1.5 kW | housekeeping, and what's left in SAFE and FAULT |
| `battery_capacity_wh`, `battery_initial_fraction` | 50 kWh, 1.0 | the heat shield's ionic-liquid tank as a battery: Helga's own sizing |
| `soc_safe_enter`, `soc_safe_exit` | 0.10, 0.30 | operating policy: the library's defaults |
| `soc_thrust_stop`, `soc_thrust_start` | 0.20, 0.50 | operating policy, the library's defaults; the stop level is the heat-shield reserve |
| `thrust_in_eclipse` | true | operating policy: thrust through the Earth's shadow on the battery (the library's default is false; see "Day and night") |
| `fault_hold_s` | 600 s | operating policy: the library's default |
| `manual_throttle` | 0.02 | throttle above which the pilot has the engines |

Flown at 300 km for a revolution with drag on, it held the semi-major axis
to 0.1 mm, in THRUST throughout: 65.233 mN of ABEP against 65.233 mN of
drag, at 4.76 kW (the ABEP library's own hold-power figure for the same
numbers: 4.757 kW, against an intake limit of 83.2 mN). Lower down it takes
15.2 kW at 250 km and 64 kW at 200 km, past the 30 kW the units take and the
24 kW the array gives. With a 20 m^2 array and a 2 kWh battery the mode
machine cycles: THRUST until the battery reaches 20% (55 min), CHARGE back
to 50% (12 min), THRUST again. Each CHARGE costs the orbit 1.8 m, and the
THRUST after it, held to the intake's 28% margin over the drag, wins back
only about 0.5 m: on that power budget the orbit slowly comes down (3.0 m
below the hold after one revolution).

### Day and night (`src/sun.h`)

The sun is fixed among the stars. The flat world is the local-level frame
of a round Earth carried along under the aircraft, and that frame turns
against the stars at (up x v_h) / r as the aircraft travels: once per
orbit in orbit, 1.3 degrees in ten minutes at 250 m/s. HelgaSun turns the
sun the other way, in 64 bits, every physics step, and points the scene's
light along it, so the sky shader's planet and terminator, the terrain and
the aircraft's own lighting all follow. On the ground nothing moves: the
Earth doesn't rotate in this sim, so there is no time of day beyond what
flying round it brings, and the airfield keeps its afternoon sun.

The Earth's shadow is the ABEP library's (`abep/eclipse.hpp`): a cylinder of
the Earth's radius behind it, with no penumbra. In it the solar array gives
nothing and the light goes out, faded over 20 km of depth into the shadow
(about 9 s in low orbit) so night doesn't fall in one frame. With the sun in
the orbit plane (beta 0) the shadow covers 40.4% of a 300 km orbit, 36.5 of
its 90.4 minutes, and 59.6% is daylight: the library's own run of the same
case gives 59.5% (its shadow is the equatorial radius, 7 km wider). The
HUD's SUN line shows sunlight or eclipse, the time to the next sunset or
sunrise, the beta angle and the shadowed share of the orbit.

Flown for two orbits at 300 km with the sun in the orbit plane, each night
lasted 2,191.6 s, 40.42% of the orbit, as the closed form gives; the first
sunset came at the second the HUD's countdown said, the sun was back within
0.001 degrees of where it started after the two orbits, and deep in the
shadow the light was out. With the library's own policy, no thrust in
eclipse, station keeping coasts through each night: the orbit sinks 5.6 m
in the dark, the intake-limited ABEP wins back only about a third of that
by day, and it comes down 3.9 m a revolution (13.9 m with no station keeping
at all). Thrusting through the night on the battery holds it to the
millimetre, and the ionic-liquid tank, which is the heat shield, falls only
to 88% by sunrise, far above its 20% reserve. So Helga thrusts in eclipse by
default (`thrust_in_eclipse` true, where the library's default is false).
The library's own figures for the case agree: holding 300 km takes 4.76 kW
all the way round, which needs 16.4 kW of array in sunlight; Helga's gives
24.1 kW.

### Lights (`godot/scripts/aircraft_lights.gd`)

On the night side nothing else lights Helga: from the chase camera it
disappeared, as the Shuttle did without its floodlights. It now carries the
usual lights, on positions measured from its own meshes (gear up):

- navigation lights, steady: red on the left wingtip, green on the right
  (at the tips' leading corners, x = +/-15.3 m, z = 17.2 m), white on the
  tail (z = 23.0 m);
- anti-collision strobes, white double flashes (60 ms, 140 ms apart, every
  1.2 s) at the wingtips' trailing corners and the tail, while airborne;
- red beacons on the spine just behind the cockpit and on the belly,
  flashing once a second;
- floodlights on the airframe: one on each fuselage shoulder shining out
  over its wing, and one on the tail shining forward along the spine and the
  nacelles, in warm white. In AUTO they come on in the Earth's shadow; L
  cycles AUTO, ON and OFF, and the HUD's LIGHTS line shows which.

Each lamp is a small unshaded bulb, so it shows as a point from far off,
with a light of its own that washes the skin around it. Checked headless
(19 checks): no strobes on the ground, the beacons once a second, 20 strobe
flashes in 12 s airborne, the floodlights on at local midnight and off at
noon in AUTO, and L's three modes.

### Reaction control (`src/reaction_control.h`)

Above about 100 km the control surfaces have nothing to push on, so without
jets Helga couldn't turn in orbit at all: not retrograde for a deorbit burn,
not nose-up for entry. Its reaction control system is laid out like the
X-15's ballistic control system: hydrogen-peroxide jets in the nose firing
up, down, left and right for pitch and yaw (3.8 kN each way), and up and
down at each wingtip for roll, fired as couples (400 N each). With
90% hydrogen peroxide over silver, 140 s of specific impulse, 600 kg in the
tank.

As on the X-15-3 with its MH-96, the pilot's own stick drives the jets,
blended in automatically: they're armed in ASCENT, ORBIT and the reentry
states while the dynamic pressure is below 1,000 Pa (about where the
Shuttle's pitch jets handed over to its elevons), so takeoff, cruise and
landing are exactly as before. Armed, the stick commands rate (5 deg/s in
pitch and yaw, 10 in roll at full deflection); let go, the jets null the
rates and hold the attitude, within half a degree; with station keeping
engaged the hold is prograde, wings level. In those phases the engine's
default angular damping also fades out with the dynamic pressure, so in
vacuum a rotation keeps going until the jets stop it. **J** is the master
switch.

Flown in orbit: 1.02 deg/s^2 of pitch from the nose jets and exactly the
commanded 5 deg/s; let go, rates nulled in 4.7 s and the attitude then held
to 0.02 deg; a yaw round to retrograde in 37 s on the stick; station keeping
swinging the nose back to prograde in 89 s; a 2 deg/s spin with the jets
off unchanged after 20 s. All of that took 139 kg of peroxide. Like the
X-15's, the nose jets aren't couples: each pushes the whole aircraft a
little as it turns it, and those manoeuvres moved the orbit's semi-major
axis by 705 m (0.4 m/s). Aft jets fired against the nose ones (as the
Shuttle's aft modules did) would make pitch and yaw pure torques too.

### The 6DOF attitude indicator (`godot/scripts/attitude_ball.gd`)

Beside the attitude indicator, an all-attitude ball like the Shuttle's ADI
or Apollo's FDAI: a whole sphere, so it reads true inverted, straight up or
down, or pointing back along the orbit. The ball is the local-vertical /
local-horizontal frame: equator on the horizon, poles straight up and down,
the 0 meridian prograde, yaw round the equator in tens of degrees (18 is
retrograde). Rotation: the ball itself, with roll, pitch and yaw rate
needles on its top, right and bottom edges, and the reaction jets' hold
errors inside the rim while they hold. Translation: the velocity marker
(prograde, or crossed for retrograde when the nose is turned away), the
orbit normal and anti-normal, and the velocity along the nose, right wing
and up (U, V, W) beneath it.

### The HUD in orbit

In ASCENT and ORBIT an orbit panel shows apoapsis and periapsis (amber once
the periapsis is below 120 km), period and eccentricity, station keeping's
mode and the altitude it holds, drag against the ABEP's thrust and power
(and which of the two limits it), the battery with its net power, and the
sun: daylight or eclipse, the time to the next sunset or sunrise, the beta
angle and the orbit's shadowed share. While armed, an RCS line shows the
jets' mode, the peroxide left and which jets are firing.

A cue at the top of the HUD says when to use J. Where the air is too thin
for the control surfaces (in ascent, orbit or reentry, below the jets'
1 kPa arming pressure) the jets are what turns the aircraft: as they take
over it says so, and that J switches them off (for 10 s); with them
switched off there it asks for J, in amber, for as long as it lasts; and
when the air is thick enough for the surfaces again it says they're back
(10 s). With the jets' tank empty it says there's no way to turn until the
air thickens.

### Start in Orbit (`godot/scripts/orbit_start.gd`)

The main menu's second button starts the flight in a circular 300 km orbit
instead of parked at stand 1. It's for flying the reaction jets, station
keeping and the orbit's day and night without the climb: from the runway
the jets only arm about 65 km up. The button sets a static flag,
`HelgaOrbitStart.requested`, and loads `main.tscn` the way Start Flight
does (which clears the flag). The `OrbitStart` node sits ahead of the
aircraft in the scene, so its `_ready` runs before the aircraft's nodes
start, before any physics step and before the first frame; the airfield
never shows. It sets:

- 300 km up over the airfield, heading east (the way a launch from there
  would go), at the circular speed;
- wings level and the nose along the velocity, the gear up with its doors
  shut (`HelgaLandingGear.stow_now()`), flaps up, throttle at idle;
- the flight computer in ORBIT;
- the pitch law in flight law (`HelgaPitchLaw.start_in_flight()`). The
  established cruise climb that normally selects it never happens on the
  way down from orbit, so without this the reentry would fly on the
  shorter takeoff travel;
- the exact 64-bit state, through `HelgaGravity.place()` on the first
  physics frame, before HelgaGravity's own first step;
- the sun 30 degrees from overhead, ahead in the orbit plane (beta 0): 60
  degrees up, about 34 minutes of day before the first sunset, then 37 of
  night.

The HUD, ATC, checklist and debrief need nothing of their own. They read
the flight computer, and ORBIT has no radio call. The jets arm at once (the
HUD's cue says so). Station keeping takes the orbit at idle throttle and
holds the nose prograde, and the stick turns the aircraft at the jets'
rates. The way home is the reentry the climb would have ended with: a
retrograde burn on the MHD-Lorentz units (about 4.8 m/s^2 in vacuum) until
the periapsis is below 120 km. The throttle can't surprise the start: SDL
reports the lever only once it moves, and until then the throttle stays at
idle.

### The flight computer and real orbits

ORBIT used to give way to REENTRY whenever the aircraft sank faster than
5 m/s. A real eccentric orbit sinks for half of every revolution (a 300 x
511 km one at up to 120 m/s), so the descent now also needs the periapsis,
or the aircraft, below the 120 km entry interface, the top of the reentry
profile. Flown: the 300 x 511 km orbit stayed in ORBIT all the way round,
and a 131 m/s retro burn putting the periapsis at 60 km gave REENTRY 30 s
later.

### Tests

`orbit_check.gd` (in the flight-test scripts) flies one case per headless
run: `phase=circular`, `ellipse`, `ellipse32` (Jolt alone, for comparison),
`decay`, `hold` and `power` (in constant sunlight), `eclipse` and
`eclipse_on`, `fsm` and `rcs`.

| Phase | Flown | Result |
|---|---|---|
| `circular` | 300 km, drag off, one revolution | altitude held to under a micrometre (the body within 0.3 mm of it); period 5,422.473 s, Kepler's 2 pi sqrt(r^3/mu) to the millisecond |
| `ellipse` | 300 x 511 km against `abep::propagate` (RK4, 1 s steps) | all the way round: altitude within 0.1 mm, speed within 0.1 mm/s, position along the track within a millimetre |
| `ellipse32` | the same by Jolt alone | 5.7 km off in altitude, 7.5 m/s in speed, 23.6 km along the track |
| `decay` | 300 km, drag on | 13.878 m of semi-major axis per revolution; 184.4 days to 120 km (the ABEP library: 13.91 m, 184.1 days) |
| `hold` | station keeping, drag on | semi-major axis held to 0.1 mm; 65.233 mN of ABEP against 65.233 mN of drag, at 4.76 kW |
| `power` | a 20 m^2 array and a 2 kWh battery | THRUST 67 min and CHARGE 23 min in the revolution; 3.0 m below the hold at the end |
| `fsm` | 300 x 511 km in ORBIT, then a 131 m/s retro burn | stays in ORBIT sinking at up to 120 m/s; REENTRY 30 s after the burn |
| `eclipse` | two orbits with day and night, no thrust in eclipse | 40.42% of each orbit in shadow, as the closed form gives; 3.9 m lower each revolution; the tank never below 94% |
| `eclipse_on` | the same, thrusting through the night | orbit held to the millimetre; the tank down to 88% by each sunrise |
| `rcs` | the jets in orbit | 1.02 deg/s^2 in pitch, 5 deg/s held, attitude held to 0.02 deg, round to retrograde in 37 s, back to prograde in 89 s, 139 kg; the ball reads P +40.1 and Y 184 |

The existing flight suite (18 tests, 167 checks) passes before and after.
Its biggest changes: the Mach 7 climb runs 300 m higher at 0.1 deg less
angle of attack (the curved-world relief), and a landing-flaps touchdown at
next to no sink came down at 1.2 m/s where it was -0.5, still without a
bounce.

`orbit_start_check.gd` starts the game the way Start in Orbit does, and
`menu_check.gd` goes through the menu itself: Start in Orbit, then Esc and
Main Menu, then Start Flight.

| Flown | Result |
|---|---|
| the start, before any physics step | 300 km up over the airfield, in ORBIT, gear stowed, flight law |
| the first step | centre of mass at 300,000.0000 m, 7,729.892 m/s (the circular speed) on 090, nose on prograde, wings level; apoapsis and periapsis 300,000.000 m; the sun 60.00 degrees up at beta 0, sunset in 2,067 s |
| three minutes hands off | apoapsis and periapsis still 300,000.000 m, 0 resyncs, nose on prograde, no jet propellant used, spoilers never moved, ATC silent |
| up arrow for 8 s, then let go | 5.00 deg/s on the nose jets, 27.7 degrees off prograde; back within a degree of it 26.6 s after letting go |
| K, then K again | station keeping off and the jets holding the attitude, then station keeping back and the nose prograde |
| Start Flight after it | parked at stand 1, PREFLIGHT, gear down, takeoff law, checklist up |

In a window with the HOTAS connected and left alone, the start held
300.0 x 300.0 km for 20 s on no jet propellant.

### Next

- The sky shader turns the stars and the planet by distance flown over R,
  where an orbit turns by distance over R + h: at 300 km its stars go round
  4.7% too fast, so the (correctly moving) sun drifts about 17 degrees
  against them per orbit. Feeding it HelgaGravity's downrange angle would
  fix that.
- The Earth's rotation (a time of day on the ground) and the sun's own
  drift of a degree a day.
- The TWCS throttle's thumb mini-stick as an X-15-style left-hand reaction
  control stick. Its axes need a guided check on the hardware first.
- RCS jet puffs and sound, a thruster temperature model for the ABEP, and
  the trade between X-15-style nose jets and Shuttle-style couples.
- The Earth's rotation, J2, and the ground under a high aircraft passing at
  v_h R / r.
- The standard atmosphere below 86 km, and temperatures (for Mach number and
  heating) above 47 km, where HelgaStandardAtmosphere holds 270.65 K.

## Data collection (flight-test framing)

Instead of a mining/resource economy, each sortie logs real
flight-test-style telemetry -- max dynamic pressure, peak heat flux
during reentry, g-load, corridor deviation during aerobraking, sink
rate at touchdown -- and surfaces it as a post-flight debrief. This is
narrative/feedback dressing (a prototype program collecting real
engineering data), not a gameplay economy, and should stay lightweight
enough that it doesn't turn into a second project.

The g-load is the felt acceleration averaged over 0.2 s, as a filtered
accelerometer reads it (`telemetry_recorder.gd`). The wheels have no
shock absorbers, so a touchdown stops the sink within one physics tick;
read tick by tick, an ordinary 2.5 m/s touchdown showed as 14 g. Averaged,
it reads 2.2 g.

## Thermal survey (heat sensors)

Nineteen skin temperature sensors (`heat_sensors.gd`) sit where
aerodynamic heating bites first, each over the skin material it would
have and that material's limit:

| Sensors | Where | Skin, limit |
|---|---|---|
| NOSE | nose cap, 0.3 m radius | ultra-high-temperature ceramic, 2000 C |
| INLET L/R | lips of the outer inlets, 3 cm radius | ultra-high-temperature ceramic, 2000 C |
| STRAKE L/R | inner leading edge, swept 67 degrees, 6 cm radius | coated carbon-carbon, 1650 C |
| WING LE L/R | outer leading edge on the slats, swept 45 degrees, 4 cm radius | coated carbon-carbon, 1650 C |
| BELLY FWD/AFT, WING LOWER L/R | underside (the heat shield) | heat shield, 1260 C |
| SPINE | top of the fuselage | nickel superalloy, 980 C |
| FLAPERON L/R, FLAP L/R, TAIL | control surfaces, just behind the hinge | nickel superalloy, 980 C |
| WINDOW L/R | middle of each cockpit window, facing the way its glass faces | fused-silica window, 800 C |

The windows' limit is for the outer pane's seals and frame and for
thermal stress; fused silica itself softens far hotter. Their sensors are
placed from the windows as built, so they follow the outline if it
changes.

- **Model**: each sensor is a patch of skin with a heat capacity per
  square metre, heated by the air and cooled by its own radiation:
  C dT/dt = h (T_aw - T) - n eps sigma (T^4 - T_air^4). The nose is a
  stagnation point (Sutton-Graves at speed, merged with the low-speed
  stagnation-point correlation); leading edges are swept cylinders whose
  effective sweep falls with angle of attack; everything else is a flat
  plate its running length behind its leading edge, laminar below a
  Reynolds number of about 3e5 and turbulent above 3e6, with Eckert's
  reference temperature, at the pressure the panel sees for how it meets
  the flow (linear theory or Newtonian windward, an expansion leeward).
  Control surfaces turn their panel with their deflection, and being thin
  they're heated and radiate on both faces. The tail's panel sits in the
  boundary layer grown along the fuselage. There's no conduction between
  sensors, no sun and no cooling system: the belly's active heat shield
  appears only as its material limit.
- **Air**: temperature from the International Standard Atmosphere
  (`standard_atmosphere.gd`, which also gives the HUD's Mach number),
  density from the flight model's exponential atmosphere. That atmosphere
  is about three times denser than standard at 38 km, so Helga's Mach 7
  climb runs at 31.8 kPa and heats more than the same Mach number would
  in standard air.
- **Checked against aircraft that flew it** (radiative equilibrium,
  standard air): an SR-71 at Mach 3.2 and 24 km comes out at 353 C at the
  nose and 252 C on the fuselage (flown: about 315 and 260); an X-15 at
  Mach 6.7 and 31 km, 8 degrees angle of attack, at 639 C on the underside
  (flown: about 650-700). Helga's window, as it faces the air, comes
  out at 276 C at Mach 3.2 and 24 km (the SR-71's windshield: about
  316).
- **Helga at Mach 7** (38.6 km, 31.8 kPa, 1 degree angle of attack, held
  15 minutes): the cockpit windows 778 C (97% of their limit, the least
  margin: they meet the air at about 13 degrees), inlet lips 1425 C,
  outer leading edges 1198 C (73% of their limit), nose 1187, strakes
  935, underside and control surfaces 450-550, spine 511. The aft belly runs a little hotter
  than the forward belly because its boundary layer is fully turbulent
  while the forward one is still transitional. A flaperon turned 10
  degrees into the flow runs 140 C hotter. At 10 degrees angle of attack
  the forward belly goes to 724 C and the spine down to 210.
- **Panel** (`heat_panel.gd`, lower left on the HUD; H shows or hides
  it): Helga's planform, nose up, with the control surfaces and nacelles,
  and each sensor as a dot (a diamond for the underside) coloured on a
  0-3000 C scale and labelled in degrees Celsius; it rings amber at 90%
  of a sensor's limit and flashes red past it. The control surfaces show
  their deflection in degrees and take their sensor's colour, the slats
  light up when out and the spoilers when raised. Above it: Mach, dynamic
  pressure and total temperature, the hottest sensor, the one with the
  least margin, and the peak this flight. The airframe and nacelle
  outlines are traced from the aircraft's own meshes at load (projected
  onto a 12 cm grid, about 0.2 s once a session), so the drawing follows
  the model if the airframe changes; the control surfaces come from
  `control_surfaces.gd`'s outlines. It takes the lower half of the left
  side but stays below the instrument column's full length, every line
  counted. So it keeps one size as the in-flight lines (orbital velocity,
  the jets) come and go, and the last of them never runs into its header
  (it did in orbit at 1920 x 1200).
- **Debrief**: the peak skin temperature, at the sensor that came nearest
  its limit, and how near.

## Controls, audio, and cinematics tooling

- **HOTAS input** (`godot/scripts/hotas_input.gd`): a Thrustmaster
  T.16000M FCS stick and TWCS Throttle, found by USB ID because Windows
  numbers them in either order. SDL's built-in mappings hide the stick's
  twist and the TWCS throttle lever, so `src/hotas_mappings.cpp` replaces
  them when the extension loads, before SDL starts. The axes were recorded
  from the hardware: stick roll, pitch (pull back for nose up) and twist
  rudder, and the TWCS lever for throttle. With no TWCS, the stick's base
  slider is the throttle. The throttle starts at idle until the lever
  first moves (SDL reads an untouched axis as mid-travel), and W/S adjust
  it while the lever is still. Roll and twist are softened around center
  (50% and 60% expo; full deflection still gives full control), and the
  twist has a 15% deadzone. The stick's hat trims pitch. The HUD's STICK
  line shows the pitch, roll and yaw the flight computer receives from the
  pilot (before trim), and warns when the throttle is connected but the
  stick is not. Other joysticks and gamepads fly pitch, roll and rudder
  from their first three axes; otherwise the keyboard does. F12 prints
  every joypad's axes and pressed buttons to the console and game log.
- **First-launch crash**: with an empty shader cache, Godot's own worker
  threads could corrupt the heap while compiling shaders on the first
  launch (2 of 7 first launches of the editor binary, 1 of 5 of the
  exported game). `project.godot` limits the worker pool to one thread
  (`threading/worker_pool/max_threads=1`): 15 of 15 first launches were
  then clean, at the same frame rate.
- **Missing flight model**: opening the exe from inside the downloaded
  zip unpacks only the exe, without the extension library. The main menu
  checks that the library loaded and, if not, says to extract the zip
  instead of crashing on the way into the flight.
- **Attitude indicator** (`godot/scripts/attitude_indicator.gd`): at the
  bottom center of the HUD, with an artificial horizon, a pitch ladder
  every 5 degrees, a bank scale to 60 degrees, and pitch and bank in
  numbers. The six-degree-of-freedom attitude ball sits to its right (see
  "The 6DOF attitude indicator"), and the re-entry and orbit panels beyond
  that.
- **Compass and HSI** (`compass_tape.gd`, `hsi.gd`, `navigation.gd`):
  the runway heading, -Z, reads 270, so it matches ATC's Runway 27 (+X is
  north). A heading strip sits above the attitude indicator, with a
  diamond toward the field. The HSI sits to its left: a heading-up card,
  the Runway 27 course arrow with an ILS-style localizer needle (2.5
  degrees full scale) and TO/FROM, a 3 degree glideslope on approach
  (within 30 km and 8 degrees of the centreline, 0.7 degrees full scale),
  and a needle, distance and bearing to the field (hidden within 100 m).
  There are no course or heading knobs.
- **Runway 27/09** (`runway.gd`): concrete, 3 km by 60 m, centred on the
  world origin, with the instruments' aiming point 300 m past each
  threshold. Slabs with joints, tyre marks, and white markings edged in
  black: numbers, threshold stripes, centreline, side stripes, aiming
  point and touchdown zone bars, all painted into one texture. It is
  looks only; the wheels roll on the terrain collision underneath. Helga
  starts parked at stand 1 on the apron, facing south.
- **Airfield** (`airport.gd`, built at load like the runway): taxiway
  Alpha runs parallel, 150 m north of the runway centreline, joined to it
  by connectors A1 (at the Runway 27 threshold) to A5, with A3 a
  60-degree high-speed exit. The apron with stand 1 lies north of Alpha
  near the 27 end, with a lead-in line and a stop bar. Taxiways are 23 m
  wide with shoulders, yellow edge lines and centrelines, enhanced
  centrelines and hold-short markings 76 m from the runway centreline,
  and red holding-position signs beside black location signs.
- **Airfield lights**: runway edge lights every 60 m (yellow over the
  last 600 m), green threshold and red end bars, centreline lights every
  15 m (alternating red and white over the last 900 m, red over the last
  300 m) and touchdown zone bars on 27. An ALSF-2 approach light system
  for 27: 24 barrettes 30 m apart out to 720 m, red side rows and two
  crossbars near the threshold, and sequenced flashers (the "rabbit") on
  the outer part. A PAPI left of the runway at the aiming point shows two
  white and two red on the 3 degree path (units set at 3.5, 3.17, 2.83 and
  2.5 degrees). Blue taxiway edge lights, and flashing runway guard lights
  at the holding positions. Lamps are camera-facing sprites in one
  MultiMesh, held to a minimum size on screen so they stay visible from
  kilometres out; each PAPI unit's colour is worked out per pixel from the
  eye's elevation.
- **Windsock** (`windsock.gd`): on a mast 80 m south of the runway, by
  the Runway 27 touchdown zone. The sim has no wind (the tower calls it
  calm), so it hangs and stirs a little; it has no collision.
- **Procedural audio** (`src/audio_controller.h/.cpp`,
  `HelgaAudioController`): wind and engine sound are synthesized directly
  as PCM samples in C++ via `AudioStreamGenerator`, driven every frame by
  airspeed, air density, throttle and the afterburner, with no audio
  assets. The wind is filtered noise whose cutoff rises with airspeed.
  The engines are an ordinary jet (exhaust roar, turbine whine and fan
  buzz, spooling over 1-2 s) that gives way to a rocket roar with crackle
  for the afterburner and as the air thins. Measured in the game's mix:
  about -33 dB at idle, -21 at 80% throttle and -13 with the afterburner.
  The controller reads propulsion itself; before, nothing handed it the
  throttle and the engines were silent. Each generator playback keeps its
  own stream alive: Godot mixes a playback once more after its player is
  freed, and a generator playback only holds a plain pointer to its
  stream, so without this, reloading the flight scene could crash.
- **Cameras** (`godot/scripts/camera_rig.gd`,
  `godot/scripts/ground_tracking_camera.gd`): a switchable rig (default
  key: C) cycling chase / cockpit / ground-tracking views. The ground
  tracking camera continuously looks at the aircraft and zooms its FOV
  to keep it a roughly constant apparent size as distance changes --
  like a real launch tracking telescope, wide at liftoff and
  progressively more telephoto through ascent, orbit, and reentry. It's
  a cinematic camera, not an optical simulation: it keeps "tracking"
  even at distances a real ground telescope couldn't actually resolve,
  which is the point for replay cinematography.
- **Mission recording & replay** (`src/flight_recorder.h/.cpp`,
  `godot/scripts/replay_controller.gd`): records the aircraft's
  transform and control inputs every physics frame (R to toggle
  recording, P to play back), and can save/load a recording to disk.
  Replay works DCS/Tacview-style: the aircraft's physics freezes and
  its transform is driven directly from the recording, while every
  camera stays completely independent -- fly or switch cameras freely
  over a replayed flight and capture the result (e.g. with OBS) without
  the replay itself caring what's being looked at.

## Scope and ambition

Big, complex and beautiful, on purpose (since 2026-12-08; this section
used to read "small and shippable"):
- One vehicle, flown by its test pilot through the whole envelope:
  preflight -> taxi -> depart -> climb -> hypersonic ascent -> orbit ->
  reenter/aerobrake -> approach -> land -> debrief. Each flight is a test
  whose results drive engineering changes to the aircraft.
- Orbital flight is real flight: orbital mechanics, station keeping with
  Helga's ABEP units (drawing on Overby Industries' ABEP Ion Propulsion
  Simulator), day and night, and reentry as the centrepiece.
- High-quality graphics and superb flying are both goals, and both are
  measured: the flying against reference aircraft, the visuals against
  photographs.
- The size goes into depth, not breadth: ATC speaks from a phrase set
  with no other traffic, and assembly, economy and multi-vehicle play
  stay out (see "What we cut from the original pitch").
