class_name HelgaRadioVoice
extends Node
## Speaks the radio calls with the computer's own text-to-speech voices: one
## for the controllers and another for Helga's pilot. Calls queue up as on a
## real frequency and pause with the game. With no English voice installed,
## the comms stay text only. Needs audio/general/text_to_speech in
## project.godot.

enum Speaker { CONTROLLER, PILOT }

const RATE := 1.1 ## a little brisk, like radio talk
## Only one voice installed: the pilot is told apart by pitch.
const SAME_VOICE_PILOT_PITCH := 0.8
const DIGIT_WORDS: Array[String] = [
	"zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "niner",
]

var volume := 80 ## 0..100
var _voices: Array[String] = ["", ""] ## voice id for each Speaker

func _ready() -> void:
	if not DisplayServer.has_feature(DisplayServer.FEATURE_TEXT_TO_SPEECH):
		return
	var english := DisplayServer.tts_get_voices_for_language("en")
	if english.is_empty():
		print("Radio voices: no English voice installed, comms are text only.")
		return
	_voices[Speaker.CONTROLLER] = english[0]
	_voices[Speaker.PILOT] = english[1] if english.size() > 1 else english[0]
	# For the log, to sort out "I hear nothing" reports.
	print("Radio voices: controller %s, pilot %s" % [_voices[0].get_file(), _voices[1].get_file()])

func is_available() -> bool:
	return _voices[Speaker.CONTROLLER] != ""

func voice_for(speaker: Speaker) -> String:
	return _voices[speaker]

## `base_pitch` tells one controller from another.
func say(line: String, speaker: Speaker, base_pitch := 1.0) -> void:
	if not is_available():
		return
	var pitch := base_pitch
	if speaker == Speaker.PILOT and _voices[Speaker.PILOT] == _voices[Speaker.CONTROLLER]:
		pitch = SAME_VOICE_PILOT_PITCH
	DisplayServer.tts_speak(spoken_form(line), _voices[speaker], volume, pitch, RATE)

## Radio phraseology says numbers digit by digit: "Runway 27" is spoken
## "Runway two seven".
static func spoken_form(line: String) -> String:
	var out := ""
	for i in line.length():
		var c := line[i]
		if c.is_valid_int():
			if out != "" and not out.ends_with(" "):
				out += " "
			out += DIGIT_WORDS[c.to_int()]
		elif c == "." and i > 0 and line[i - 1].is_valid_int() and line.substr(i + 1, 1).is_valid_int():
			out += " decimal"
		else:
			out += c
	return out

func _notification(what: int) -> void:
	if not is_available():
		return
	match what:
		NOTIFICATION_PAUSED:
			DisplayServer.tts_pause()
		NOTIFICATION_UNPAUSED:
			DisplayServer.tts_resume()
		NOTIFICATION_EXIT_TREE:
			# Don't carry on talking, or stay paused, after leaving the flight.
			# Resume first, so a paused voice is never the one being stopped.
			DisplayServer.tts_resume()
			DisplayServer.tts_stop()
