class_name HelgaDebriefScreen
extends CanvasLayer
## Post-flight debrief -- a flight-test data summary (see
## docs/DESIGN.md's Data Collection section), not a score screen. Opens
## automatically once the flight computer reaches
## STATE_POST_LANDING_CHECK (see src/flight_computer.h), the natural
## "sortie complete" moment given this sim's single-sortie scope.
## process_mode is Always in the scene so Enter/the button still work
## while get_tree().paused freezes everything else, matching pause_menu.gd.

@export var flight_computer_path: NodePath
@export var telemetry_recorder_path: NodePath
@export var heat_sensors_path: NodePath

var flight_computer: HelgaFlightComputer
var telemetry_recorder: HelgaTelemetryRecorder
var heat_sensors: HelgaHeatSensors

func _ready() -> void:
	flight_computer = get_node_or_null(flight_computer_path) as HelgaFlightComputer
	telemetry_recorder = get_node_or_null(telemetry_recorder_path) as HelgaTelemetryRecorder
	heat_sensors = get_node_or_null(heat_sensors_path) as HelgaHeatSensors
	%Root.visible = false
	%DismissButton.pressed.connect(close)
	if flight_computer != null:
		flight_computer.state_changed.connect(_on_state_changed)

func _on_state_changed(_previous_state: int, current_state: int) -> void:
	# A mission has its own result card (mission_ui.gd).
	if current_state == HelgaFlightComputer.STATE_POST_LANDING_CHECK and HelgaMissionDirector.selected_id == "":
		open()

func _unhandled_input(event: InputEvent) -> void:
	if %Root.visible and event is InputEventKey and event.pressed and event.physical_keycode == KEY_ENTER:
		close()

func open() -> void:
	if telemetry_recorder != null:
		%MaxQLabel.text = "Max dynamic pressure     %6.0f Pa" % telemetry_recorder.max_dynamic_pressure_pa
		%HeatFluxLabel.text = "Peak reentry heat flux   %6.0f kW/m2" % (telemetry_recorder.peak_heat_flux_w_m2 / 1000.0)
		%GLoadLabel.text = "Max g-load               %6.2f g" % telemetry_recorder.max_g_load
		%CorridorLabel.text = "Max corridor deviation   %5.0f%%" % (telemetry_recorder.max_corridor_deviation * 100.0)
		%SinkRateLabel.text = "Touchdown sink rate      %6.2f m/s" % telemetry_recorder.touchdown_sink_rate_ms
	%PeakSkinLabel.visible = heat_sensors != null
	if heat_sensors != null:
		# The sensor that came nearest its material's limit.
		var peak := heat_sensors.nearest_limit_peak()
		%PeakSkinLabel.text = "Peak skin temperature    %6d °C  %s, %d%% of limit" % [roundi(peak.peak_c()), peak.id, roundi(peak.peak_fraction() * 100.0)]
	%Root.visible = true
	get_tree().paused = true

func close() -> void:
	%Root.visible = false
	get_tree().paused = false
