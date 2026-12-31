@tool
extends ScrollContainer
## Side dock: palette list with drag-and-drop, brush, randomness and placement.
## Built in code (no .tscn) so it scales with the editor and stays easy to gate.

signal settings_changed

const Edition := preload("res://addons/vu_scatter_2d/edition.gd")

const Toolbar := preload("res://addons/vu_scatter_2d/editor/toolbar.gd")

var undo_redo: EditorUndoRedoManager

var _layer: ScatterLayer2D
var _palette: ScatterPalette
var _es := 1.0
var _refreshing := false
var _rebuild_queued := false
var _item_controls := {} # ScatterItem -> controls across all rows using it
var _writing_item := false

var _root: VBoxContainer
var _hint: Label
var _content: VBoxContainer
var _palette_label: Label
var _items_box: VBoxContainer
var _drop_zone: Label
var _fields := {} # property name -> control
var _file_dialog: EditorFileDialog
var _guide_btn: Button
var _version_btn: Button
var _update_help: VBoxContainer

# Getting-started tutorial (steps tick off as the user does them).
const TUTORIAL_STEPS := [
	["layer", "Click \"+ Add scatter layer\"."],
	["props", "Click \"Use example props\", or drag your own images in below."],
	["painted", "Drag with Paint (B) or click with Place one (P)."],
	["erased", "Drag with Erase, or Shift-drag in Paint."],
	["shape", "Straight rows (fences, walls): press U and drag. It snaps straight."], # Pro only
]
var _tutorial_mode := Toolbar.Mode.NONE
var _tut_panel: PanelContainer
var _tut_labels := {} # step key -> Label
var _tut_done_label: Label
var _tut_heading: Label
var _tut_show_btn: Button
var _tut_restart_btn: Button
var _add_layer_btn: Button
var _create_palette_btn: Button
var _creating_scene := false
var _example_btn: Button
var _new_layer_btn: Button
var _notice: Label
var plugin: EditorPlugin # set by plugin.gd: tile picking, lock, view centre
var _sections := {} # title -> header Button
var _tile_status: Label
var _tile_icon: TextureRect
var _tools_status: Label
var _stats: Label
var _stats_timer := 0.0
var _lock_history: UndoRedo
var _last_children := -1
var _items_header: Label

## Asks the plugin to switch to Paint (after the first props are added).
signal start_painting

## Shipped inside the addon, so "Use example props" works in an empty project.
const EXAMPLES := "res://addons/vu_scatter_2d/examples/"
const EXAMPLE_PROPS := [
	EXAMPLES + "tree_round.svg", EXAMPLES + "bush.svg",
	EXAMPLES + "rock.svg", EXAMPLES + "tree_pine.svg",
]
## Where "+ Add scatter layer" saves a new scene when none is open.
const NEW_SCENE_PATH := "res://level.tscn"
var _progress := {} # step key -> true, saved per project


func _process(delta: float) -> void:
	_stats_timer -= delta
	if _stats == null or not is_visible_in_tree():
		return
	# Refresh on the next frame after an edit. Avoid rescanning the whole
	# layer on every mouse motion during a stroke.
	var count := _layer.get_child_count() if is_instance_valid(_layer) else 0
	if _stats_timer > 0.0 and (count == _last_children or (plugin != null and plugin._stroking)):
		return
	_last_children = count
	_stats_timer = 0.5
	_refresh_hint()
	var local_count := 0
	var source_count := 0
	if is_instance_valid(_layer):
		local_count = _layer.get_local_painted_props().size()
		source_count = _layer.get_painted_props().size() - local_count
	_stats.visible = local_count + source_count > 0
	if source_count > 0:
		_stats.text = "%d local · %d from source" % [local_count, source_count]
		_stats.tooltip_text = "Only local props can be changed here. Open the source scene to edit its props."
	else:
		_stats.text = "Painted on this layer: %d %s · Hover for mix" % [local_count, "prop" if local_count == 1 else "props"]
		_stats.tooltip_text = "Painted props on this layer. Locked props are excluded."
	if _stats.visible and _stats.get_global_rect().has_point(_stats.get_global_mouse_position()):
		_show_prop_counts()


# Only calculate the breakdown on demand. Use the same live sources as Erase.
func _show_prop_counts() -> void:
	if not is_instance_valid(_layer) or plugin == null:
		return
	var counts := {}
	var props := _layer.get_local_painted_props()
	for prop in props:
		var key = plugin._prop_key(prop)
		var label := str(key).trim_prefix("res://") if key is String else "Embedded or missing source"
		counts[label] = counts.get(label, 0) + 1
	var lines := PackedStringArray(["Local painted props (excludes locked props)"])
	for label in counts:
		if lines.size() > 12:
			lines.append("… and %d more types" % (counts.size() - 12))
			break
		lines.append("%s  × %d" % [label, counts[label]])
	if counts.is_empty():
		lines.append("None")
	if props.size() < _layer.get_painted_props().size():
		lines.append("Open the source scene to edit inherited props.")
	_stats.tooltip_text = "\n".join(lines)


func _init() -> void:
	name = "Vu Scatter"
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO


func _ready() -> void:
	_es = EditorInterface.get_editor_scale()
	custom_minimum_size = Vector2(224, 200) * _es
	_build_ui()
	resized.connect(_refresh_tutorial)
	if undo_redo != null and not undo_redo.version_changed.is_connected(_history_changed):
		undo_redo.version_changed.connect(_history_changed)
	set_layer(null)


func _history_changed() -> void:
	_stats_timer = 0.0
	if _tools_status != null:
		_tools_status.text = ""


# ---------------------------------------------------------------- binding

func set_layer(layer: ScatterLayer2D) -> void:
	if layer != _layer:
		if is_instance_valid(_lock_history) and _lock_history.version_changed.is_connected(_history_changed):
			_lock_history.version_changed.disconnect(_history_changed)
		_lock_history = null
		_history_changed()
		if _stats != null:
			_stats.hide()
	if is_instance_valid(_layer) and _layer.palette_changed.is_connected(_on_layer_palette_changed):
		_layer.palette_changed.disconnect(_on_layer_palette_changed)
	_layer = layer
	if _layer != null:
		_layer.palette_changed.connect(_on_layer_palette_changed)
	_bind_palette(layer.palette if layer != null else null)
	if _hint == null:
		return
	_hint.visible = layer == null
	_refresh_hint()
	_add_layer_btn.visible = layer == null
	_new_layer_btn.visible = layer != null
	if layer != null:
		var is_root := layer == EditorInterface.get_edited_scene_root()
		_new_layer_btn.text = "+ Child layer" if is_root else "+ Layer behind"
		_new_layer_btn.tooltip_text = "Add a layer inside this scene root." if is_root else "Draw behind the selected layer. For a foreground tree with bushes behind, place the tree first. Drag layers in the Scene dock to reorder."
	_refresh_tutorial()


func _on_layer_palette_changed() -> void:
	if is_instance_valid(_layer):
		if plugin != null:
			plugin.cancel_palette_input()
		_bind_palette(_layer.palette)


