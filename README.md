# Project Helga (working title)

[![Version](https://img.shields.io/badge/Version-1.0.15--Alpha-blue?style=for-the-badge&logo=github)](https://github.com/Overby-Industries/helga-flight-sim/releases)
[![Play on itch.io](https://img.shields.io/badge/Play_on-itch.io-fa5c5c?style=for-the-badge&logo=itchdotio)](https://overby-industries.itch.io/project-helga-ssto-44-starlifter-ii-flight-simulator)

A large, deep **aerospace flight simulator** built around Overby
Industries' Starlifter II ("Helga") -- a real-aerodynamics SSTO. This is not a
rocket-part sandbox: there's no assembly. A handful of Starlifter II
prototypes already exist in-universe, and the player is a test pilot
flying a finished airframe through its full envelope -- preflight,
ATC-cleared taxi and departure, ascent to LEO, aerobraking reentry,
and a comms-cleared landing. Real flight dynamics -- lift, drag, angle
of attack, stall, spin -- are the entire point, closer in spirit to
DCS-grade flight modeling than to an arcade space-launch toy.

The vehicle and its systems (hybrid ABEP/MHD-Lorentz/ionic-liquid
propulsion, triple-redundant flight computer, fly-by-wire controls,
blended-wing-body airframe) are canon on the public site --
https://overbyindustries.space/aerospace and its Propulsion,
Operating Systems, Flight Controls, and Airframe subpages -- and
should be treated as source material for this sim, not reinvented.

It started as one of two small titles meant to help establish the
studio (the other is [Asteroid Miner](../asteroid-miner)). Since
December 2026 it's meant to be big instead: orbital flight mechanics make
it complex in itself, so it's built to scale, aiming at superb flying and
high-quality graphics, from the runway to orbit and back.

## Concept

- **Fly, don't build.** No assembly/part-sandbox -- Helga is already a
  complete prototype. The loop is one sortie: preflight checklist,
  ATC comms for taxi/departure/approach, ascent to LEO, orbital flight
  (station keeping with the ABEP units), reentry and aerobraking,
  landing, and a flight-test debrief.
- **A whole planet**: the horizon dips and curves as Helga climbs, and
  from orbit the Earth is a ball with a thin blue limb, under a sky with
  real atmospheric scattering and stars.
- **Real flight aerodynamics** through the full envelope -- lift,
  drag, angle of attack, stall, spin, all modeled for real.
- **Air traffic control**: Ground, Tower, Departure, Approach, ATIS and
  an orbital Overby Control, with authentic phraseology, a control tower
  you can look inside, and controllers who watch what you do.
- **Flight School and a flight-test programme**: lessons on the
  spacecraft's systems, then scored missions in five tiers, with awards,
  flight records and a logbook.
- **Reentry & aerobraking is the centerpiece**: a pilot-flown, high-AoA
  belly-first entry corridor using Helga's active thermal management,
  tuned as a genuine piloting skill rather than a cutscene.
- **Flight computer = C++ FSM**, using an integer-based extensible
  state architecture (closed core enum for certified baseline flight
  phases, `constexpr int` extended states for contingencies like
  aborts/go-arounds/holds) rather than a generic rocket-profile or
  compliance-style state machine. See `docs/DESIGN.md` for the full
  phase model.
- **Prototype flight-test framing** instead of a mining economy --
  short sorties that log flight-test-style telemetry (max Q, peak
  heat flux, g-load, touchdown sink rate) for a post-flight debrief.

Full design rationale, including what was cut from the original pitch
(assembly, the mining mission arc) and why, lives in `docs/DESIGN.md`.

## Tech stack

- **Godot 4**, GDScript for UI/mission flow.
- **C++ GDExtension** (this repo's `src/`) for the flight model
  (aerodynamics, physics integration) and the flight-computer FSM --
  the performance- and correctness-critical pieces, same split as
  Aevoria Simulator.
- Procedural surface/skin generation adapted from Aevoria Simulator's
  `ProceduralArtGenerator`, for visual consistency across both titles.
- Godot project lives under `godot/`, C++ source under `src/`.

## Status

Playable alpha. The airframe comes from XFLR5 geometry, with four
propulsion units (movable inlet spikes) on over-the-wing pylons like the
HondaJet's, retractable gear in wheel-well
bays, two teardrop cockpit windows and moving control surfaces (clamshell
flaperons, flaps, slats, spoilers and center tail), in a Shuttle-style
livery: white on top, black tiles underneath, carbon-carbon leading
edges. It flies from a
Thrustmaster T.16000M FCS stick and TWCS throttle or from the keyboard,
with an attitude indicator, compass and HSI on the HUD, jet and rocket
engine sound and spoken radio calls. It starts parked on the apron of an
airfield with a concrete Runway 27, a parallel taxiway, approach lights,
a PAPI and a windsock, and taxis out with nosewheel steering and wheel
brakes on tall landing gear. In scripted tests it taxis out, takes off,
reaches Mach 7, and flies an ILS approach to a landing. The preflight
checklist, ATC comms, reentry system, replay and debrief screen are in
the game, with 19 skin temperature sensors (nose, leading edges, inlet
lips, cockpit windows, underside and control surfaces) on a planform
display. The sky is a whole planet: the horizon curves with altitude,
the ground and its haze blend into the planet seen from high up, and the
stars show only above the limb. There are no cockpit instruments yet.
Orbits are real: gravity over a round Earth makes level flight at orbital
speed a Kepler orbit (a 300 km one keeps its 90.4 minute period), the air
thins into the 1976 standard's thermosphere and brings an orbit down at the
rate Overby Industries' ABEP Ion Propulsion Simulator gives, the ABEP units
become air-breathing ion thrusters that can hold it up (station keeping,
with that simulator's own flight modes, a solar array, and the heat
shield's ionic-liquid tank as the battery), and
X-15-style hydrogen-peroxide reaction jets turn the aircraft above the air.
A six-degree-of-freedom attitude ball sits beside the attitude indicator.
In orbit there's day and night: the sun is fixed among the stars, so it
rises and sets once round each orbit, and in the Earth's shadow the solar
array gives nothing and the battery (the ionic liquid of the heat shield,
in its tank near the bottom of the airframe) carries the aircraft until
sunrise. **Start in Orbit** on the main menu puts Helga straight into a
300 km orbit, to fly all that without the climb.

## Playing the download

Extract the whole zip first (right-click it, **Extract All**), then run
`HelgaFlightSim.exe` from the extracted folder. Opening the exe from
inside the zip unpacks only the exe, without the flight model.

## Missions, training and awards

**Flight School** on the main menu teaches the systems by flying them, in
seven lessons: cockpit and systems, ground handling and ATC, takeoff,
approach and landing, the reaction jets and 6DOF ball, station keeping and
power, and the deorbit burn.

**Flight Test Missions** are scored out of 100 on measured precision (rms
height and speed error, touchdown sink rate, periapsis error and so on),
less 10 for each ATC violation. A tier opens once all but one mission of
the tier before is complete:

| Tier | Missions |
|---|---|
| Acceptance | Taxi acceptance, first flight, precision landing |
| Envelope | Rejected takeoff, stabilised test points, steep turn, go-around |
| High speed | Supersonic dash, thermal survey, offset short-field landing |
| Space | Pointing accuracy, orbit raise, deorbit burn |
| Graduation | Hypersonic entry, the full sortie, degraded propulsion |

**Awards and Records** keeps 25 awards, the personal bests and a logbook
in `profile.json` in the game's user data folder.

## Radio and altimeter

**T** makes the call or readback that's due. **Tab** opens the radio menu:
ATIS, radio check, position and directions, MAYDAY, say again. ATIS gives
the information letter and the altimeter setting; set the knob with **[**
and **]**. The field pressure differs from flight to flight, and ALT reads
wrong until the setting matches (1 inHg is about 300 m). If you call
Ground without the ATIS, Ground gives you the setting. Above 25 km ALT
reads inertial height (INS). The camera cycle (**C**) includes the tower's
view of Helga and the inside of the cab.

## Flying it

You start parked at stand 1 on the apron. Complete the preflight
checklist, then press **T** to call Ground and **T** again to read back
the taxi clearance. Taxi along taxiway Alpha to the Alpha 1 holding
position at the end of Runway 27, steering with the stick twist (or
A/D), and stop short of the yellow hold-short lines with the brakes (the
trigger, or B). Report holding short to Tower with **T**. With final
clear, Tower clears you for takeoff straight away. Read the clearance
back with **T**, then line up, throttle up, and ease back at about
110-130 m/s. A readback you skip lapses after 20 s, so it never blocks
the next call: when a call is due, T makes it. Holding short at Alpha 2
gets you an intersection
departure. Alpha 3 to 5 leave too little runway, and Tower sends you on
to Alpha 1. Retract the
flaps after takeoff: with takeoff flaps out the aircraft tops out near
225 m/s, with landing flaps near 170, and with the stick let go the nose
keeps rising until it loops.

You take off on Runway 27, heading 270. To come back, follow the HSI: the
cyan needle points to the field, and on final the green needle shows the
runway centreline and the diamond on the right the 3 degree glide path.
On final, press **T** to report to Tower, and again to read back the
landing clearance. The PAPI left of the runway shows two white and two
red lights when you're on the glide path. With landing flaps, fly the
approach at about 92 m/s and start the flare early, around 15 m: even
full back stick raises the nose only a couple of degrees at that speed.

Above about 100 km the control surfaces have nothing to push on, and the
reaction jets take over from the same stick (in ascent, orbit and reentry,
below about 1 kPa of dynamic pressure): the stick sets a turn rate, and
letting go holds the attitude. A cue at the top of the HUD says when: it
tells you as the jets take over (J switches them off), asks for J if
they're off where you need them, and says when the air is thick enough for
the control surfaces again. The ball to the right of the attitude
indicator reads true in any attitude, with the green marker where you're
going. The flight computer reads ORBIT once you're above 100 km, level, at
90% of orbital speed or more; the HUD then shows the orbit (apoapsis,
periapsis, period) and station keeping. With the throttle at idle, station
keeping points the nose prograde and holds the orbit against drag with the
ABEP units, on the solar array and the battery; opening the throttle hands
the engines back to you. The SUN line counts down to the next sunset or
sunrise: in the Earth's shadow the array gives nothing, and station keeping
runs on the battery until the sun comes up over the limb. At night the
floodlights come on to light Helga up (**L** switches them between AUTO, ON
and OFF), with red and green navigation lights at the wingtips, strobes and
beacons. The battery is
the heat shield's ionic liquid, so station keeping leaves the last fifth of
it for reentry: the IL BATT line turns amber below that.

To come home, turn retrograde and burn: once the periapsis is below 120 km
and you're descending, the flight computer starts the reentry.
Below 120 km the entry law takes over and holds Helga belly-first, about
40 degrees nose up, to slow down high in the air (the HUD shows ENTRY with
the angle of attack and bank). Pull or push the stick for more or less
angle of attack, and roll to bank: the bank stays where you leave it. With
wings level it skips off the air a few times and takes a long while; banking
brings it down sooner. Below 1.2 km/s you have the aircraft back. Nothing
steers you to the runway yet.

To fly the jets, station keeping and the orbit's day and night without the
climb, choose **Start in Orbit** on the main menu. Helga starts 300 km up
over the airfield, heading east at orbital speed with the gear up, in
daylight with about 34 minutes to the first sunset. The jets are armed and
station keeping holds the orbit: let go of the stick and the nose swings
back to prograde, or press **K** to switch station keeping off, and the
jets hold the nose wherever you leave it. Bring the throttle lever to idle
before you start: the throttle takes the lever's position the first time
it moves, and in orbit any throttle is a burn. **Esc**, then **Main Menu**,
goes back to choose again.

| Control | T.16000M FCS and TWCS | Keyboard |
|---|---|---|
| Pitch and roll | Stick | Arrow keys |
| Yaw, and nosewheel steering | Stick twist | A / D |
| Wheel brakes | Stick trigger | B |
| Throttle | Throttle lever | W / S |
| Pitch trim | Stick hat (pull back for nose up) | none |

Keys: **F** flaps (up, takeoff, landing), **G** gear, **C** camera,
**T** radio (call, or read back), **H** skin temperature panel, **O**
autopilot, **K** station keeping, **J** reaction jets (RCS), **L**
floodlights, **R** record,
**P** replay, **Tab** radio menu, **[ ]** altimeter, **F12** joystick debug, **Esc** menu. Another joystick or gamepad flies pitch,
roll and yaw from its first three axes.

ATC calls and your readbacks are spoken aloud with your computer's own
text-to-speech voices.

## Getting started

1. `git submodule update --init` to pull in `godot-cpp` (already
   configured as a submodule on branch `4.5` in `.gitmodules`).
2. `scons` to build the GDExtension into `godot/bin/`.
3. Open `godot/project.godot` in Godot 4.7.

## Releasing

`powershell -File godot/deploy_to_itch.ps1` rebuilds the release
GDExtension, stamps the version this build will get (1.0.N, where N is
the itch.io build number), exports with Godot 4.7.2, checks that the
exported game starts cleanly, then publishes it to itch.io with butler
and checks that itch.io gave it that number. Add `-ExportOnly` to build
and check without publishing; that leaves the version alone. The
requirements are listed at the top of the script.
