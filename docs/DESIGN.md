# Design notes

## Vision

A small, focused **flight simulator**, not a rocket-part sandbox: one
real vehicle -- Overby Industries' Starlifter II ("Project Helga") --
flown by the player as a test pilot through its full envelope, with
true-to-life flight dynamics as the entire point. Think DCS-level
fidelity (real lift/drag/AoA, stall, spin, no arcade shortcuts) applied
to a hypersonic SSTO instead of a jet fighter.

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
5. **Orbital insertion & brief LEO ops** -- level off, insertion burn,
   a short on-orbit segment. This is a prototype test program, not a
   mission arc -- LEO ops are brief and may include simple data-
   collection objectives (station-keeping, a sensor pass) rather than
   cargo/mining tasks.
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
- The taxi call comes when the throttle first opens and the takeoff
  clearance when it passes 90%, so going straight to full throttle
  brings both back to back.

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
- **Dynamic weather and top-tier visuals are separate, additional
  work**: volumetric clouds/atmosphere for the terminal-area weather
  the approach/landing comms should react to, and a proper re-entry
  plasma/heating visual treatment for the aerobraking sequence. Plan
  on Godot's Forward+ renderer, volumetric fog/sky, and custom shaders
  for these -- not something the ported procedural-texture tool
  covers.
- **Weather for now is clear VFR** (`HelgaAtmosphere`): distance haze
  with `visibility_m` set to 70 km (a few thousand meters would make it
  IFR), kept off the sky so the horizon shows. There are no cloud layers.
  Past the 7 km near grid, `HelgaTerrain` draws coarse, visual-only
  ground out to about 38 km, with a vertex at every 800 m chunk corner and
  along the near grid's edge, so no gaps open. It is rebuilt as the grid
  moves, about 3 ms each time in the release build. The cameras draw to
  90 km, and the stars sit at 70 km, behind all terrain.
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
  the wing root; the nozzles are at the tail, station 20.4. The units ride
  partly sunk into the wing, so there are no intake louvers underneath.
- **Balance**: the center of mass is where the airframe balances with no
  aerodynamics, computed from its geometry as a solid of even density
  (`tools/airframe_balance.gd`): the model's body, wing (closed at its open
  roots) and elevator, plus the nacelles, spikes, webs and splitter plates.
  It is at station 4.41, height 0.20 m: 55% of the way back from the nose
  and 2.1 m aft of mid-length. Pinned on a single pivot with air and
  engines off, the aircraft stays level there. Longer nacelles move it aft
  only slightly (spike tips at station 6.5 would give 4.78). Rerun the tool
  and retune pitch if the model or nacelles change. The tool also gives the
  inertia of that solid at 44 t: pitch 4.36e6, yaw 4.88e6 and roll 6.0e5
  kg·m². The old placeholder collision box, which also gave the previous
  balance point (station 0.01), had less than half that roll inertia.
- **Afterburner**: lights above 85% throttle and stays lit while the
  throttle is there; the HUD shows A/B ON or OFF. The published design's
  power reserve is not modeled: it faded the afterburner out about 8
  seconds after full throttle. ABEP still weakens as the air thins, so
  full-throttle thrust falls with altitude.
- **Gear**: twin-wheel nose gear and four-wheel main bogies
  (`landing_gear.gd`) in wheel-well bays (`wheel_bay.gd`). The bays are
  cut from the imported model at load time, so a re-exported `.glb`
  keeps them as long as the belly stays about where it is. The wheels'
  lowest point is 3.2 m below the aircraft origin, so the tail clears the
  ground up to about 9.9 degrees of pitch.
- **Windscreens** (`windscreens.gd`): the wrap-around crescent from the
  front and side sketches, outlined as a front-view band and cut from
  the hull at load. Glass is dark from outside and nearly clear from
  inside; the cockpit camera sits at the left (pilot) seat. Outline and
  post positions are exported properties. No panel or seats yet.