func _bind_palette(p: ScatterPalette) -> void:
	if _palette == p:
		refresh()
		return
	if _palette != null and _palette.changed.is_connected(_on_props_changed):
		_palette.changed.disconnect(_on_props_changed)
	_palette = p
	if _notice != null:
		_notice.visible = false
	if _palette != null:
		_palette.changed.connect(_on_props_changed)
	refresh()


## Re-reads every field from the palette (call after outside changes, e.g. [ ]).
func refresh() -> void:
	if _content == null:
		return
	# A direct refresh (including a palette switch) supersedes pending changes.
	_rebuild_queued = false
	_refreshing = true
	for prop in _fields:
		var c: Control = _fields[prop]
		var v = _get_field(prop)
		if v == null:
			continue
		if c is EditorSpinSlider:
			c.value = v
		elif c is CheckBox:
			c.button_pressed = v
		elif c is ColorPickerButton:
			c.color = v
		elif c is OptionButton:
			c.selected = int(v)
	_refreshing = false
	if _palette == null:
		_palette_label.text = ""
	elif _palette.resource_path.is_empty() or _palette.resource_path.contains("::"):
		_palette_label.text = "Settings are saved in this scene (no preset file)."
	else:
		_palette_label.text = "Using preset: " + _palette.resource_path.get_file()
	_refresh_tile_status()
	_rebuild_items()
	var has_items := _palette != null and not _palette.items.is_empty()
	_create_palette_btn.visible = is_instance_valid(_layer) and _palette == null
	_content.visible = is_instance_valid(_layer) and _palette != null
	_example_btn.visible = _palette != null and not has_items and not _example_paths().is_empty()
	_items_header.visible = has_items
	_refresh_tutorial()
	settings_changed.emit() # keeps the toolbar's prop strip in sync


## Field keys are property names, or "prop:x" / "prop:y" for a Vector2 component.
func _get_field(key: String) -> Variant:
	if _palette == null:
		return null
	var parts := key.split(":")
	var v = _palette.get(parts[0])
	if parts.size() > 1 and v is Vector2:
		return v.x if parts[1] == "x" else v.y
	return v


# During a tab switch, the previous layer can still be bound to this dock.
# Editing it would record changes in the wrong scene's undo history.
func _active_layer_root() -> Node:
	var root := EditorInterface.get_edited_scene_root()
	if root == null or not is_instance_valid(_layer) or (_layer != root and not root.is_ancestor_of(_layer)):
		_notice.text = "Select a scatter layer in the active scene and try again."
		_notice.visible = true
		return null
	return root


func _can_edit_palette() -> bool:
	if _refreshing or _palette == null:
		return false
	if _active_layer_root() == null:
		_queue_rebuild() # Restore controls that changed before the signal fired.
		return false
	return true


func _set_field(key: String, value: Variant) -> void:
	var parts := key.split(":")
	if parts.size() > 1:
		var v: Vector2 = _palette.get(parts[0])
		if parts[1] == "x":
			v.x = value
		else:
			v.y = value
		_palette.set(parts[0], v)
	elif key in ["random_seed", "z_index", "shape_count", "mirror_mode"]:
		_palette.set(key, int(value))
	else:
		_palette.set(key, value)


func _queue_rebuild() -> void:
	if _rebuild_queued:
		return
	_rebuild_queued = true
	(func():
		if not _rebuild_queued:
			return
		_rebuild_queued = false
		if is_inside_tree():
			refresh()
	).call_deferred()


func _mark_dirty() -> void:
	EditorInterface.mark_scene_as_unsaved()
	settings_changed.emit()


# ---------------------------------------------------------------- UI build

