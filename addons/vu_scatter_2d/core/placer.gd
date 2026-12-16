@tool
extends RefCounted
## Builds a prop node from a ScatterItem and applies randomness.

const Edition := preload("res://addons/vu_scatter_2d/edition.gd")
const PAINTED_META := &"vu_scatter"


## The object holding the randomness/placement values for this item:
## the item itself when it overrides, else the palette (same field names).
static func settings_for(item: ScatterItem, palette: ScatterPalette) -> Resource:
	return item if item != null and item.override_settings else palette


## Returns a new Node2D (not yet in the tree), or null if the item can't make one.
static func build(item: ScatterItem, palette: ScatterPalette, rng: RandomNumberGenerator, position: Vector2) -> Node2D:
	var node: Node2D = null
	var s = settings_for(item, palette)

	if item.scene != null:
		var inst := item.scene.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
		if not inst is Node2D:
			push_warning("Vu Scatter 2D: '%s' root is not a Node2D, skipped." % item.scene.resource_path)
			if inst != null:
				inst.free()
			return null
		node = inst
		# Save authored values before applying variation so shuffle cannot compound it.
		node.set_meta(&"_vu_scatter_base", [node.scale, node.rotation, node.modulate])
		node.scene_file_path = item.scene.resource_path
	elif item.texture != null:
		var sprite := Sprite2D.new()
		sprite.texture = item.texture
		node = sprite
	else:
		return null

	node.position = position
	randomize_props(node, s, rng)

	var src := item.get_source()
	node.set_meta(PAINTED_META, src.resource_path if src != null else "")
	return node


## Computes scale, rotation and modulate for a prop. Used by paint and Re-roll.
static func roll(s, rng: RandomNumberGenerator) -> Dictionary:
	var lo := minf(s.scale_min, s.scale_max)
	var hi := maxf(s.scale_min, s.scale_max)
	var sc := rng.randf_range(lo, hi)
	var scale := Vector2(sc, sc)
	var rot := 0.0
	if s.rotation_range_deg > 0.0:
		rot = deg_to_rad(rng.randf_range(-s.rotation_range_deg, s.rotation_range_deg))
	var mod := Color.WHITE
	return {"scale": scale, "rotation": rot, "modulate": mod}


static func randomize_props(node: Node2D, s, rng: RandomNumberGenerator) -> void:
	var r := roll(s, rng)
	var base: Array = node.get_meta(&"_vu_scatter_base", [])
	if base.size() == 3:
		node.rotation = base[1] + r.rotation
		node.scale = base[0] * r.scale
		node.modulate = base[2] * r.modulate
	else:
		node.rotation = r.rotation
		node.scale = r.scale
		node.modulate = r.modulate
