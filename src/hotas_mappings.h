#ifndef HELGA_HOTAS_MAPPINGS_H
#define HELGA_HOTAS_MAPPINGS_H

namespace godot {

// Must run before Godot starts SDL, its joystick library: call it from the
// extension's core-level initialization.
void install_hotas_mappings();

}

#endif // HELGA_HOTAS_MAPPINGS_H