func _build_ui() -> void:
	_root = VBoxContainer.new()
	_root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(_root)

	var title_row := HFlowContainer.new()
	var title := Label.new()
	title.text = Edition.display_name()
	title.add_theme_font_size_override(&"font_size", roundi(15 * _es))
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_row.add_child(title)
	_tut_show_btn = _make_button("Tutorial", "Reopen Getting started. Your completed steps are saved.", func(): _set_tutorial_hidden(false))
	_tut_show_btn.flat = true
	_guide_btn = _make_button("?", "User guide: opens the full guide (with pictures) in your web browser.", _open_guide)
	_guide_btn.flat = true
	_new_layer_btn = _make_button("+ Layer behind",
		"Add a layer behind the selected layer.", _add_layer)
	_new_layer_btn.flat = true
	title_row.add_child(_new_layer_btn)
	title_row.add_child(_tut_show_btn)
	title_row.add_child(_guide_btn)
	_root.add_child(title_row)

	_hint = Label.new()
	_hint.text = "Props are painted into a scatter layer. Add one, or select one in the Scene dock."
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_root.add_child(_hint)
	_add_layer_btn = _make_button("+ Add scatter layer",
		"Adds a ScatterLayer2D node to the open scene (under the selected node) and selects it.", _add_layer)
	_root.add_child(_add_layer_btn)
	_create_palette_btn = _make_button("Create palette",
		"Give this layer an empty palette. Existing painted props stay in place.", func():
			if _palette == null and is_instance_valid(_layer) and _layer.palette == null:
				_on_new_palette())
	_root.add_child(_create_palette_btn)
	_example_btn = _make_button("Use example props",
		"Add trees, bushes and rocks. Paint turns on automatically. Drag in the 2D view to try it.", _use_example_props)
	_root.add_child(_example_btn)
	_build_tutorial()

	_content = VBoxContainer.new()
	_content.add_theme_constant_override(&"separation", roundi(4 * _es))
	_root.add_child(_content)

	# Props: what gets painted.
	var props := _add_section("What to paint")
	_drop_zone = Label.new()
	_drop_zone.text = "Drag images, Node2D scenes or a folder\nhere from the FileSystem dock"
	if Edition.max_items() >= 0:
		_drop_zone.text += "\nLite · %d slots per list" % Edition.max_items()
	_drop_zone.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_drop_zone.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_drop_zone.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_drop_zone.custom_minimum_size = Vector2(0, 56 * _es)
	_drop_zone.mouse_filter = Control.MOUSE_FILTER_STOP
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(1, 1, 1, 0.04)
	sb.border_color = Color(1, 1, 1, 0.25)
	sb.set_border_width_all(maxi(1, roundi(_es)))
	sb.set_corner_radius_all(roundi(4 * _es))
	_drop_zone.add_theme_stylebox_override(&"normal", sb)
	props.add_child(_drop_zone)
	_notice = Label.new()
	_notice.add_theme_color_override(&"font_color", Color(1.0, 0.75, 0.4))
	_notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_notice.visible = false
	props.add_child(_notice)
	_items_header = Label.new()
	_items_header.modulate = Color(1, 1, 1, 0.6)
	_items_header.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	props.add_child(_items_header)
	_items_box = VBoxContainer.new()
	props.add_child(_items_box)
	_stats = Label.new()
	_stats.modulate = Color(1, 1, 1, 0.8)
	_stats.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_stats.tooltip_text = "How many props the brush has painted on the selected layer."
	_stats.mouse_filter = Control.MOUSE_FILTER_PASS
	_stats.mouse_entered.connect(_show_prop_counts)
	props.add_child(_stats)
	# Drops anywhere on the dock add props.
	for c: Control in [self, _drop_zone, _items_box]:
		c.set_drag_forwarding(Callable(), _can_drop, _drop)

	# Brush: the everyday settings.
	var brush := _add_section("Brush")
	_add_number(brush, "Brush size", "radius", 4, 4096, 1, "Brush radius in pixels. Shortcut: [ and ].")
	_add_number(brush, "Amount", "density", 0.01, 100, 0.01, "How many props per 100 × 100 pixels. 1 = sparse, 5 = lush.")
	_add_number(brush, "Gap between props", "min_spacing", 0, 1024, 1, "Props never get closer than this (pixels). 0 lets them overlap.")

	# Variety: what makes it look natural.
	var rnd := _add_section("Variety")
	_add_number(rnd, "Smallest size", "scale_min", 0.05, 10, 0.01, "Each prop gets a random size between Smallest and Biggest. 1 = original size, 0.5 = half.")
	_add_number(rnd, "Biggest size", "scale_max", 0.05, 10, 0.01, "Each prop gets a random size between Smallest and Biggest. 1 = original size, 2 = double.")
	_add_number(rnd, "Tilt (± degrees)", "rotation_range_deg", 0, 180, 0.5, "Random rotation either way. Keep 0 for trees, use it for rocks and debris.")
	if Edition.allows(&"flip"):
		_add_number(rnd, "Mirror left/right", "flip_h_chance", 0, 1, 0.01, "Chance (0 to 1) to mirror a prop horizontally. 0.5 = half of them.")
		_add_number(rnd, "Mirror up/down", "flip_v_chance", 0, 1, 0.01, "Chance (0 to 1) to mirror a prop vertically.")
	if Edition.allows(&"tint"):
		_add_color(rnd, "Color", "tint")
		_add_number(rnd, "Color variation", "tint_jitter", 0, 1, 0.01, "Varies brightness and hue a little per prop. 0.2 to 0.3 looks natural.")

	# Placement: folded away until needed.
	if Edition.allows(&"z_index") or Edition.allows(&"feet_anchor") or Edition.allows(&"grid_snap"):
		var place := _add_section("Placement", true)
		if Edition.allows(&"feet_anchor"):
			_add_check(place, "Images stand on their bottom edge", "anchor_at_feet", "Each image stands where you click (its base), so rows line up and Y-sort draws the nearer prop in front. Turned on by itself when you add your first images.")
		if Edition.allows(&"grid_snap"):
			_add_check(place, "Snap to grid", "grid_snap", "One prop per grid cell, centred.")
			_add_check(place, "Use my TileMap's grid", "use_tileset_cell_size", "Takes the cell size from a TileMapLayer next to this layer (or the first one in the scene).")
			_add_number(place, "Grid width", "cell_size:x", 1, 1024, 1, "Used when not taking the TileMap's grid.")
			_add_number(place, "Grid height", "cell_size:y", 1, 1024, 1, "Used when not taking the TileMap's grid.")
		if Edition.allows(&"z_index"):
			_add_number(place, "Draw order", "z_index", -4096, 4096, 1, "Z index of painted props. Higher draws on top, e.g. -1 to draw behind the player.")
		if Edition.allows(&"tile_mask"):
			_add_check(place, "Only on my TileMap", "only_on_tiles", "Props only land where your TileMapLayer has a tile, e.g. grass on land but not in water. Uses the TileMapLayer next to this layer (or the first one in the scene).")
			var srow := HBoxContainer.new()
			_tile_icon = TextureRect.new()
			_tile_icon.custom_minimum_size = Vector2(24, 24) * _es
			_tile_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			_tile_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			_tile_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			_tile_icon.tooltip_text = "The tile type props land on."
			srow.add_child(_tile_icon)
			_tile_status = Label.new()
			_tile_status.modulate = Color(1, 1, 1, 0.7)
			_tile_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			_tile_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			srow.add_child(_tile_status)
			place.add_child(srow)
			var trow := HFlowContainer.new()
			trow.add_child(_make_button("Pick tile type…", "Then click a tile in the 2D view: props will only land on tiles of that type (e.g. only on grass).", _on_pick_tile))
			trow.add_child(_make_button("Any tile", "Props land on every tile, whatever its type.", _on_any_tile))
			place.add_child(trow)

	# Shape tool options (Pro).
	if Edition.allows(&"line"):
		var shp := _add_section("Shape options", true)
		var hint := Label.new()
		hint.text = "Pick the shape (Line, Rectangle…) in the top toolbar. These settings change how it's filled."
		hint.modulate = Color(1, 1, 1, 0.6)
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		shp.add_child(hint)
		_add_number(shp, "Number of props", "shape_count", 0, 500, 1, "0 = automatic: props sit end to end (or further apart if Gap between props is bigger). Any other number spreads exactly that many evenly along the shape.")
		_add_check(shp, "Turn props along the shape", "shape_follow", "Each prop turns to follow the line, circle or spiral, like a fence going round a corner. Off = props stay upright, except long props like fences, which still turn along a Line or Rectangle. Tip: add a side piece (the fence drawn running up the screen) to the layer and Line and Rectangle use it for up-down runs instead of turning.")
		_add_number(shp, "Wobble", "shape_wobble", 0, 1, 0.01, "Small random offsets so rows look placed by hand. 0 = perfectly tidy, 0.2 = natural.")

	# Mirror painting (Pro).
	if Edition.allows(&"mirror"):
		var mir := _add_section("Mirror painting", true)
		_add_option(mir, "Mirror", "mirror_mode", ["Off", "Left ↔ right", "Up ↕ down", "Both"], "Everything you paint, erase or place also happens on the other side of the yellow mirror line(s). Great for symmetrical gardens, arenas and town squares.")
		mir.add_child(_make_button("Put mirror line in the middle of the view", "Moves the mirror line(s) to the centre of what you see in the 2D view.", _on_center_mirror))
		_add_number(mir, "Mirror line X", "mirror_center:x", -100000, 100000, 1, "Where the left/right mirror line is (in this layer's pixels).")
		_add_number(mir, "Mirror line Y", "mirror_center:y", -100000, 100000, 1, "Where the up/down mirror line is (in this layer's pixels).")

	# Erasing and repeatability: folded away.
	var adv := _add_section("Erasing & more", true)
	_add_number(adv, "Erase strength", "erase_strength", 0.05, 1, 0.01, "1 removes everything under the brush. Lower values thin props out.")
	_add_check(adv, "Erase only ticked props", "erase_only_palette", "Erase only removes props that are ticked in the list above. Untick the trees to erase just the grass.")
	_add_number(adv, "Random seed", "random_seed", 0, 2147483647, 1, "0 = new randomness every stroke. Any other number repeats the same result.")
	var arow := HFlowContainer.new()
	arow.add_child(_make_button("Clear layer", "Removes local painted props. Source scene props stay in place. Ctrl+Z brings local props back.", _on_clear_layer))
	arow.add_child(_make_button("Lock props", "Protect local props from Erase and Clear layer. Ctrl+Z makes them editable again.", _on_lock_props))
	adv.add_child(arow)
	_tools_status = Label.new()
	_tools_status.modulate = Color(1, 1, 1, 0.7)
	_tools_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	adv.add_child(_tools_status)

	# Presets (Pro): folded away.
	if Edition.allows(&"presets"):
		var pre := _add_section("Presets", true)
		_palette_label = Label.new()
		_palette_label.clip_text = true
		_palette_label.modulate = Color(1, 1, 1, 0.6)
		pre.add_child(_palette_label)
		var brow := HFlowContainer.new()
		brow.add_child(_make_button("Save…", "Save the props and settings as a .tres preset to reuse on other layers.", _on_save_palette))
		brow.add_child(_make_button("Load…", "Use a saved preset on this layer.", _on_load_palette))
		brow.add_child(_make_button("Start over", "Empties the list and puts every setting back to default (painted props stay). Ctrl+Z undoes.", _on_new_palette))
		pre.add_child(brow)
		_file_dialog = EditorFileDialog.new()
		_file_dialog.add_filter("*.tres", "Vu Scatter preset")
		_file_dialog.access = EditorFileDialog.ACCESS_RESOURCES
		add_child(_file_dialog)
	else:
		_palette_label = Label.new() # kept for refresh(), not shown
		_palette_label.visible = false
		_root.add_child(_palette_label) # in the tree, so it's freed with the panel

	var editions := Label.new()
	editions.text = "Lite places individual props with Place one. Pro adds automatic rows, shapes and unlimited prop lists."
	editions.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	editions.modulate.a = 0.75
	_content.add_child(editions)
	_build_update_help()


