#include "audio_controller.h"
#include "aerodynamics.h"
#include "propulsion.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/object.hpp>
#include <godot_cpp/core/memory.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>

#include <algorithm>
#include <cmath>

using namespace godot;

namespace {
constexpr float TWO_PI = 6.283185307179586f;
constexpr double SEA_LEVEL_AIR_DENSITY = 1.225; // kg/m^3

// Overall engine loudness, set by measuring the game's mix: about -33 dB
// at idle, -21 dB at 80% throttle and -13 dB with the afterburner lit.
constexpr float ENGINE_GAIN = 0.65f;
constexpr float SPOOL_UP_S = 1.2f;   // turbines trail the throttle
constexpr float SPOOL_DOWN_S = 1.8f;

// Per-sample coefficient of a one-pole low-pass at cutoff_hz.
float low_pass(float cutoff_hz, float mix_rate) {
    return 1.0f - std::exp(-TWO_PI * cutoff_hz / mix_rate);
}

// Per-sample coefficient that closes on a target with this time constant.
float approach(float seconds, float mix_rate) {
    return 1.0f - std::exp(-1.0f / (seconds * mix_rate));
}

void advance(float &phase, float frequency_hz, float mix_rate) {
    phase += TWO_PI * frequency_hz / mix_rate;
    if (phase > TWO_PI) phase -= TWO_PI;
}

// The audio thread mixes a playback once more after its player is stopped or
// freed, as a short fade-out. A generator playback reaches its
// AudioStreamGenerator through a plain pointer, not a reference, so when the
// player held the only reference, freeing the flight scene destroyed the
// generator while that last mix still read it, and the game could crash
// (going back to the main menu, for one). So each playback keeps a reference
// to its own stream; the stream is released when the audio server finally
// lets the playback go.
void keep_stream_with_playback(AudioStreamPlayer *player) {
    Ref<AudioStreamPlayback> playback = player->get_stream_playback();
    if (playback.is_valid()) {
        playback->set_meta("helga_stream", player->get_stream());
    }
}
}

HelgaAudioController::HelgaAudioController() {}

HelgaAudioController::~HelgaAudioController() {}

void HelgaAudioController::find_siblings() {
    Node *parent = get_parent();
    if (parent == nullptr) {
        return;
    }
    for (int i = 0; i < parent->get_child_count(); i++) {
        Node *child = parent->get_child(i);
        if (aerodynamics == nullptr) {
            aerodynamics = Object::cast_to<HelgaAerodynamics>(child);
        }
        if (propulsion == nullptr) {
            propulsion = Object::cast_to<HelgaPropulsion>(child);
        }
    }
}

void HelgaAudioController::_ready() {
    find_siblings();

    Ref<AudioStreamGenerator> wind_gen;
    wind_gen.instantiate();
    wind_gen->set_mix_rate(mix_rate);
    wind_gen->set_buffer_length(0.3);

    wind_player = memnew(AudioStreamPlayer);
    add_child(wind_player);
    wind_player->set_stream(wind_gen);
    wind_player->set_volume_db(-80.0);
    wind_player->play();
    keep_stream_with_playback(wind_player);

    Ref<AudioStreamGenerator> engine_gen;
    engine_gen.instantiate();
    engine_gen->set_mix_rate(mix_rate);
    engine_gen->set_buffer_length(0.3);

    engine_player = memnew(AudioStreamPlayer);
    add_child(engine_player);
    engine_player->set_stream(engine_gen);
    engine_player->play(); // its loudness is set sample by sample
    keep_stream_with_playback(engine_player);
}

float HelgaAudioController::next_noise() {
    // xorshift32 -- fast, self-contained, no external noise library needed
    // (same self-contained-procedural-generation philosophy as Aevoria
    // Simulator's noise-based texture generator).
    noise_state ^= noise_state << 13;
    noise_state ^= noise_state >> 17;
    noise_state ^= noise_state << 5;
    return (static_cast<float>(noise_state) / static_cast<float>(UINT32_MAX)) * 2.0f - 1.0f;
}

void HelgaAudioController::fill_wind_buffer(int frames) {
    double airspeed = aerodynamics != nullptr ? aerodynamics->get_airspeed() : 0.0;
    // Cutoff rises with airspeed: a low rumble at low speed, a brighter
    // hiss at high speed, via a simple one-pole low-pass filter over
    // white noise.
    float cutoff = 0.02f + static_cast<float>(std::min(airspeed, 300.0) / 300.0) * 0.35f;

    PackedVector2Array buffer;
    buffer.resize(frames);
    for (int i = 0; i < frames; i++) {
        float white = next_noise();
        wind_filter_state += cutoff * (white - wind_filter_state);
        buffer[i] = Vector2(wind_filter_state, wind_filter_state);
    }
    if (wind_playback.is_valid()) {
        wind_playback->push_buffer(buffer);
    }
}

