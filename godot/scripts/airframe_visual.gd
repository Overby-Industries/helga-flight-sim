class_name HelgaAirframeVisual
extends Node3D
## Swaps between the procedural placeholder mesh (HelgaAirframe, see
## src/airframe.cpp) and an imported 3D model once one exists. Until
## imported_model is assigned, the procedural mesh shows unchanged --
## this node adds zero behavior change today, it's just the seam where
## a Blender-exported model plugs in later, so the aerodynamics/
## propulsion/gear/flight-computer code never has to know or care which
## one is active.
##
## Pipeline: build/refine geometry in XFLR5 -> bring into Blender for
## detail/materials -> export glTF (.glb) into godot/models/ (Godot
## auto-imports it as a PackedScene) -> assign that PackedScene to
## imported_model here.
##
## Conventions the model should follow to match the rest of the scene:
## forward = -Z, up = +Y, origin at HelgaAircraft's own reference point
## (wherever the RigidBody3D's origin sits today), scale in meters.
## HelgaAeroSurface/gear/camera positions are all still hand-placed
## relative to that same origin and will need re-tuning once a real
## model's proportions are known -- not done yet, since there's nothing
## to match against until a model exists.

@export var imported_model: PackedScene
## Shifts the imported model so its origin lines up with the aircraft's
## reference point. The XFLR5 export has its origin at the body's tail,
## so main.tscn centres it on the 36.6 m body and sets the belly height
## to the top of the landing-gear struts (about y = -1.1 m), so the
## airframe rides on the gear instead of swallowing the wheels.
@export var model_offset: Vector3 = Vector3.ZERO

const ROOT_CAP_FLOOR_Y := -0.5 ## aircraft space

@onready var procedural_airframe: HelgaAirframe = $Airframe

func _ready() -> void:
	if imported_model != null:
		var instance := imported_model.instantiate()
		add_child(instance)
		if instance is Node3D:
			(instance as Node3D).position = model_offset
		procedural_airframe.visible = false
		_cap_wing_roots(instance)
		# Every skin but the hull, which HelgaWindscreens paints with the
		# window cut-outs, wears the livery (HelgaLivery).
		for mesh in instance.find_children("*", "MeshInstance3D", true, false):
			if mesh.name != "Body":
				mesh.add_to_group(HelgaLivery.SKIN_GROUP)

## The XFLR5 wing export is open at each root, which leaves a slot above
## the body skin that looks straight into the hull (and the wheel wells).
## This closes it with a rib built from the wing's own root profile. The
## rib stops at ROOT_CAP_FLOOR_Y so it never reaches down into a bay.
func _cap_wing_roots(model: Node) -> void:
	var wing := model.find_child("MainWing*", true, false) as MeshInstance3D
	if wing == null or wing.mesh == null:
		return
	var verts: PackedVector3Array = wing.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var root_x := INF
	for v in verts:
		root_x = minf(root_x, absf(v.x))

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var floor_y := ROOT_CAP_FLOOR_Y - model_offset.y
	for side in [-1.0, 1.0]:
		var top := {} ## station z -> highest root vertex
		for v in verts:
			if absf(v.x - side * root_x) < 0.01:
				var z := snappedf(v.z, 0.001)
				if not top.has(z) or v.y > top[z].y:
					top[z] = v
		var stations := top.keys()
		stations.sort()
		for i in stations.size() - 1:
			var a: Vector3 = top[stations[i]]
			var b: Vector3 = top[stations[i + 1]]
			if maxf(a.y, b.y) <= floor_y:
				continue
			var a_low := Vector3(a.x, minf(a.y, floor_y), a.z)
			var b_low := Vector3(b.x, minf(b.y, floor_y), b.z)
			for v in [a_low, a, b, a_low, b, b_low]:
				st.set_normal(Vector3(side * -1.0, 0, 0))
				st.add_vertex(v)
	var cap := MeshInstance3D.new()
	cap.name = "WingRootCap"
	cap.mesh = st.commit()
	cap.material_override = wing.get_active_material(0)
	wing.add_child(cap)