func _build_update_help() -> void:
	var cfg := ConfigFile.new()
	var version := "unknown"
	if cfg.load("res://addons/vu_scatter_2d/plugin.cfg") == OK:
		version = str(cfg.get_value("plugin", "version", version))
	_version_btn = Button.new()
	_version_btn.text = "v%s  ·  How to update" % version
	_version_btn.tooltip_text = "%s %s. Show or hide manual update steps. No automatic downloads." % [Edition.display_name(), version]
	_version_btn.flat = true
	_version_btn.toggle_mode = true
	_root.add_child(_version_btn)
	_update_help = VBoxContainer.new()
	_update_help.hide()
	_root.add_child(_update_help)
	_version_btn.toggled.connect(_update_help.set_visible)
	var steps := Label.new()
	steps.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var download := "Use your itch.io purchase link for Pro." if Edition.is_pro() else "Download Lite under Download demo on itch.io."
	steps.text = download + "\n1. Back up your project and close Godot.\n2. Replace only addons/vu_scatter_2d with the new folder. Keep your own assets and demo files.\n3. Reopen Godot and check the version here."
	_update_help.add_child(steps)
	var store := LinkButton.new()
	store.text = "Vu Scatter 2D on itch.io ↗"
	store.uri = "https://vustudio.itch.io/vu-scatter-2d"
	store.tooltip_text = "Open the public product page in your browser to compare versions."
	_update_help.add_child(store)


# ---------------------------------------------------------------- tutorial

func _build_tutorial() -> void:
	_progress = EditorInterface.get_editor_settings().get_project_metadata("vu_scatter_2d", "tutorial", {})
	_tut_panel = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.3, 0.55, 1.0, 0.12)
	sb.border_color = Color(0.4, 0.65, 1.0, 0.5)
	sb.set_border_width_all(maxi(1, roundi(_es)))
	sb.set_corner_radius_all(roundi(6 * _es))
	sb.set_content_margin_all(8 * _es)
	_tut_panel.add_theme_stylebox_override(&"panel", sb)
	var box := VBoxContainer.new()
	_tut_panel.add_child(box)
	var head := HBoxContainer.new()
	var hl := Label.new()
	_tut_heading = hl
	hl.text = "Getting started"
	hl.add_theme_font_size_override(&"font_size", roundi(14 * _es))
	hl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(hl)
	var hide_btn := _make_button("Hide", "Hide the tutorial. Bring it back with the Tutorial button.", func(): _set_tutorial_hidden(true))
	hide_btn.flat = true
	_tut_restart_btn = _make_button("Restart checklist", "Reset the checklist. Keep your layer, props and current tool.", _restart_tutorial)
	_tut_restart_btn.flat = true
	head.add_child(hide_btn)
	box.add_child(head)
	var n := 1
	for step in TUTORIAL_STEPS:
		if step[0] == "shape" and not Edition.allows(&"line"):
			continue
		var l := Label.new()
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.custom_minimum_size = Vector2(180, 0) * _es
		l.set_meta(&"number", n)
		box.add_child(l)
		_tut_labels[step[0]] = l
		n += 1
	_tut_done_label = Label.new()
	_tut_done_label.text = "That's it! Ctrl+S saves the scene. F6 plays it. The ? button opens the guide."
	_tut_done_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tut_done_label.add_theme_color_override(&"font_color", Color(0.5, 0.9, 0.55))
	box.add_child(_tut_done_label)
	box.add_child(_tut_restart_btn)
	_root.add_child(_tut_panel)


## Called by the plugin (and the dock) when the user completes a step.
## True until the user has painted once in this project.
func is_new_user() -> bool:
	return not _progress.has("painted")


func mark_step(key: String) -> void:
	if _progress.get(key, false):
		return
	_progress[key] = true
	EditorInterface.get_editor_settings().set_project_metadata("vu_scatter_2d", "tutorial", _progress)
	_refresh_tutorial()


func _restart_tutorial() -> void:
	_progress = {}
	EditorInterface.get_editor_settings().set_project_metadata("vu_scatter_2d", "tutorial", _progress)
	_refresh_tutorial()


func _set_tutorial_hidden(hidden: bool) -> void:
	_progress["hidden"] = hidden
	EditorInterface.get_editor_settings().set_project_metadata("vu_scatter_2d", "tutorial", _progress)
	_refresh_tutorial()


## When nothing can be painted, only suggest actions available in this palette.
static func inactive_prop_hint(palette: ScatterPalette) -> String:
	if palette == null or palette.items.is_empty():
		return "" # The example button is available for a new list.
	var limit := Edition.max_items()
	var count := palette.items.size() if limit < 0 else mini(limit, palette.items.size())
	for i in count:
		var item := palette.items[i]
		if item != null and item.is_valid():
			return "Tick a prop under What to paint in the Vu Scatter panel."
	if limit >= 0 and count == limit:
		return "Remove an empty slot in the first %d rows of What to paint." % limit
	return "Drag an image or Node2D scene into What to paint."


func set_tutorial_mode(mode: int) -> void:
	if mode != _tutorial_mode:
		_tutorial_mode = mode
		_refresh_tutorial()


