class_name HelgaMeshShapes
extends RefCounted
## Small helpers for the procedurally built airframe parts (engine
## nacelles, landing gear, wheel wells). All geometry is in metres.

static func material(color: Color, metallic: float = 0.25, roughness: float = 0.55) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.metallic = metallic
	m.roughness = roughness
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m

static func glow_material(color: Color, energy: float) -> StandardMaterial3D:
	var m := material(color)
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = energy
	return m

## Surface of revolution about the local Z axis. `profile` is a list of
## Vector2(z, radius), ordered nose (-Z) to tail (+Z). Each profile
## segment gets its own vertices along Z, so corners stay crisp, while
## shading stays smooth around the circumference.
static func lathe(profile: PackedVector2Array, mat: Material, segments: int = 32) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for k in profile.size() - 1:
		var a := profile[k]
		var b := profile[k + 1]
		var slope := Vector2(b.x - a.x, b.y - a.y).normalized()
		for i in segments:
			var t0 := TAU * i / segments
			var t1 := TAU * (i + 1) / segments
			var corners := [[a, t0], [b, t0], [b, t1], [a, t0], [b, t1], [a, t1]]
			for c in corners:
				var p: Vector2 = c[0]
				var radial := Vector3(cos(c[1]), sin(c[1]), 0.0)
				st.set_normal((radial * slope.x - Vector3(0, 0, slope.y)).normalized())
				st.add_vertex(radial * p.y + Vector3(0, 0, p.x))
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = mat
	return mi

static func box(size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	return mi

## Round bar running from point a to point b.
static func rod(a: Vector3, b: Vector3, radius: float, mat: Material) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = a.distance_to(b)
	mesh.radial_segments = 16
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	var dir := (b - a).normalized()
	var basis := Basis.IDENTITY
	var axis := Vector3.UP.cross(dir)
	if axis.length() > 0.0001:
		basis = Basis(axis.normalized(), Vector3.UP.angle_to(dir))
	mi.transform = Transform3D(basis, (a + b) * 0.5)
	return mi
