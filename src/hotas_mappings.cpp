// SDL mappings for the Thrustmaster T.16000M FCS stick and TWCS Throttle.
//
// Godot reads joysticks through SDL, and SDL ships "gamepad" mappings for
// both devices that pass on only some of their axes: the stick keeps roll
// and pitch but loses its twist rudder and base slider, and the throttle
// unit loses its main lever. Godot never sees the dropped axes. The
// mappings below replace the built-in ones and pass raw axes 0-5 straight
// through as Godot joypad axes 0-5 (4 and 5 are SDL "triggers", which
// Godot reports as 0..1 instead of -1..1). Buttons keep their built-in
// assignments. SDL reads extra mappings from the SDL_GAMECONTROLLERCONFIG
// environment variable when it starts.
//
// godot/scripts/hotas_input.gd says which axis does what.

#include "hotas_mappings.h"

#include <string>

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#endif

namespace godot {

namespace {

// USB vendor 044F (Thrustmaster), products B10A (T.16000M) and B687 (TWCS).
const char *HOTAS_MAPPINGS =
        "030000004f0400000ab1000000000000,Helga T.16000M,"
        "leftx:a0,lefty:a1,rightx:a2,righty:a3,"
        "a:b0,b:b1,x:b2,y:b3,back:b12,guide:b11,start:b10,leftshoulder:b4,rightshoulder:b6,"
        "lefttrigger:b9,righttrigger:b7,dpup:h0.1,dpright:h0.2,dpdown:h0.4,dpleft:h0.8,"
        "platform:Windows,\n"
        "030000004f04000087b6000000000000,Helga TWCS Throttle,"
        "leftx:a0,lefty:a1,rightx:a2,righty:a3,lefttrigger:a4,righttrigger:a5,"
        "leftstick:b5,dpup:b6,dpright:b7,dpdown:b8,dpleft:b9,"
        "platform:Windows,";

} // namespace

void install_hotas_mappings() {
#ifdef _WIN32
    // Anything already in the variable (set by the player or by Steam) goes
    // last, so SDL lets it override ours.
    std::string value = HOTAS_MAPPINGS;
    const DWORD size = GetEnvironmentVariableA("SDL_GAMECONTROLLERCONFIG", nullptr, 0);
    if (size > 1) {
        std::string existing(size, '\0');
        const DWORD copied = GetEnvironmentVariableA("SDL_GAMECONTROLLERCONFIG", &existing[0], size);
        existing.resize(copied);
        value += "\n" + existing;
    }
    SetEnvironmentVariableA("SDL_GAMECONTROLLERCONFIG", value.c_str());
#else
    // The axis numbers above are the Windows ones; other systems number
    // these devices differently, so leave SDL's own mappings alone.
    (void)HOTAS_MAPPINGS;
#endif
}

} // namespace godot