func _refresh_tutorial() -> void:
	if _tut_panel == null:
		return
	var hidden: bool = _progress.get("hidden", false)
	_tut_panel.visible = not hidden
	_tut_show_btn.visible = hidden
	# In a short tab, completed steps must not push the next action below the fold.
	# Keep the same progress and return to the full checklist when the tab grows.
	var compact := size.y < 540 * _es
	_tut_heading.text = "Getting started"
	var current_found := false
	# Steps 1-2 follow what's selected right now; steps 3-4 are remembered once done.
	var live := {
		"layer": is_instance_valid(_layer),
		"props": is_instance_valid(_layer) and _palette != null and not _palette.get_active_items().is_empty(),
	}
	var hint := "" if live["props"] else inactive_prop_hint(_palette)
	if live["layer"] and _palette == null:
		hint = "Click Create palette to choose props for this layer."
	if _items_header != null:
		var legend := "Tick to paint · number = relative frequency" if Edition.allows(&"weights") else "Tick to paint · untick to skip"
		_items_header.text = legend if hint.is_empty() else hint
	for step in TUTORIAL_STEPS:
		if not _tut_labels.has(step[0]):
			continue
		var l: Label = _tut_labels[step[0]]
		var done: bool = live.get(step[0], _progress.get(step[0], false))
		l.visible = not compact or (not done and not current_found)
		if compact and l.visible:
			_tut_heading.text = "Step %d of %d" % [l.get_meta(&"number"), _tut_labels.size()]
		var instruction: String = hint if step[0] == "props" and not hint.is_empty() else step[1]
		if not done and step[0] == "painted" and live["props"]:
			match _tutorial_mode:
				Toolbar.Mode.PAINT:
					instruction = "Paint is on. Drag in the 2D view, or press P to place one."
				Toolbar.Mode.SINGLE:
					instruction = "Place one is on. Click in the 2D view."
				Toolbar.Mode.NONE:
					instruction = "Paint is off. Press B to paint or P to place one."
				_:
					instruction = "Switch tools with B to paint or P to place one."
		if done and step[0] == "painted":
			instruction = "Placed props in this project."
		elif done and step[0] == "erased":
			instruction = "Erased props. Ctrl+Z undoes the last edit."
		l.text = ("✓ " if done else "") + "%d. %s" % [l.get_meta(&"number"), instruction]
		if done:
			l.add_theme_color_override(&"font_color", Color(1, 1, 1, 0.45))
		elif not current_found:
			current_found = true
			l.add_theme_color_override(&"font_color", Color(1.0, 0.85, 0.35)) # the step to do now
		else:
			l.remove_theme_color_override(&"font_color")
	_tut_done_label.visible = not current_found
	_tut_restart_btn.visible = not current_found


## The text above "+ Add scatter layer" says what the button will do in the
## current situation (no scene yet, a 3D scene, or a normal 2D scene).
func _refresh_hint() -> void:
	if _hint == null or not _hint.visible:
		return
	var root := EditorInterface.get_edited_scene_root()
	var text := "Props are painted into a scatter layer. Add one, or select one in the Scene dock."
	var can_add := true
	if root == null:
		text = "Add a layer to create a 2D scene saved as %s." % _new_scene_path().get_file()
	elif root is Node3D:
		text = "This is a 3D scene. Vu Scatter paints in 2D: open a 2D scene, or close this tab and click below to make one."
		can_add = false
	if _hint.text != text:
		_hint.text = text
	_add_layer_btn.disabled = not can_add


## res://level.tscn, or level_2.tscn … if that name is taken.
func _new_scene_path() -> String:
	var path := NEW_SCENE_PATH
	var n := 2
	while ResourceLoader.exists(path) or FileAccess.file_exists(path):
		path = NEW_SCENE_PATH.get_basename() + "_%d.tscn" % n
		n += 1
	return path


## No scene open: saves a new 2D scene with a Node2D root and opens it.
func _create_2d_scene() -> Node:
	var root := Node2D.new()
	root.name = "Level"
	var ps := PackedScene.new()
	ps.pack(root)
	root.free()
	var path := _new_scene_path()
	if ResourceSaver.save(ps, path) != OK:
		push_warning("Vu Scatter 2D: couldn't save %s. Make a scene with Scene > New Scene > 2D Scene instead." % path)
		return null
	EditorInterface.get_resource_filesystem().update_file(path)
	EditorInterface.open_scene_from_path(path)
	# Godot 4.4 opens the tab a few frames later; 4.7 right away.
	for i in 60:
		var r := EditorInterface.get_edited_scene_root()
		if r != null and r.scene_file_path == path:
			return r
		await get_tree().process_frame
	push_warning("Vu Scatter 2D: made %s but couldn't open it. Double-click it in the FileSystem dock, then click + Add scatter layer again." % path)
	return null


## Adds a ScatterLayer2D under the selected node (or the scene root), with undo, and selects it.
## With no scene open, makes a 2D scene first. Always shows the 2D view.
func _add_layer() -> void:
	var root := EditorInterface.get_edited_scene_root()
	if root == null:
		if _creating_scene:
			return # one click, one scene
		_creating_scene = true
		_add_layer_btn.disabled = true
		root = await _create_2d_scene()
		_add_layer_btn.disabled = false
		_creating_scene = false
		if root == null:
			return
	if root is Node3D:
		push_warning("Vu Scatter 2D: this is a 3D scene. Open a 2D scene to paint.")
		return
	EditorInterface.set_main_screen_editor("2D")
	var parent: Node = root
	var behind: Node = null # with a layer selected, the new one goes right behind it
	var sel := EditorInterface.get_selection().get_selected_nodes()
	if sel.size() == 1 and (sel[0] == root or root.is_ancestor_of(sel[0])):
		if sel[0] is ScatterLayer2D and sel[0] != root:
			behind = sel[0]
			parent = behind.get_parent()
		else:
			parent = sel[0]
	var layer := ScatterLayer2D.new()
	layer.name = "ScatterLayer2D"
	layer.palette = ScatterPalette.new()
	layer.y_sort_enabled = true
	undo_redo.create_action("Add ScatterLayer2D", UndoRedo.MERGE_DISABLE, root)
	undo_redo.add_do_method(parent, &"add_child", layer, true)
	if behind != null:
		undo_redo.add_do_method(parent, &"move_child", layer, behind.get_index())
	undo_redo.add_do_method(layer, &"set_owner", root)
	undo_redo.add_do_reference(layer)
	undo_redo.add_undo_method(parent, &"remove_child", layer)
	undo_redo.commit_action()
	EditorInterface.get_selection().clear()
	EditorInterface.get_selection().add_node(layer)
	EditorInterface.edit_node(layer)


## The guide ships next to the plugin in the store zips; the repository keeps it in docs/.
func _guide_path() -> String:
	for p in ["res://addons/vu_scatter_2d/USER_GUIDE.html", "res://docs/USER_GUIDE.html"]:
		if FileAccess.file_exists(p):
			return p
	return ""


func _open_guide() -> void:
	var p := _guide_path()
	if p.is_empty():
		push_warning("Vu Scatter 2D: USER_GUIDE.html is missing. Download the plugin again to get the guide.")
		return
	OS.shell_open(ProjectSettings.globalize_path(p))


