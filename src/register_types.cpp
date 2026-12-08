#include "register_types.h"
#include "flight_computer.h"
#include "aero_surface.h"
#include "aerodynamics.h"
#include "audio_controller.h"
#include "flight_recorder.h"
#include "airframe.h"
#include "propulsion.h"
#include "reentry_system.h"
#include "gravity.h"
#include "station_keeping.h"
#include "reaction_control.h"
#include "sun.h"
#include "autopilot.h"
#include "terrain.h"
#include "atmosphere.h"
#include "hotas_mappings.h"

#include <gdextension_interface.h>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>

using namespace godot;

void initialize_helga_flight_sim_module(ModuleInitializationLevel p_level) {
    // Core level runs before Godot starts SDL, which reads these at startup.
    if (p_level == MODULE_INITIALIZATION_LEVEL_CORE) {
        install_hotas_mappings();
        return;
    }
    if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) return;

    ClassDB::register_class<HelgaFlightComputer>();
    ClassDB::register_class<HelgaAeroSurface>();
    ClassDB::register_class<HelgaAerodynamics>();
    ClassDB::register_class<HelgaAudioController>();
    ClassDB::register_class<HelgaFlightRecorder>();
    ClassDB::register_class<HelgaAirframe>();
    ClassDB::register_class<HelgaPropulsion>();
    ClassDB::register_class<HelgaReentrySystem>();
    ClassDB::register_class<HelgaGravity>();
    ClassDB::register_class<HelgaStationKeeping>();
    ClassDB::register_class<HelgaReactionControl>();
    ClassDB::register_class<HelgaSun>();
    ClassDB::register_class<HelgaAutopilot>();
    ClassDB::register_class<HelgaTerrain>();
    ClassDB::register_class<HelgaAtmosphere>();
}

void uninitialize_helga_flight_sim_module(ModuleInitializationLevel p_level) {
    if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) return;
}

extern "C" {

GDExtensionBool GDE_EXPORT gdextension_init(
    GDExtensionInterfaceGetProcAddress p_get_proc_address,
    GDExtensionClassLibraryPtr p_library,
    GDExtensionInitialization *r_initialization
) {
    godot::GDExtensionBinding::InitObject init_obj(p_get_proc_address, p_library, r_initialization);

    init_obj.register_initializer(initialize_helga_flight_sim_module);
    init_obj.register_terminator(uninitialize_helga_flight_sim_module);
    init_obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_CORE);

    return init_obj.init();
}

}
