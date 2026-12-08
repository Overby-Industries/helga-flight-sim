# ABEP: Ion Thrusters Simulator (vendored)

Header-only C++17 library, standard library only, by Overby Industries, under the Apache License 2.0 (`LICENSE` in this folder).

| | |
|---|---|
| Source | ABEP Ion Propulsion Simulator, <https://overby-industries.itch.io/ion-propulsion-simulator> |
| Release | 0.2.0 |
| Commit | `9f207edc8c288c37e1ddc08e60294d7230b4dc4d` ("Release 0.2.0") |
| Taken | 2026-12-08, with `git archive 9f207ed include/abep LICENSE` |
| Changes | None. Every file is exactly as committed. |

`SConstruct` puts `thirdparty/abep/include` on the include path, so code includes these as `#include "abep/orbit.hpp"`.

What Helga uses (see `docs/DESIGN.md`, "Orbit, thin air and station keeping"):

| Header | Used for |
|---|---|
| `orbit.hpp` | the gravitational parameter (via `constants.hpp`), orbit elements for the HUD, and `propagate` as the reference the orbit test compares against |
| `standard_atmosphere_1976.hpp`, `atmosphere.hpp` | air density from 100 to 1000 km |
| `thrust.hpp` | the ABEP share of thrust in thin air (`IntakeThruster`) |
| `power.hpp` | the solar array and the battery |
| `flight.hpp` | the station-keeping mode machine (SAFE, CHARGE, COAST, THRUST, FAULT) |

The library's own documentation (the model, its sources and its limits) is in its repository's `docs/` folder, not copied here.

To update: replace `include/` and `LICENSE` from a tagged release and change the commit above. Don't edit the headers here; change them upstream.
