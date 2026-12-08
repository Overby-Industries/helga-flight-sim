class_name HelgaLivery
extends Node
## Paints Helga in her livery, after the Space Shuttle orbiter's: white on
## top, black tiles underneath, dark grey carbon-carbon on the nose cap and
## the wing's leading edges (godot/shaders/livery.gdshaderinc).
##
## The hull is painted by HelgaWindscreens, whose shader also cuts out the
## windows (and frames them in black tiles). Every other skin panel joins
## SKIN_GROUP where it's built: the airframe model's wing and tail, the
## control surfaces, the gear doors, the nacelles' cowls and pylons. This
## gives each its own copy of livery.gdshader, laid out in aircraft space from
## where the panel sits at rest. Moving parts record their rest pose in
## REST_META (a stowed control surface, a closed gear door), so the pattern
## rides with them when they move and lines up with the skin around them when
## they're home.
##
## Must come after every node that builds skin panels in main.tscn.

const SKIN_GROUP := &"livery_skin"
const REST_META := &"livery_rest_transform"
const SHADER := preload("res://shaders/livery.gdshader")

func _ready() -> void:
	var aircraft := get_parent() as Node3D
	for node in get_tree().get_nodes_in_group(SKIN_GROUP):
		var mesh := node as MeshInstance3D
		if mesh == null or not aircraft.is_ancestor_of(mesh):
			continue
		var material := ShaderMaterial.new()
		material.shader = SHADER
		material.set_shader_parameter("to_aircraft", Projection(rest_transform(mesh, aircraft)))
		mesh.material_override = material

## Where a node sits in aircraft space with every moving part between it and
## the aircraft at rest.
static func rest_transform(node: Node3D, aircraft: Node3D) -> Transform3D:
	var t := node.transform
	var parent := node.get_parent()
	while parent is Node3D and parent != aircraft:
		var local: Transform3D = parent.get_meta(REST_META) if parent.has_meta(REST_META) else (parent as Node3D).transform
		t = local * t
		parent = parent.get_parent()
	if parent == aircraft:
		return t
	# A plain Node broke the chain, so t is already in world space.
	return aircraft.global_transform.affine_inverse() * t