func _make_button(text: String, tip: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.pressed.connect(cb)
	return b


## Collapsible section; returns the box to fill.
func _add_section(title: String, collapsed := false) -> VBoxContainer:
	var header := Button.new()
	header.text = "▾ " + title
	header.tooltip_text = "Click to show or hide these settings."
	header.flat = true
	header.alignment = HORIZONTAL_ALIGNMENT_LEFT
	header.toggle_mode = true
	var box := VBoxContainer.new()
	header.toggled.connect(func(collapsed: bool):
		box.visible = not collapsed
		header.text = ("▸ " if collapsed else "▾ ") + title)
	_content.add_child(HSeparator.new())
	_content.add_child(header)
	_content.add_child(box)
	_sections[title] = header
	if collapsed:
		header.button_pressed = true # toggled handler hides the box
	return box


func _add_number(parent: Control, label: String, prop: String, mn: float, mx: float, step: float, tip := "") -> void:
	var s := EditorSpinSlider.new()
	s.tooltip_text = tip
	s.label = label
	s.min_value = mn
	s.max_value = mx
	s.step = step
	s.allow_greater = true
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.value_changed.connect(func(v: float):
		if not _can_edit_palette():
			return
		_set_field(prop, v)
		_mark_dirty())
	parent.add_child(s)
	_fields[prop] = s


func _add_check(parent: Control, label: String, prop: String, tip := "") -> void:
	var c := CheckBox.new()
	c.tooltip_text = tip
	c.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	c.text = label
	c.toggled.connect(func(v: bool):
		if not _can_edit_palette():
			return
		_set_field(prop, v)
		_mark_dirty())
	parent.add_child(c)
	_fields[prop] = c


func _add_option(parent: Control, label: String, prop: String, options: Array, tip := "") -> void:
	var row := HBoxContainer.new()
	var l := Label.new()
	l.text = label
	l.tooltip_text = tip
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	row.add_child(l)
	var o := OptionButton.new()
	o.tooltip_text = tip
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in options.size():
		o.add_item(options[i], i)
	o.item_selected.connect(func(i: int):
		if not _can_edit_palette():
			return
		if prop == "mirror_mode" and _palette.mirror_mode == 0 and i != 0 and _palette.mirror_center == Vector2.ZERO and plugin != null:
			_palette.mirror_center = plugin.view_center_local() # first time: line where you're looking
		_set_field(prop, i)
		_mark_dirty()
		refresh()
		if plugin != null:
			plugin.update_overlays())
	row.add_child(o)
	parent.add_child(row)
	_fields[prop] = o


## Opens a folded section (e.g. "Shape options" when the Shape tool is picked).
func open_section(title: String) -> void:
	var h: Button = _sections.get(title)
	if h != null and h.button_pressed:
		h.button_pressed = false


func _refresh_tile_status() -> void:
	if _tile_status == null or _palette == null or plugin == null:
		return
	_tile_icon.texture = plugin.tile_texture(_palette)
	_tile_icon.visible = _tile_icon.texture != null
	if not plugin.has_tilemap():
		_tile_status.text = "No TileMapLayer found in this scene, so this setting does nothing yet."
	else:
		_tile_status.text = "Lands on: " + plugin.tile_label(_palette)


func _on_pick_tile() -> void:
	if plugin == null or _palette == null:
		return
	if not plugin.has_tilemap():
		_tile_status.text = "Add a TileMapLayer with tiles to this scene first."
		return
	_tile_status.text = "Now click a tile in the 2D view… (Esc cancels)"
	plugin.start_tile_pick()


## Called by the plugin after a tile pick ("" = cancelled or no tile there).
func tile_pick_done(label: String) -> void:
	if label.is_empty():
		_refresh_tile_status()
		_tile_status.text += "\n(No tile picked.)"
	else:
		refresh()


func _on_any_tile() -> void:
	if _palette == null:
		return
	_palette.only_tile_source = -1
	_palette.only_tile_coords = Vector2i(-1, -1)
	_mark_dirty()
	refresh()


func _on_center_mirror() -> void:
	if _palette == null or plugin == null:
		return
	var c: Vector2 = plugin.view_center_local()
	undo_redo.create_action("Move mirror line", UndoRedo.MERGE_DISABLE, _palette)
	undo_redo.add_do_property(_palette, &"mirror_center", c.round())
	undo_redo.add_undo_property(_palette, &"mirror_center", _palette.mirror_center)
	undo_redo.add_do_method(self, &"refresh")
	undo_redo.add_undo_method(self, &"refresh")
	undo_redo.commit_action()
	plugin.update_overlays()


func _on_clear_layer() -> void:
	if _active_layer_root() == null:
		return
	var props := _layer.get_local_painted_props()
	if props.is_empty():
		_tools_status.text = "No local props to clear."
		return
	var root := ScatterLayer2D.scene_root_for(_layer)
	undo_redo.create_action("Clear scatter layer", UndoRedo.MERGE_DISABLE, root)
	for n in props:
		undo_redo.add_do_method(_layer, &"remove_child", n)
		undo_redo.add_undo_method(_layer, &"add_child", n)
		undo_redo.add_undo_method(_layer, &"move_child", n, n.get_index())
		undo_redo.add_undo_method(n, &"set_owner", root)
		if n.get_child_count() > 0:
			ScatterLayer2D.record_owner_undo(undo_redo, ScatterLayer2D.detached_owners(n))
		undo_redo.add_undo_reference(n)
	undo_redo.commit_action()
	_tools_status.text = "Removed %d props. Ctrl+Z brings them back." % props.size()


func _on_lock_props() -> void:
	if plugin == null or _active_layer_root() == null:
		return
	var n: int = plugin.lock_painted_props()
	# Lock changes metadata only. A scene undo leaves the child count intact.
	if n > 0 and undo_redo != null and not is_instance_valid(_lock_history):
		var root := EditorInterface.get_edited_scene_root()
		_lock_history = undo_redo.get_history_undo_redo(undo_redo.get_object_history_id(root))
		if _lock_history != null and not _lock_history.version_changed.is_connected(_history_changed):
			_lock_history.version_changed.connect(_history_changed)
	_stats_timer = 0.0
	_tools_status.text = ("Locked %d. These stay in the scene but leave the brush count. Ctrl+Z unlocks them." % n) if n > 0 else "No local props to lock."


func _add_color(parent: Control, label: String, prop: String) -> void:
	var row := HBoxContainer.new()
	var l := Label.new()
	l.text = label
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(l)
	var c := ColorPickerButton.new()
	c.custom_minimum_size = Vector2(64, 0) * _es
	c.tooltip_text = "Color mixed into every prop. White = the art's own colors."
	l.tooltip_text = c.tooltip_text
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	c.color_changed.connect(func(v: Color):
		if not _can_edit_palette():
			return
		_set_field(prop, v)
		_mark_dirty())
	row.add_child(c)
	parent.add_child(row)
	_fields[prop] = c


# ---------------------------------------------------------------- items

# Both list replacements and nested prop edits can change the brush mid-drag.
# Cancel immediately, even if rebuilding the rows must wait until the next frame.
func _on_props_changed() -> void:
	if _notice != null and not _writing_item:
		_notice.hide()
	if plugin != null:
		plugin.cancel_palette_input()
	if not _writing_item:
		_queue_rebuild()


# Keep the active control alive during a drag and mirror edits to shared rows
# without firing their callbacks or recording another edit.
func _sync_item_controls(item: ScatterItem, source: Control) -> void:
	for control in _item_controls.get(item, []):
		if control == source:
			continue
		if control is CheckBox:
			control.set_pressed_no_signal(item.enabled)
		elif control is EditorSpinSlider:
			control.set_value_no_signal(item.weight)


func _rebuild_items() -> void:
	for item: ScatterItem in _item_controls:
		item.changed.disconnect(_on_props_changed)
	_item_controls.clear()
	for c in _items_box.get_children():
		_items_box.remove_child(c)
		c.queue_free()
	if _palette == null:
		return
	var limit := Edition.max_items()
	for i in _palette.items.size():
		var item := _palette.items[i]
		if item == null:
			# Keep the original index so removing a gap never deletes its neighbour.
			var row := HBoxContainer.new()
			var label := Label.new()
			label.text = "Empty prop slot"
			label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			label.tooltip_text = "Remove this empty slot to make room for another prop."
			row.add_child(label)
			row.add_child(_remove_button(row, i, null))
			_items_box.add_child(row)
			continue
		if not _item_controls.has(item):
			_item_controls[item] = []
			item.changed.connect(_on_props_changed)
		_items_box.add_child(_make_item_row(item, i, limit >= 0 and i >= limit))


# List refreshes are deferred. An old button can still fire after a removal,
# a reorder, or a switch to another palette that shares the same item.
func _can_edit_row(row: Control, index: int, item: ScatterItem) -> bool:
	if row.get_parent() != _items_box or not _can_edit_palette():
		return false
	if _palette.items.size() != _items_box.get_child_count() or row.get_index() != index or _palette.items[index] != item:
		_queue_rebuild()
		return false
	return true


func _make_item_row(item: ScatterItem, index: int, locked: bool) -> Control:
	var row := HBoxContainer.new()
	row.set_drag_forwarding(Callable(), _can_drop, _drop)

	var thumb := TextureRect.new()
	thumb.custom_minimum_size = Vector2(32, 32) * _es
	thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	if item.texture != null:
		thumb.texture = item.texture
	elif item.scene != null and item.scene.resource_path != "":
		# Show the scene's first texture right away; the editor preview replaces it when ready.
		thumb.texture = item.get_thumbnail()
		EditorInterface.get_resource_previewer().queue_resource_preview(
			item.scene.resource_path, self, &"_on_preview", thumb)
	row.add_child(thumb)

	var on := CheckBox.new()
	on.button_pressed = item.enabled
	on.tooltip_text = "Ticked = this prop gets painted. Untick to skip it without removing it."
	if not item.is_valid():
		on.disabled = true
		on.tooltip_text = "This slot has no image or scene. Assign one in the Inspector or remove the slot."
	_item_controls[item].append(on)
	on.toggled.connect(func(v: bool):
		if not _can_edit_row(row, index, item):
			return
		_writing_item = true
		item.enabled = v
		_writing_item = false
		_sync_item_controls(item, on)
		_refresh_tutorial()
		_mark_dirty())
	row.add_child(on)

	var name_btn := Button.new()
	name_btn.text = item.get_display_name()
	name_btn.flat = true
	name_btn.clip_text = true
	name_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	name_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_btn.tooltip_text = "Click to open this prop in the Inspector. There, open Per-prop overrides and turn on Override Settings to give it its own size, tilt, color…\nSelect the scatter layer in the Scene dock to come back here."
	name_btn.pressed.connect(func():
		if not _can_edit_row(row, index, item):
			return
		EditorInterface.edit_resource(item)
		_show_inspector())
	row.add_child(name_btn)

	if locked:
		on.disabled = true
		name_btn.tooltip_text = "Lite paints the first %d props only." % Edition.max_items()
		on.tooltip_text = name_btn.tooltip_text
		name_btn.modulate.a = 0.5
	elif Edition.allows(&"weights"):
		var w := EditorSpinSlider.new()
		w.min_value = 0
		w.max_value = 100
		w.step = 0.1
		w.value = item.weight
		w.hide_slider = true
		w.tooltip_text = "How often this prop appears compared with the others. 2 = twice as often as a prop set to 1."
		w.custom_minimum_size = Vector2(56, 0) * _es
		_item_controls[item].append(w)
		w.value_changed.connect(func(v: float):
			if not _can_edit_row(row, index, item):
				return
			_writing_item = true
			item.weight = v
			_writing_item = false
			_sync_item_controls(item, w)
			_mark_dirty())
		row.add_child(w)

	row.add_child(_remove_button(row, index, item))
	return row


func _remove_button(row: Control, index: int, item: ScatterItem) -> Button:
	var rm := Button.new()
	rm.icon = get_theme_icon(&"Remove", &"EditorIcons")
	rm.flat = true
	rm.tooltip_text = "Remove from this list to free a slot. Props already painted stay in the scene. Ctrl+Z restores the entry."
	rm.pressed.connect(func():
		if _can_edit_row(row, index, item):
			_remove_item(index))
	return rm


## The Inspector often shares a tab group with this panel; bring it to the
## front so clicking a prop's name visibly opens it.
func _show_inspector() -> void:
	var child: Node = EditorInterface.get_inspector()
	var p := child.get_parent() if child != null else null
	while p != null:
		if p.is_class("EditorDock") and p.has_method(&"make_visible"):
			p.call(&"make_visible")
			return
		if p is TabContainer:
			var idx: int = p.get_tab_idx_from_control(child)
			if idx >= 0:
				p.current_tab = idx
			return
		child = p
		p = p.get_parent()


func _on_preview(_path: String, preview: Texture2D, _thumb: Texture2D, rect: Variant) -> void:
	if is_instance_valid(rect) and preview != null:
		rect.texture = preview


func _set_items(new_items: Array[ScatterItem], action: String, also := {}) -> void:
	var old_items: Array[ScatterItem] = _palette.items.duplicate()
	undo_redo.create_action(action, UndoRedo.MERGE_DISABLE, EditorInterface.get_edited_scene_root())
	for prop: String in also:
		undo_redo.add_do_property(_palette, prop, also[prop])
		undo_redo.add_undo_property(_palette, prop, _palette.get(prop))
	undo_redo.add_do_property(_palette, &"items", new_items)
	undo_redo.add_undo_property(_palette, &"items", old_items)
	undo_redo.commit_action()


func _remove_item(index: int) -> void:
	if _palette == null or index >= _palette.items.size():
		return
	var items: Array[ScatterItem] = _palette.items.duplicate()
	items.remove_at(index)
	_set_items(items, "Remove scatter prop")


# ---------------------------------------------------------------- drag and drop

func _accepted_paths(data: Variant) -> PackedStringArray:
	var out := PackedStringArray()
	if not (data is Dictionary and data.get("type") in ["files", "files_and_dirs"]):
		return out
	for path: String in data.get("files", []):
		if path.ends_with("/"):
			_collect_dir(path, out)
		elif _is_prop_file(path):
			out.append(path)
	return out


## A dropped folder adds every image and scene inside it (and its subfolders).
func _collect_dir(dir: String, out: PackedStringArray) -> void:
	var da := DirAccess.open(dir)
	if da == null:
		return
	for f in da.get_files():
		var path := dir.path_join(f)
		if not f.ends_with(".import") and not f.ends_with(".uid") and _is_prop_file(path):
			out.append(path)
	for sub in da.get_directories():
		if not sub.begins_with("."):
			_collect_dir(dir.path_join(sub) + "/", out)


func _is_prop_file(path: String) -> bool:
	var t := EditorInterface.get_resource_filesystem().get_file_type(path)
	if t.is_empty() and ResourceLoader.exists(path):
		# File cache not updated yet (e.g. right after an import): ask the loader.
		var res := load(path)
		t = res.get_class() if res != null else ""
	return t == "PackedScene" or ClassDB.is_parent_class(t, "Texture2D")


func _can_drop(_pos: Vector2, data: Variant) -> bool:
	if _palette == null or not data is Dictionary:
		return false
	# Folders are scanned on drop, not on every hover.
	for path: String in data.get("files", []):
		if path.ends_with("/") and data.get("type") == "files_and_dirs":
			return true
	return not _accepted_paths(data).is_empty()


func _drop(_pos: Vector2, data: Variant) -> void:
	_add_paths(_accepted_paths(data), "Add scatter props")


## Read packed data without creating nodes or running tool scripts on drop.
## Inherited scenes store the base scene in place of a root type.
static func _has_2d_root(scene: PackedScene) -> bool:
	while scene != null:
		var state := scene.get_state()
		if state.get_node_count() == 0:
			return false
		var kind := state.get_node_type(0)
		if not kind.is_empty():
			return ClassDB.is_parent_class(kind, &"Node2D")
		scene = state.get_node_instance(0)
	return false


## A folder may include the level itself, or a scene that instances it.
## Reuse results for shared subscenes within this drop only.
static func _includes_level(scene: PackedScene, level: String, checked: Dictionary) -> bool:
	if level.is_empty():
		return false
	if scene.resource_path == level:
		return true
	if checked.has(scene):
		return checked[scene]
	checked[scene] = false
	var state := scene.get_state()
	for i in state.get_node_count():
		if state.is_node_instance_placeholder(i):
			if state.get_node_instance_placeholder(i) == level:
				checked[scene] = true
				break
			continue
		var child := state.get_node_instance(i)
		if child != null and _includes_level(child, level, checked):
			checked[scene] = true
			break
	return checked[scene]


## Adds props from file paths (scenes or images), with undo. Turns Paint on
## when these are the first props, so the user can start right away.
func _add_paths(paths: PackedStringArray, action: String) -> void:
	if _palette == null:
		return
	var items: Array[ScatterItem] = _palette.items.duplicate()
	var was_empty := items.is_empty()
	var limit := Edition.max_items()
	var skipped := 0
	var bad_root := false
	var recursive := false
	var checked := {}
	var root := _active_layer_root()
	if root == null:
		return
	var level := root.scene_file_path
	for path in paths:
		if limit >= 0 and items.size() >= limit:
			skipped += 1
			continue
		var res := load(path)
		var item := ScatterItem.new()
		if res is PackedScene:
			if _includes_level(res, level, checked):
				recursive = true
				continue
			if not _has_2d_root(res):
				bad_root = true
				continue
			item.scene = res
		elif res is Texture2D:
			item.texture = res
		else:
			continue
		items.append(item)
	var messages := PackedStringArray()
	if paths.is_empty():
		messages.append("Drop images or scenes with a Node2D root, or a folder of them.")
	if recursive:
		messages.append("Skipped scenes that would place this level inside itself.")
	if bad_root:
		messages.append("Skipped scenes without a Node2D root. Use a 2D scene or an image.")
	if skipped > 0:
		messages.append("All %d Lite slots are full. Skipped %d. Use the minus button on a row, then drop your art again. Painted props stay." % [limit, skipped])
	if items.size() != _palette.items.size():
		var fit := _fit_to_props(items) if was_empty else {}
		_set_items(items, action, fit)
		if was_empty:
			start_painting.emit()
	# Show this drop's result after the list change clears the previous one.
	_notice.text = "\n".join(messages)
	_notice.visible = not messages.is_empty()


## Big art with the default Gap paints an overlapping blob, so when the first
## props come in, Gap and Brush size grow to fit them (never shrink), and images
## stand on their bottom edge (Pro). Undoable.
func _fit_to_props(items: Array[ScatterItem]) -> Dictionary:
	var total := 0.0
	var n := 0
	var images := false
	for item in items:
		images = images or item.texture != null
		var t := item.get_thumbnail()
		if t != null:
			total += maxf(t.get_width(), t.get_height())
			n += 1
	var out := {}
	# Images stand where you click (their base), so tall trees and small bushes
	# line up in a row and Y-sort draws the nearer one in front.
	if images and not _palette.anchor_at_feet and Edition.allows(&"feet_anchor"):
		out["anchor_at_feet"] = true
	if n == 0:
		return out
	var size := total / n * (_palette.scale_min + _palette.scale_max) * 0.5
	var gap := roundf(size * 0.6)
	if gap > _palette.min_spacing:
		out["min_spacing"] = gap
	var radius := roundf(gap * 1.5)
	if radius > _palette.radius:
		out["radius"] = radius
	return out


func _example_paths() -> PackedStringArray:
	var out := PackedStringArray()
	for path: String in EXAMPLE_PROPS:
		if ResourceLoader.exists(path):
			out.append(path)
	return out


func _use_example_props() -> void:
	var paths := _example_paths()
	if Edition.max_items() >= 0 and paths.size() > Edition.max_items():
		paths = paths.slice(0, Edition.max_items()) # Lite: no "limit" warning for the examples
	_add_paths(paths, "Use example scatter props")


# ---------------------------------------------------------------- presets (Pro)

func _assign_palette(p: ScatterPalette, action: String) -> void:
	if _active_layer_root() == null:
		return
	undo_redo.create_action(action, UndoRedo.MERGE_DISABLE, _layer)
	undo_redo.add_do_property(_layer, &"palette", p)
	undo_redo.add_undo_property(_layer, &"palette", _layer.palette)
	undo_redo.commit_action()
	_bind_palette(p)
	settings_changed.emit()


func _on_new_palette() -> void:
	_assign_palette(ScatterPalette.new(), "New scatter palette")


func _on_load_palette() -> void:
	pass

func _on_save_palette() -> void:
	pass


func _open_dialog(mode: EditorFileDialog.FileMode, cb: Callable) -> void:
	for c in _file_dialog.file_selected.get_connections():
		_file_dialog.file_selected.disconnect(c.callable)
	_file_dialog.file_mode = mode
	_file_dialog.file_selected.connect(cb, CONNECT_ONE_SHOT)
	_file_dialog.popup_file_dialog()
