import os

# NOTE: godot-cpp isn't checked in yet -- add it as a submodule before
# this will build (same pattern as Aevoria Simulator's .gitmodules):
#   git submodule add -b 4.5 https://github.com/godotengine/godot-cpp.git godot-cpp
env = SConscript("godot-cpp/SConstruct")

env.Append(CPPPATH=["src"])

# Helga's own sources also see thirdparty/abep: the ABEP Ion Propulsion
# Simulator's headers (orbit, atmosphere, ABEP thrust, power and flight
# modes), vendored unchanged; see thirdparty/abep/README.md. A clone, so
# godot-cpp's own compile lines (and its build cache) stay as they were.
helga_env = env.Clone()
helga_env.Append(CPPPATH=["thirdparty/abep/include"])

sources = Glob("src/*.cpp")

output_dir = os.path.join(Dir("#").abspath, "godot", "bin")
if not os.path.exists(output_dir):
    os.makedirs(output_dir)

library = helga_env.SharedLibrary(
    target=os.path.join(output_dir, f"libhelgaflightsim{env['suffix']}{env['SHLIBSUFFIX']}"),
    source=sources,
)

Default(library)