- **Control surfaces** (`control_surfaces.gd`, after the pilot's sketch):
  cut from the wing at load, so they sit flush when stowed. Clamshell
  flaperons outboard of the nacelles do roll (25 degrees at full stick),
  the wing's share of pitch (10) and 20 degrees of flap droop, and for yaw
  the turning side's pair splits 35 degrees each way as a drag rudder.
  Plain flaps under the nacelles (35 degrees) and slats on the outer
  leading edge follow the flap lever. Two spoiler panels per wing, just
  ahead of the flaperons, rise 55 degrees. The center tail moves with
  pitch. In the aero model, flaps, slats (extra stall margin), flaperons
  and the drag rudder act through the two wing surfaces; raised spoilers
  cut their lift by 60% and add 0.12 drag coefficient. The drag rudder's
  coefficient (0.1, on the whole wing surface) is sized to the flaperons it
  opens. Flap drag grows with the square of the setting, so takeoff flaps
  cost far less than landing flaps. Slats and spoilers are placed by
  reading the sketch.
- **Weight on wheels** (`weight_on_wheels.gd`): one switch per gear leg,
  working only with the gear down and locked; it closes after 0.05 s of
  contact and opens after 0.3 s clear. "On the ground" means both main
  legs. The HUD shows it.
- **Ground spoilers** are automatic: they rise with weight on both mains,
  the throttle at idle and more than 25 m/s (a landing or rejected
  takeoff), and stow when the throttle opens, below 5 m/s, or after 2 s
  airborne. In scripted tests they stopped clean landings from bouncing.
- **Drag**: the aircraft body has Godot's default linear damping turned
  off, so only the aero model and wheel friction slow it. There are no
  wheel brakes: from 100 m/s, full flaps and the spoilers stop the roll in
  about 1.5 km, and without flaps it needs more than 3 km. The flat area
  reaches 2 km each way from the field.

## Takeoff and high-speed flight

- **Trim**: the wing's lift acts behind the center of mass, so the tail is
  set 5.5 degrees nose-up (`incidence_deg` on the tail surface). With the
  stick centered it holds level near 200 m/s clean, and close to level in
  the climb past Mach 5; faster, the nose rises, and slower, it sinks. With
  full flaps the centered stick holds level near 109 m/s, and level flight
  can be held down to about 90 m/s.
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
  170 m/s and landing flaps (F twice) near 110 m/s.
- **Roll and yaw**: at 200 m/s full stick rolls about 100 degrees per
  second and half stick about 30. The aero model has no fin, so above
  30 m/s the flight computer damps yaw with the drag rudders, from yaw
  rate and sideslip (`aircraft_control.gd`). Banked turns keep 1-2 degrees
  of sideslip, and full twist for 10 s at 200 m/s turns the nose about 20
  degrees.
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

## Data collection (flight-test framing)

Instead of a mining/resource economy, each sortie logs real
flight-test-style telemetry -- max dynamic pressure, peak heat flux
during reentry, g-load, corridor deviation during aerobraking, sink
rate at touchdown -- and surfaces it as a post-flight debrief. This is
narrative/feedback dressing (a prototype program collecting real
engineering data), not a gameplay economy, and should stay lightweight
enough that it doesn't turn into a second project.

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
- **Missing flight model**: opening the exe from inside the downloaded
  zip unpacks only the exe, without the extension library. The main menu
  checks that the library loaded and, if not, says to extract the zip
  instead of crashing on the way into the flight.
- **Attitude indicator** (`godot/scripts/attitude_indicator.gd`): at the
  bottom center of the HUD, with an artificial horizon, a pitch ladder
  every 5 degrees, a bank scale to 60 degrees, and pitch and bank in
  numbers. The re-entry panel sits to its right.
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
  looks only; the wheels roll on the terrain collision underneath. The
  aircraft starts at the middle, with 1.5 km ahead.
- **Windsock** (`windsock.gd`): on a mast 45 m left of the runway, ahead
  of the start. The sim has no wind (the tower calls it calm), so it hangs
  and stirs a little; it has no collision.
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

## Scope discipline

Small and shippable, on purpose:
- One vehicle, one flight model, one mission shape (preflight -> taxi
  -> depart -> ascend -> brief LEO ops -> reenter/aerobrake -> approach
  -> land -> debrief).
- Comms are a curated phrase set, not a full ATC sim.
- LEO ops and data collection are brief flavor, not a mission-design
  surface of their own.
- Resist scope creep back toward assembly, economy, or multi-vehicle
  play until this core loop is built and fun.