void HelgaAudioController::fill_engine_buffer(int frames) {
    const float rate = static_cast<float>(mix_rate);
    const float throttle = propulsion != nullptr ? static_cast<float>(propulsion->get_throttle()) : 0.0f;
    const bool lit = propulsion != nullptr && propulsion->is_afterburner_active();
    const double density = aerodynamics != nullptr ? aerodynamics->get_air_density() : SEA_LEVEL_AIR_DENSITY;
    // The jet needs air: 1 at sea level, fading toward 0 as it thins out.
    const float air = static_cast<float>(std::sqrt(std::min(std::max(density / SEA_LEVEL_AIR_DENSITY, 0.0), 1.0)));

    if (lit && !was_lit) {
        ignition = 1.0f;
    }
    was_lit = lit;

    const float spool_up = approach(SPOOL_UP_S, rate);
    const float spool_down = approach(SPOOL_DOWN_S, rate);
    const float light = approach(0.12f, rate);
    const float flame_out = approach(0.35f, rate);
    const float ignition_decay = 1.0f - approach(0.4f, rate);
    const float jet_cutoff = low_pass(250.0f + 1750.0f * spool, rate); // brighter as it spools
    const float floor_cutoff = low_pass(80.0f, rate);
    const float rocket_cutoff = low_pass(500.0f, rate);
    const float rumble_cutoff = low_pass(18.0f, rate);
    const float hiss_cutoff = low_pass(3000.0f, rate);
    const float hiss_floor_cutoff = low_pass(800.0f, rate);
    const float crack_decay = 1.0f - approach(0.002f, rate);
    const float cracks_per_sample = 45.0f / rate;

    PackedVector2Array buffer;
    buffer.resize(frames);
    for (int i = 0; i < frames; i++) {
        spool += (throttle - spool) * (throttle > spool ? spool_up : spool_down);
        afterburner += ((lit ? 1.0f : 0.0f) - afterburner) * (lit ? light : flame_out);
        ignition *= ignition_decay;

        // Jet: exhaust roar, turbine whine and fan buzz.
        jet_low += jet_cutoff * (next_noise() - jet_low);
        jet_floor += floor_cutoff * (jet_low - jet_floor);
        float roar = (jet_low - jet_floor) * (0.22f + 0.95f * spool * spool);

        advance(wobble_phase, 6.0f, rate);
        float whine_hz = (700.0f + 1900.0f * spool) * (1.0f + 0.004f * std::sin(wobble_phase));
        advance(whine_phase, whine_hz, rate);
        advance(whine_upper_phase, whine_hz * 1.52f, rate);
        float whine = (std::sin(whine_phase) + 0.4f * std::sin(whine_upper_phase)) * (0.028f + 0.03f * spool);

        advance(fan_phase, 140.0f + 340.0f * spool, rate);
        float fan = (std::sin(fan_phase) + 0.5f * std::sin(2.0f * fan_phase)) * (0.03f + 0.04f * spool);

        float jet = air * (roar + whine + fan);

        // Rocket: a deep, uneven roar with crackle and some hiss, for the
        // afterburner and for the thrust that is left in thin air.
        rocket_low += rocket_cutoff * (next_noise() - rocket_low);
        rocket_lower += rocket_cutoff * (rocket_low - rocket_lower);
        rumble += rumble_cutoff * (next_noise() - rumble);
        if (next_noise() > 1.0f - 2.0f * cracks_per_sample) {
            crack = next_noise();
        }
        crack *= crack_decay;
        hiss_low += hiss_cutoff * (next_noise() - hiss_low);
        hiss_floor += hiss_floor_cutoff * (hiss_low - hiss_floor);

        float rocket = rocket_lower * 3.5f * (1.0f + 9.0f * rumble) + 0.6f * crack + 0.3f * (hiss_low - hiss_floor);
        float rocket_level = std::max(afterburner, (1.0f - air) * spool);

        float sample = std::tanh(ENGINE_GAIN * (jet + rocket_level * rocket * (1.0f + 0.8f * ignition)));
        buffer[i] = Vector2(sample, sample);
    }
    if (engine_playback.is_valid()) {
        engine_playback->push_buffer(buffer);
    }
}

void HelgaAudioController::_process(double p_delta) {
    // Lazily acquire the generator playbacks -- get_stream_playback()
    // can return null for the first frame or two after play() until the
    // audio thread actually starts consuming the stream.
    if (wind_playback.is_null() && wind_player != nullptr) {
        Ref<AudioStreamPlayback> generic = wind_player->get_stream_playback();
        wind_playback = Ref<AudioStreamGeneratorPlayback>(Object::cast_to<AudioStreamGeneratorPlayback>(generic.ptr()));
        keep_stream_with_playback(wind_player); // in case it wasn't there yet in _ready()
    }
    if (engine_playback.is_null() && engine_player != nullptr) {
        Ref<AudioStreamPlayback> generic = engine_player->get_stream_playback();
        engine_playback = Ref<AudioStreamGeneratorPlayback>(Object::cast_to<AudioStreamGeneratorPlayback>(generic.ptr()));
        keep_stream_with_playback(engine_player);
    }

    double airspeed = aerodynamics != nullptr ? aerodynamics->get_airspeed() : 0.0;

    double wind_volume_db = -80.0 + std::min(airspeed, 300.0) / 300.0 * 74.0; // -80..-6 dB
    if (wind_player != nullptr) {
        wind_player->set_volume_db(wind_volume_db);
    }

    if (wind_playback.is_valid()) {
        int frames = wind_playback->get_frames_available();
        if (frames > 0) fill_wind_buffer(frames);
    }
    if (engine_playback.is_valid()) {
        int frames = engine_playback->get_frames_available();
        if (frames > 0) fill_engine_buffer(frames);
    }
}

void HelgaAudioController::_exit_tree() {
    // Explicitly release these Refs rather than relying on this object's
    // destructor running before Godot's own leak-check pass -- otherwise
    // AudioStreamGeneratorPlayback shows up as leaked at shutdown.
    wind_playback = Ref<AudioStreamGeneratorPlayback>();
    engine_playback = Ref<AudioStreamGeneratorPlayback>();
}

void HelgaAudioController::_bind_methods() {}
