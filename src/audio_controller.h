#ifndef HELGA_AUDIO_CONTROLLER_H
#define HELGA_AUDIO_CONTROLLER_H

// HelgaAudioController -- procedural wind, jet and rocket sound.
//
// Both sounds are synthesized directly as PCM samples in C++ via Godot's
// AudioStreamGenerator, driven every frame by real flight parameters
// (airspeed and air density from HelgaAerodynamics, throttle and
// afterburner from HelgaPropulsion) rather than played back from
// pre-recorded loops -- no audio assets required. Recorded samples can be
// layered in later for extra fidelity; this only owns the procedural half.
//
// The engines sound like ordinary ones: a jet (exhaust roar, turbine
// whine and fan buzz, spooling up and down behind the throttle) while there
// is air to breathe, and a rocket (a deep roar with crackle) for the
// afterburner and as the air thins out.
//
// Expected scene layout: a child of the aircraft RigidBody3D, sibling to
// HelgaAerodynamics and HelgaPropulsion nodes (found automatically among
// its siblings). It reads them itself: when the throttle had to be handed
// to it, nothing did, and the engines were silent.
//
// Uses plain (non-positional) AudioStreamPlayers deliberately -- engine/
// wind sound is something the pilot hears regardless of which external
// camera is active, so it shouldn't attenuate with a chase/tracking
// camera's distance the way a 3D positional sound would.

#include <godot_cpp/classes/node.hpp>
#include <godot_cpp/classes/audio_stream_player.hpp>
#include <godot_cpp/classes/audio_stream_generator.hpp>
#include <godot_cpp/classes/audio_stream_generator_playback.hpp>

namespace godot {

class HelgaAerodynamics;
class HelgaPropulsion;

class HelgaAudioController : public Node {
    GDCLASS(HelgaAudioController, Node)

private:
    AudioStreamPlayer *wind_player = nullptr;
    AudioStreamPlayer *engine_player = nullptr;
    Ref<AudioStreamGeneratorPlayback> wind_playback;
    Ref<AudioStreamGeneratorPlayback> engine_playback;

    HelgaAerodynamics *aerodynamics = nullptr;
    HelgaPropulsion *propulsion = nullptr;

    double mix_rate = 44100.0;

    float wind_filter_state = 0.0f;
    uint32_t noise_state = 0x1234567u;

    // Engine sound state, advanced sample by sample.
    float spool = 0.0f;       // 0..1, trails the throttle like turbines do
    float afterburner = 0.0f; // 0..1, how far the afterburner is alight
    float ignition = 0.0f;    // brief extra kick as the afterburner lights
    bool was_lit = false;
    float jet_low = 0.0f;
    float jet_floor = 0.0f;
    float whine_phase = 0.0f;
    float whine_upper_phase = 0.0f;
    float fan_phase = 0.0f;
    float wobble_phase = 0.0f;
    float rocket_low = 0.0f;
    float rocket_lower = 0.0f;
    float rumble = 0.0f;
    float hiss_low = 0.0f;
    float hiss_floor = 0.0f;
    float crack = 0.0f;

    float next_noise();
    void fill_wind_buffer(int frames);
    void fill_engine_buffer(int frames);
    void find_siblings();

protected:
    static void _bind_methods();

public:
    HelgaAudioController();
    ~HelgaAudioController() override;

    void _ready() override;
    void _process(double p_delta) override;
    void _exit_tree() override;
};

}

#endif // HELGA_AUDIO_CONTROLLER_H
