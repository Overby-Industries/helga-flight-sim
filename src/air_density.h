#ifndef HELGA_AIR_DENSITY_H
#define HELGA_AIR_DENSITY_H

// Air density for the flight model, from the runway to orbit. One function,
// so HelgaAerodynamics, HelgaPropulsion and everything that reads them see
// the same air.
//
// Below 86 km it is Helga's own exponential atmosphere, rho0 * exp(-h / H)
// (HelgaAerodynamics' air_density_sea_level and atmosphere_scale_height:
// 1.225 kg/m^3 and 8,500 m), exactly as before. That is a fair fit low down
// and wrong high up: 2.6x the 1976 standard at 38 km, 7x at 86 km and
// 17x at 100 km, and at 300 km it gives 6e-16 kg/m^3 where the standard has
// 1.9e-11, so an orbit there would hardly decay at all.
//
// From 100 km up it is the U.S. Standard Atmosphere, 1976, as the vendored
// ABEP library tabulates it (abep/standard_atmosphere_1976.hpp: the printed
// table from 100 to 1000 km, log-linear between rows, with the library's
// exponential tail above 1000 km). One fixed profile, for moderate solar
// activity: real density at 300 km swings about 8x between solar minimum
// and maximum.
//
// From 86 to 100 km the two are blended in log(density) by a smoothstep, so
// density and its slope are continuous. The standard side of the blend is
// the table's first interval (100 to 101 km, scale height 5.65 km) carried
// down: at 86 km that gives 6.7e-6 kg/m^3 where the 1976 standard prints
// 6.96e-6, within 4%.
//
// The low model is unchanged below 86 km, so all flying below that is as it
// was. Whether to replace it with the 1976 standard all the way down (it is
// 2.6x too dense at 38 km, where Helga cruises at Mach 7) is a separate
// decision: it would change every high-altitude handling and heating result.

#include "abep/atmosphere.hpp"
#include "abep/standard_atmosphere_1976.hpp"

#include <algorithm>
#include <cmath>

namespace helga {
namespace air {

// Where Helga's exponential hands over to the 1976 standard, m.
constexpr double kThinAirStartM = 86000.0;
constexpr double kThinAirEndM = 100000.0;

// Mean free path at sea level, m (U.S. Standard Atmosphere 1976).
constexpr double kSeaLevelMeanFreePathM = 6.6332e-8;
constexpr double kSeaLevelDensity = 1.225;

inline double smoothstep01(double t) {
    t = t < 0.0 ? 0.0 : (t > 1.0 ? 1.0 : t);
    return t * t * (3.0 - 2.0 * t);
}

// 0 below kThinAirStartM, 1 above kThinAirEndM: how far into the thin air
// (the 1976 standard's thermosphere) an altitude is.
inline double thin_air_fraction(double altitude_m) {
    return smoothstep01((altitude_m - kThinAirStartM) / (kThinAirEndM - kThinAirStartM));
}

// The 1976 standard with the library's exponential tail above 1000 km. Built
// once (it copies the 401 rows).
inline const abep::DensityTable &standard_1976() {
    static const abep::DensityTable table = abep::ussa1976::density_table().with_exponential_tail();
    return table;
}

// The 1976 standard, with its first interval carried below 100 km.
inline double standard_1976_extended(double altitude_m) {
    const abep::DensityTable &table = standard_1976();
    const double bottom = table.min_altitude_m();
    if (altitude_m >= bottom) {
        return table.density(altitude_m);
    }
    static const double first_scale_height_m = [] {
        const abep::DensityTable &t = standard_1976();
        const double h0 = t.min_altitude_m();
        return 1000.0 / std::log(t.density(h0) / t.density(h0 + 1000.0));
    }();
    return table.density(bottom) * std::exp((bottom - altitude_m) / first_scale_height_m);
}

inline double exponential(double altitude_m, double sea_level_density, double scale_height_m) {
    return sea_level_density * std::exp(-std::max(altitude_m, 0.0) / scale_height_m);
}

// Air density at a geometric altitude, kg/m^3: the exponential below 86 km,
// the 1976 standard above 100 km, blended between (see the top of the file).
inline double density(double altitude_m, double sea_level_density, double scale_height_m) {
    if (!(altitude_m > kThinAirStartM)) {
        return exponential(altitude_m, sea_level_density, scale_height_m);
    }
    if (altitude_m >= kThinAirEndM) {
        return standard_1976().density(altitude_m);
    }
    const double w = thin_air_fraction(altitude_m);
    const double low = std::log(exponential(altitude_m, sea_level_density, scale_height_m));
    const double high = std::log(standard_1976_extended(altitude_m));
    return std::exp((1.0 - w) * low + w * high);
}

// Mean free path of the air, m, scaled from sea level by density alone. That
// takes the molecules' size and mass as constant; above about 100 km the air
// gets lighter (atomic oxygen) and the real path is up to twice this. It is
// only used to tell continuum from free-molecular flow, where a factor of two
// moves the boundary by a few kilometres.
inline double mean_free_path_m(double density_kg_m3) {
    if (!(density_kg_m3 > 0.0)) {
        return 1e30;
    }
    return kSeaLevelMeanFreePathM * kSeaLevelDensity / density_kg_m3;
}

// How free-molecular the flow is, 0 (continuum) to 1 (free-molecular), from
// the Knudsen number Kn = mean free path / length: the usual sine-squared
// bridge across 0.001 < Kn < 10,
//   w = sin^2( pi/8 * (3 + log10 Kn) ),
// which is 0 at Kn = 0.001, 0.5 at Kn = 0.1 and 1 at Kn = 10.
inline double free_molecular_fraction(double knudsen) {
    if (!(knudsen > 1e-3)) {
        return 0.0;
    }
    if (knudsen >= 10.0) {
        return 1.0;
    }
    const double s = std::sin(0.39269908169872414 * (3.0 + std::log10(knudsen)));
    return s * s;
}

} // namespace air
} // namespace helga

#endif // HELGA_AIR_DENSITY_H
