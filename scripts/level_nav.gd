class_name LevelNav
extends RefCounted
## LevelNav -- builds the walkable-area map ("navmesh") zombies find paths on.
##
## Purpose: a navmesh is a set of flat polygons covering everywhere a zombie
## can stand. bake() works one out from the solid, immovable boxes of a level
## (floor, walls, crates) and adds it to the scene, after which path() answers
## "which corners do I walk through to get from here to there".
## Networking: only the host moves zombies, so only the host needs the map,
## but every machine builds it the same way; it costs a few milliseconds.
## Side effects: bake() adds one NavigationRegion3D child named "Navigation" to
## the node it is given. Nothing else; no files.
## Scope: one bake per level, done once after the level is built. Geometry that
## changes later (doors) is not handled yet. Barricades are left out on
## purpose: they are on physics layer 4, which the bake does not read, so zombies
## path straight through them.

## Extra room kept between a path and any wall, in metres. A little more than
## the zombie's own radius (0.4) so it does not scrape round corners.
const AGENT_RADIUS: float = 0.5
## Headroom a zombie needs, in metres.
const AGENT_HEIGHT: float = 2.0
## Size of the grid the level is sampled on. Must match the engine's
## navigation map (0.25 by default) or it prints a warning.
const CELL_SIZE: float = 0.25


## Works out the navmesh from every StaticBody3D on the world physics layer
## under `level` and adds it as a child of `level`. Call after the level's
## geometry exists. Paths are available a few physics steps later. `bounds`,
## when given, limits the map to that box: a city passes its ground-level
## slice so that roofs are left out.
static func bake(level: Node3D, bounds: AABB = AABB()) -> NavigationRegion3D:
	var mesh := NavigationMesh.new()
	mesh.cell_size = CELL_SIZE
	mesh.cell_height = CELL_SIZE
	mesh.agent_radius = AGENT_RADIUS
	mesh.agent_height = AGENT_HEIGHT
	mesh.agent_max_climb = CELL_SIZE
	# Read the collision boxes, not the visible meshes: they are what stops a
	# body, and reading them works with no graphics card (the headless tests).
	mesh.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	mesh.geometry_collision_mask = 1
	mesh.geometry_source_geometry_mode = NavigationMesh.SOURCE_GEOMETRY_ROOT_NODE_CHILDREN
	if bounds.has_volume():
		mesh.filter_baking_aabb = bounds

	var source := NavigationMeshSourceGeometryData3D.new()
	NavigationServer3D.parse_source_geometry_data(mesh, source, level)
	NavigationServer3D.bake_from_source_geometry_data(mesh, source)

	var region := NavigationRegion3D.new()
	region.name = "Navigation"
	region.navigation_mesh = mesh
	level.add_child(region)
	return region


## The corner points to walk through from `from` to `to`, starting with
## `from` itself. Empty when the world `asker` is in has no navmesh (yet), in
## which case the caller should walk straight. When `to` cannot be reached the
## path ends at the nearest point that can.
static func path(asker: Node3D, from: Vector3, to: Vector3) -> PackedVector3Array:
	var map: RID = asker.get_world_3d().navigation_map
	if NavigationServer3D.map_get_iteration_id(map) == 0:
		return PackedVector3Array()
	return NavigationServer3D.map_get_path(map, from, to, true)
