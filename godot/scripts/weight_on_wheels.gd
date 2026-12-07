class_name HelgaWeightOnWheels
extends Node
## Weight-on-wheels (squat) switches, one per gear leg. A switch closes when
## its wheel presses on the ground, and opens only after the wheel has been
## clear for a moment, so bumps on the rollout don't make it flicker. A leg
## that isn't down and locked always reads open.
##
## "On the ground" means weight on both main gear legs. The ground spoilers
## work from it (see aircraft_control.gd).
##
## Must be a child of the aircraft's RigidBody3D.

enum Leg { NOSE, LEFT_MAIN, RIGHT_MAIN }

signal changed(on_ground: bool)

@export var landing_gear_path: NodePath
## A wheel must touch for this long before its switch closes...
@export var close_after_s: float = 0.05
## ...and stay clear this long before it opens again.
@export var open_after_s: float = 0.3

## The wheel collision shapes in main.tscn, in Leg order.
const SHAPE_NAMES: Array[StringName] = [&"NoseWheelCollision", &"LeftWheelCollision", &"RightWheelCollision"]

var _body: RigidBody3D
var _gear: Node
var _closed: Array[bool] = [false, false, false]
var _touching_s: Array[float] = [0.0, 0.0, 0.0]
var _clear_s: Array[float] = [0.0, 0.0, 0.0]
var _on_ground := false

func _ready() -> void:
	_body = get_parent() as RigidBody3D
	_gear = get_node_or_null(landing_gear_path)
	if _body != null:
		# Needed to read which wheels are touching.
		_body.contact_monitor = true
		_body.max_contacts_reported = maxi(_body.max_contacts_reported, 8)

func _physics_process(delta: float) -> void:
	if _body == null:
		return
	var state := PhysicsServer3D.body_get_direct_state(_body.get_rid())
	if state == null:
		return
	var touching: Array[bool] = [false, false, false]
	if _gear == null or _gear.is_extended():
		for i in state.get_contact_count():
			var shape := _body.shape_owner_get_owner(_body.shape_find_owner(state.get_contact_local_shape(i))) as Node
			if shape == null:
				continue
			var leg := SHAPE_NAMES.find(shape.name)
			if leg >= 0:
				touching[leg] = true
	else:
		_closed = [false, false, false]
	for leg in 3:
		if touching[leg]:
			_touching_s[leg] += delta
			_clear_s[leg] = 0.0
			if _touching_s[leg] >= close_after_s:
				_closed[leg] = true
		else:
			_clear_s[leg] += delta
			_touching_s[leg] = 0.0
			if _clear_s[leg] >= open_after_s:
				_closed[leg] = false
	var now := _closed[Leg.LEFT_MAIN] and _closed[Leg.RIGHT_MAIN]
	if now != _on_ground:
		_on_ground = now
		changed.emit(now)

## Weight on both main gear legs.
func on_ground() -> bool:
	return _on_ground

func is_closed(leg: Leg) -> bool:
	return _closed[leg]
