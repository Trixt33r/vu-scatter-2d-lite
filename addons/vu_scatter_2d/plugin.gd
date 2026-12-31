@tool
extends EditorPlugin
## Vu Scatter 2D: brush-paint props onto a ScatterLayer2D in the 2D viewport.

const Edition := preload("res://addons/vu_scatter_2d/edition.gd")
const Sampler := preload("res://addons/vu_scatter_2d/core/sampler.gd")
const Placer := preload("res://addons/vu_scatter_2d/core/placer.gd")
const Toolbar := preload("res://addons/vu_scatter_2d/editor/toolbar.gd")
const Dock := preload("res://addons/vu_scatter_2d/editor/dock.gd")
const ICON_PATH := "res://addons/vu_scatter_2d/icons/scatter_layer_2d.svg"

const Mode := Toolbar.Mode
enum Stroke { PAINT, ERASE, REROLL }

const PAINT_COLOR := Color(0.45, 0.85, 0.55)
const ERASE_COLOR := Color(1.0, 0.45, 0.4)
const REROLL_COLOR := Color(0.55, 0.7, 1.0)
const PANEL_MENU_ITEM := "Show Vu Scatter panel" # Project > Tools

var _toolbar: Toolbar
var _editor_visible := false
var _dock: Dock
var _dock_wrapper: Control # EditorDock on 4.6+, else null
var _layer: ScatterLayer2D
var _post_cache := {} # texture -> width of the post at its left end (0 = none)
var _icon: Texture2D
# Godot 4.7+ has its own Scene Paint tool (B) in the 2D toolbar. It reacts to
# the same clicks, so we switch it off while a Vu Scatter mode is on, and turn
# our mode off when the user picks it.
var _godot_paint_btn: Button
var _godot_select_btn: Button
var _mode: int = Mode.NONE

# Brush cursor
var _mouse_screen := Vector2.ZERO
var _mouse_in_view := false

# Current stroke
var _stroking := false
var _stroke_kind: int = Stroke.PAINT
var _stroke_layer: ScatterLayer2D
var _stroke_history_id: int
var _stroke_nodes: Array[Node2D] = [] # added (paint), removed (erase) or touched (re-roll)
var _erase_owners := {}
var _erase_indices := {} # Index at removal. Reinsert in reverse removal order.
var _stroke_old := {} # re-roll: node -> {scale, rotation, modulate} before the stroke
var _stroke_hash: Sampler
var _stroke_cell := Vector2.ZERO # snap cell for this stroke, ZERO = no snap
var _last_dab := Vector2.INF
var _rng := RandomNumberGenerator.new()
var _stroke_count := 0
var _name_counter := 0
var _line_start := Vector2.INF # Line tool: drag start in layer space, INF = not dragging
var _line_end := Vector2.ZERO
var _line_seed := 0
var _fill_points := PackedVector2Array() # Fill area: the outline drawn so far (layer space)
var _picking_tile := false # next click picks the tile type for "only on this tile"


func _enter_tree() -> void:
	# load(), not preload(): on a project's first open the SVG isn't imported yet.
	_icon = load(ICON_PATH) if ResourceLoader.exists(ICON_PATH) else null
	_toolbar = Toolbar.new()
	_toolbar.visible = false
	_toolbar.mode_changed.connect(func(mode: int):
		if _has_canvas_target():
			_set_mode(mode)
		else:
			_toolbar.set_mode(_mode))
	_toolbar.hint_changed.connect(update_overlays)
	_toolbar.tool_key.connect(func(e: InputEventKey):
		if _has_canvas_target() and _tool_shortcut(e):
			_toolbar.get_viewport().set_input_as_handled())
	add_control_to_container(CONTAINER_CANVAS_EDITOR_MENU, _toolbar)

	_hook_godot_scene_paint.call_deferred()

	_dock = Dock.new()
	_dock.undo_redo = get_undo_redo()
	_dock.plugin = self
	_dock.settings_changed.connect(_on_settings_changed)
	_dock.start_painting.connect(func(): _set_mode(Mode.PAINT))
	_add_dock()
	add_tool_menu_item(PANEL_MENU_ITEM, _focus_dock)
	# First time: show the dock (it can open behind the Inspector).
	_focus_dock_if_new.call_deferred()


func _focus_dock_if_new() -> void:
	if is_instance_valid(_dock) and _dock.is_new_user():
		_focus_dock()


func _exit_tree() -> void:
	_cancel_stroke()
	if is_instance_valid(_godot_paint_btn) and _godot_paint_btn.toggled.is_connected(_on_godot_paint_toggled):
		_godot_paint_btn.toggled.disconnect(_on_godot_paint_toggled)
	if is_instance_valid(_toolbar):
		remove_control_from_container(CONTAINER_CANVAS_EDITOR_MENU, _toolbar)
		_toolbar.queue_free()
	remove_tool_menu_item(PANEL_MENU_ITEM)
	_remove_dock()
	_toolbar = null
	_dock = null
	_layer = null


## 4.6+ uses the EditorDock API; 4.4-4.5 use add_control_to_dock.
func _add_dock() -> void:
	if ClassDB.class_exists(&"EditorDock") and has_method(&"add_dock"):
		_dock_wrapper = ClassDB.instantiate(&"EditorDock")
		_dock_wrapper.name = "VuScatter2D"
		_dock_wrapper.set(&"title", "Vu Scatter")
		_dock_wrapper.set(&"layout_key", "vu_scatter_2d")
		_dock_wrapper.set(&"dock_icon", _icon)
		_dock_wrapper.add_child(_dock)
	_place_dock(false)


func _place_dock(left: bool) -> void:
	if is_instance_valid(_dock_wrapper):
		var slot := &"DOCK_SLOT_LEFT_UR" if left else &"DOCK_SLOT_RIGHT_UL"
		_dock_wrapper.set(&"default_slot", ClassDB.class_get_integer_constant(&"EditorDock", slot))
		call(&"add_dock", _dock_wrapper)
	else:
		add_control_to_dock(DOCK_SLOT_LEFT_UR if left else DOCK_SLOT_RIGHT_UL, _dock)
		if _icon != null and has_method(&"set_dock_tab_icon"):
			call(&"set_dock_tab_icon", _dock, _icon)


# The editor's own minimum width can put the right dock outside a small
# window. Keep the same controls and state, and leave floating docks alone.
var _clipped_frames := 0


func _process(_delta: float) -> void:
	if not is_instance_valid(_dock) or not _dock.is_visible_in_tree() or _stroking or _dock._creating_scene:
		_clipped_frames = 0
		return
	var rect := _dock.get_global_rect()
	var width := _dock.get_viewport_rect().size.x
	if width < 500 or rect.position.x < width * 0.5 or rect.end.x <= width + 1 or _dock.get_window() != EditorInterface.get_base_control().get_window():
		_clipped_frames = 0
		return
	# Ignore temporary geometry during startup, tab changes and resizing.
	_clipped_frames += 1
	if _clipped_frames < 4:
		return
	_clipped_frames = 0
	if is_instance_valid(_dock_wrapper):
		call(&"remove_dock", _dock_wrapper)
	else:
		remove_control_from_docks(_dock)
	_place_dock(true)
	_focus_dock()


func _remove_dock() -> void:
	if is_instance_valid(_dock_wrapper):
		call(&"remove_dock", _dock_wrapper)
		_dock_wrapper.queue_free()
	elif is_instance_valid(_dock):
		remove_control_from_docks(_dock)
		_dock.queue_free()
	_dock_wrapper = null


func _get_plugin_name() -> String:
	return "Vu Scatter 2D"


func _get_plugin_icon() -> Texture2D:
	return _icon


func _handles(object: Object) -> bool:
	return object is ScatterLayer2D


func _edit(object: Object) -> void:
	if object != _layer:
		_finish_layer_input()
	_layer = object as ScatterLayer2D
	if _layer != null and not is_instance_valid(_godot_paint_btn):
		_hook_godot_scene_paint()
	if _layer_in_active_scene() and _layer.palette == null:
		# Fresh layer: give it a palette and Y-sort, like the spec's defaults.
		_layer.palette = ScatterPalette.new()
		_layer.y_sort_enabled = true
		EditorInterface.mark_scene_as_unsaved()
	# Selecting a layer (again) brings the panel forward, e.g. after a prop was
	# opened in the Inspector, which shares its tab group.
	var show := _layer != null and _dock != null and (_layer != _dock._layer or not _dock.is_visible_in_tree())
	if _dock != null:
		_dock.set_layer(_layer)
	if show:
		_focus_dock()
	_on_settings_changed()


## Brings the Vu Scatter dock tab to the front so the palette is visible.
## On 4.6+ the user can close the dock; this reopens it.
func _focus_dock() -> void:
	if is_instance_valid(_dock_wrapper) and _dock_wrapper.has_method(&"make_visible"):
		if _dock_wrapper.has_method(&"open") and not _dock.is_visible_in_tree():
			_dock_wrapper.call(&"open")
		_dock_wrapper.call(&"make_visible")
		return
	var child: Node = _dock
	var p := _dock.get_parent()
	while p != null and not p is TabContainer:
		child = p
		p = p.get_parent()
	if p is TabContainer:
		var idx: int = p.get_tab_idx_from_control(child)
		if idx >= 0:
			p.current_tab = idx


func _make_visible(visible: bool) -> void:
	_editor_visible = visible
	if _toolbar != null:
		_toolbar.visible = visible and _palette() != null
	if not visible:
		_finish_layer_input()
		_set_mode(Mode.NONE)
		if _dock != null:
			_dock.set_layer(null)


## Finds the 2D editor's Select and Scene Paint buttons by their editor icons.
## Scene Paint only exists on 4.7+; on older versions this finds nothing.
func _hook_godot_scene_paint() -> void:
	if is_instance_valid(_godot_paint_btn) or Engine.get_version_info().hex < 0x040700:
		return
	# 4.8 nests its 2D workspace inside the editor main screen.
	var cie: Node = null
	for workspace in EditorInterface.get_base_control().find_children("2D", "", true, false):
		if workspace.get_parent().get_class() == "EditorMainScreen" or workspace.get_class() == "CanvasItemEditor":
			cie = workspace
			break
	if cie == null:
		for child in EditorInterface.get_editor_main_screen().get_children(true):
			if child.get_class() == "CanvasItemEditor":
				cie = child
				break
	if cie == null:
		return
	var theme := EditorInterface.get_editor_theme()
	if not theme.has_icon(&"Paint", &"EditorIcons"):
		return
	var paint_icon := theme.get_icon(&"Paint", &"EditorIcons")
	var select_icon := theme.get_icon(&"ToolSelect", &"EditorIcons")
	for b: Button in cie.find_children("*", "Button", true, false):
		if not b.toggle_mode:
			continue
		if b.icon == paint_icon and _godot_paint_btn == null:
			_godot_paint_btn = b
		elif b.icon == select_icon and _godot_select_btn == null:
			_godot_select_btn = b
	if _godot_paint_btn != null and _godot_select_btn != null:
		_godot_paint_btn.toggled.connect(_on_godot_paint_toggled)
	else:
		_godot_paint_btn = null
		_godot_select_btn = null


func _on_godot_paint_toggled(on: bool) -> void:
	if on and _mode != Mode.NONE:
		_set_mode(Mode.NONE)


func _turn_off_godot_scene_paint() -> void:
	if is_instance_valid(_godot_paint_btn) and _godot_paint_btn.button_pressed and is_instance_valid(_godot_select_btn):
		_godot_select_btn.button_pressed = true
		_godot_select_btn.pressed.emit()


func _set_mode(mode: int) -> void:
	_end_stroke()
	if mode == Mode.REROLL and not Edition.allows(&"reroll"):
		mode = Mode.NONE
	if mode == Mode.LINE and not Edition.allows(&"line"):
		mode = Mode.NONE
	if mode == Mode.LINE and _dock != null:
		_dock.open_section("Shape options")
	_line_start = Vector2.INF
	if mode != Mode.NONE:
		_turn_off_godot_scene_paint()
	_mode = mode
	if _toolbar != null:
		_toolbar.set_mode(mode)
	if _dock != null:
		_dock.set_tutorial_mode(mode)
	update_overlays()


func _on_settings_changed() -> void:
	if _toolbar == null:
		return
	var p := _palette()
	_toolbar.visible = _editor_visible and p != null
	if p != null:
		_toolbar.set_radius(p.radius)
		var active := p.get_active_items()
		var hint := Dock.inactive_prop_hint(p) if active.is_empty() else ""
		_toolbar.set_props(active, hint, p.erase_only_palette)
	update_overlays()


## The root of the scene the layer belongs to. Painted props are owned by it,
## whichever scene tab happens to be active.
static func _scene_root_of(layer: Node) -> Node:
	return ScatterLayer2D.scene_root_for(layer)


func _palette() -> ScatterPalette:
	return _layer.palette if is_instance_valid(_layer) else null


# ---------------------------------------------------------------- input

# Selection notifications can lag behind a scene tab switch. Never interpret
# the new canvas's coordinates or shortcuts against the old layer.
func _layer_in_active_scene() -> bool:
	var root := EditorInterface.get_edited_scene_root()
	return is_instance_valid(_layer) and root != null and (root == _layer or root.is_ancestor_of(_layer))


func _has_canvas_target() -> bool:
	return _toolbar != null and _toolbar.visible and _palette() != null and _layer_in_active_scene()


# Run before the editor handles its history shortcuts. A live brush stroke
# isn't in the scene history until release, so Undo would hit an older action.
func _input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed) or event.echo:
		return
	if not _stroking:
		return
	if not _has_canvas_target():
		return
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit:
		return
	if event.is_action_pressed("ui_undo", false, true):
		# An empty stroke has no history entry. Protect the previous action.
		if _stroke_nodes.is_empty():
			get_viewport().set_input_as_handled()
		_end_stroke()
		return
	elif event.is_action_pressed("ui_redo", false, true):
		# Committing now would discard the redo branch.
		var manager := get_undo_redo()
		var history := manager.get_history_undo_redo(manager.get_object_history_id(_scene_root_of(_layer)))
		if not history.has_redo():
			return
		_cancel_stroke()
	else:
		return
	update_overlays()


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		if _toolbar != null and is_inside_tree():
			_end_stroke()
			_mouse_in_view = false
			update_overlays()


func _finish_layer_input() -> void:
	_end_stroke()
	_mouse_in_view = false
	_picking_tile = false


## A palette assignment can itself be inside Undo/Redo. Revert live edits
## without opening a nested action or carrying the drag into the new brush.
func cancel_palette_input() -> void:
	_cancel_stroke()


func _forward_canvas_gui_input(event: InputEvent) -> bool:
	if not _has_canvas_target():
		_finish_layer_input()
		return false
	# A new press or motion without the left button means we missed a release.
	if _stroking:
		if event is InputEventMouseMotion and not (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
			_end_stroke()
			update_overlays()
		elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			if event.canceled:
				_end_stroke()
				update_overlays()
				return false
			if event.pressed:
				_end_stroke()
	if _picking_tile:
		if event is InputEventMouseMotion:
			_mouse_screen = event.position
			_mouse_in_view = true
			update_overlays()
			return false
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
			_pick_tile(_to_local(event.position))
			return true
		if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
			_picking_tile = false
			_dock.tile_pick_done("")
			update_overlays()
			return true
	if _tool_shortcut(event):
		return true
	if _mode == Mode.NONE:
		return false

	if event is InputEventMouseMotion:
		_mouse_screen = event.position
		_mouse_in_view = true
		update_overlays()
		if _line_start != Vector2.INF:
			if _shape() == Toolbar.Shape.FILL:
				var lp := _to_local(event.position)
				if _fill_points.is_empty() or _fill_points[-1].distance_to(lp) > 4.0 / absf(_canvas_xform().get_scale().x):
					_fill_points.append(lp)
				_line_end = lp
			else:
				_line_end = _constrain_line(_line_start, _line_snap(_to_local(event.position)), event.shift_pressed)
			return true
		if _stroking:
			_stroke_dab(_to_local(event.position), false)
			return true
		return false

	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return false # wheel / middle / right keep zoom, pan, context menu
		_mouse_screen = mb.position
		if mb.pressed:
			if mb.ctrl_pressed or mb.alt_pressed or mb.meta_pressed:
				return false
			if _mode == Mode.SINGLE:
				_place_single(_to_local(mb.position))
			elif _mode == Mode.LINE:
				_line_start = _line_snap(_to_local(mb.position))
				_line_end = _line_start
				_line_seed = randi()
				_fill_points = PackedVector2Array([_to_local(mb.position)])
				update_overlays()
			else:
				var kind := Stroke.PAINT
				if _mode == Mode.ERASE or (_mode == Mode.PAINT and mb.shift_pressed):
					kind = Stroke.ERASE
				elif _mode == Mode.REROLL:
					kind = Stroke.REROLL
				_begin_stroke(kind)
				_stroke_dab(_to_local(mb.position), true)
			return true
		if _line_start != Vector2.INF:
			if _shape() == Toolbar.Shape.FILL:
				_fill_points.append(_to_local(mb.position))
				_place_fill()
			else:
				_line_end = _constrain_line(_line_start, _line_snap(_to_local(mb.position)), mb.shift_pressed)
				_place_line()
			return true
		if _stroking:
			_end_stroke()
			return true
		return false

	if event is InputEventKey and event.pressed:
		var k := event as InputEventKey
		if k.ctrl_pressed or k.alt_pressed or k.meta_pressed:
			return false
		match k.keycode:
			KEY_BRACKETLEFT, KEY_BRACKETRIGHT:
				var p := _palette()
				var f := 1.0 / 1.15 if k.keycode == KEY_BRACKETLEFT else 1.15
				p.radius = clampf(p.radius * f, 4.0, 4096.0)
				EditorInterface.mark_scene_as_unsaved()
				_dock.refresh()
				_on_settings_changed()
				return true
			KEY_ESCAPE:
				if not k.echo and _line_start != Vector2.INF:
					_line_start = Vector2.INF # cancel the row, stay in Line mode
					update_overlays()
					return true
				if not k.echo:
					_set_mode(Mode.NONE)
					return true
	return false


## Shortcuts familiar from drawing apps (Photoshop, Krita, Aseprite), only while
## a scatter layer is selected: B brush, E eraser (only with a tool on, so Godot's
## E = rotate still works otherwise), P place one, Shift+B shuffle, U shapes
## (Shift+U = next shape), L fill area.
func _tool_shortcut(event: InputEvent) -> bool:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return false
	var k := event as InputEventKey
	if k.ctrl_pressed or k.alt_pressed or k.meta_pressed or _stroking or _line_start != Vector2.INF:
		return false
	if k.shift_pressed and k.keycode != KEY_U and k.keycode != KEY_B:
		return false
	match k.keycode:
		KEY_B:
			if k.shift_pressed: # Shift+B: Shuffle (Pro), the brush's other job
				if not Edition.allows(&"reroll"):
					return false
				_set_mode(Mode.REROLL)
			else:
				_set_mode(Mode.PAINT)
			return true
		KEY_P:
			_set_mode(Mode.SINGLE)
			return true
		KEY_E:
			if _mode == Mode.NONE:
				return false
			_set_mode(Mode.ERASE)
			return true
		KEY_U:
			if not Edition.allows(&"line"):
				return false
			# U keeps the picked shape (pressing it twice must not change it);
			# Shift+U steps to the next outline shape, like Photoshop.
			if k.shift_pressed:
				_toolbar.set_shape((_toolbar.shape + 1) % Toolbar.Shape.FILL)
			elif _toolbar.shape == Toolbar.Shape.FILL:
				_toolbar.set_shape(Toolbar.Shape.LINE)
			_set_mode(Mode.LINE)
			return true
		KEY_L:
			if not Edition.allows(&"line"):
				return false
			_toolbar.set_shape(Toolbar.Shape.FILL)
			_set_mode(Mode.LINE)
			return true
	return false


func _canvas_xform() -> Transform2D:
	return EditorInterface.get_editor_viewport_2d().global_canvas_transform * _layer.global_transform


func _to_local(screen_pos: Vector2) -> Vector2:
	return _canvas_xform().affine_inverse() * screen_pos


# ---------------------------------------------------------------- overlay

## "What to do next" for the current tool, at the bottom of the 2D view while a
## scatter layer is selected (the toolbar has no room for long text).
func _draw_hint_bar(overlay: Control, es: float) -> void:
	if _toolbar == null:
		return
	var text: String = _toolbar.hint_text()
	if text.is_empty():
		return
	var font := overlay.get_theme_default_font()
	var fs := roundi(14 * es)
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var pad := Vector2(10, 6) * es
	w = minf(ceilf(w), maxf(1, overlay.size.x - 2 * pad.x - 12 * es))
	var h := font.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_CENTER, w, fs).y
	var box := Rect2(Vector2((overlay.size.x - w) * 0.5 - pad.x, overlay.size.y - h - pad.y * 2 - 22 * es), Vector2(w, h) + pad * 2)
	overlay.draw_rect(box, Color(0, 0, 0, 0.6))
	overlay.draw_multiline_string(font, box.position + Vector2(pad.x, pad.y + font.get_ascent(fs)), text, HORIZONTAL_ALIGNMENT_CENTER, w, fs, -1, Color(1, 1, 1, 0.9))


func _forward_canvas_draw_over_viewport(overlay: Control) -> void:
	if not _has_canvas_target():
		return
	var es := EditorInterface.get_editor_scale()
	if _picking_tile:
		overlay.draw_string(overlay.get_theme_default_font(), _mouse_screen + Vector2(14, -14) * es,
			"Click a tile to pick its type (Esc cancels)", HORIZONTAL_ALIGNMENT_LEFT, -1, roundi(14 * es), PAINT_COLOR)
		return
	_draw_tool_overlay(overlay, es)
	_draw_hint_bar(overlay, es) # last, so mirror lines and brush circles never cross the text


func _draw_tool_overlay(overlay: Control, es: float) -> void:
	var p := _palette()
	if _mode == Mode.NONE:
		return
	_draw_mirror_lines(overlay, es)
	if not _mouse_in_view:
		return
	if _mode == Mode.LINE:
		_draw_line_overlay(overlay, es)
	elif _mode == Mode.SINGLE:
		var s := 8.0 * es
		var at := _mouse_screen
		var cell := _cell_size()
		if cell != Vector2.ZERO:
			at = _canvas_xform() * _snap(_to_local(_mouse_screen), cell)
		overlay.draw_line(at - Vector2(s, 0), at + Vector2(s, 0), PAINT_COLOR, 2 * es)
		overlay.draw_line(at - Vector2(0, s), at + Vector2(0, s), PAINT_COLOR, 2 * es)
	else:
		var col := PAINT_COLOR
		if _mode == Mode.REROLL:
			col = REROLL_COLOR
		elif _mode == Mode.ERASE or (_stroking and _stroke_kind == Stroke.ERASE) or Input.is_key_pressed(KEY_SHIFT):
			col = ERASE_COLOR
		var r := p.radius * absf(_canvas_xform().get_scale().x)
		overlay.draw_arc(_mouse_screen, r, 0.0, TAU, 64, col, 2.0 * es, true)
		overlay.draw_circle(_mouse_screen, 2.0 * es, col)
		for m in _mirrors(_to_local(_mouse_screen)):
			overlay.draw_arc(_canvas_xform() * m, r, 0.0, TAU, 64, Color(col, 0.45), 1.5 * es, true)
	if p.get_active_items().is_empty() and (_mode == Mode.PAINT or _mode == Mode.SINGLE or _mode == Mode.LINE):
		var font := overlay.get_theme_default_font()
		overlay.draw_string(font, _mouse_screen + Vector2(12, -12) * es,
			_toolbar.hint_text(), HORIZONTAL_ALIGNMENT_LEFT, -1,
			roundi(14 * es), ERASE_COLOR)


# ---------------------------------------------------------------- grid snap

## Snap cell for the current layer, or Vector2.ZERO when snapping is off.
func _cell_size() -> Vector2:
	return Vector2.ZERO


static func _snap(p: Vector2, cell: Vector2) -> Vector2:
	return (Vector2(floorf(p.x / cell.x), floorf(p.y / cell.y)) + Vector2(0.5, 0.5)) * cell


# ---------------------------------------------------------------- strokes

func _seed_rng() -> void:
	_stroke_count += 1
	var p := _palette()
	if p.random_seed != 0:
		_rng.seed = hash([p.random_seed, _stroke_count])
	else:
		_rng.randomize()


func _build_hash(layer: ScatterLayer2D, local_only := false) -> Sampler:
	var p := layer.palette
	var h := Sampler.new(maxf(p.min_spacing, p.radius * 0.25))
	var props := layer.get_local_painted_props() if local_only else layer.get_painted_props()
	for n in props:
		h.insert(n)
	return h


func _begin_stroke(kind: int) -> void:
	_stroking = true
	_stroke_kind = kind
	_stroke_layer = _layer
	_stroke_history_id = get_undo_redo().get_object_history_id(_scene_root_of(_layer))
	_stroke_nodes.clear()
	_stroke_old.clear()
	_erase_indices.clear()
	_erase_owners.clear()
	_stroke_hash = _build_hash(_layer, kind != Stroke.PAINT)
	_stroke_cell = _cell_size()
	_last_dab = Vector2.INF
	_seed_rng()


func _stroke_dab(local: Vector2, force: bool) -> void:
	if not _stroking or not is_instance_valid(_stroke_layer):
		return
	var p := _stroke_layer.palette
	var step := maxf(p.radius * 0.35, 1.0)
	if not force and _last_dab.distance_to(local) < step:
		return
	_last_dab = local
	match _stroke_kind:
		Stroke.ERASE:
			for at in [local] + _mirrors(local):
				_erase_dab(at, p)
		Stroke.REROLL:
			for at in [local] + _mirrors(local):
				_reroll_dab(at, p)
		_:
			_paint_dab(local, p) # mirrored copies are made per prop, see _add_mirror_copies


func _paint_dab(center: Vector2, p: ScatterPalette) -> void:
	if p.get_active_items().is_empty():
		return
	var target := p.density * PI * p.radius * p.radius / 10000.0
	var existing := _stroke_hash.query_circle(center, p.radius).size()
	var need_f := target - existing
	if need_f <= 0.0:
		return
	var need := floori(need_f)
	if _rng.randf() < need_f - need:
		need += 1
	var points: PackedVector2Array
	if _stroke_cell != Vector2.ZERO:
		points = _snapped_points(center, p, need)
	else:
		points = _stroke_hash.sample(_rng, center, p.radius, need, p.min_spacing)
	for pos in points:
		var node := _spawn(pos, p)
		if node != null:
			_stroke_hash.insert(node)
			_stroke_nodes.append(node)
			for copy in _add_mirror_copies(node, _stroke_layer, _stroke_hash):
				_stroke_nodes.append(copy)


## Free cell centres inside the brush, picked at random, at most `need`.
## A cell is taken if a painted prop sits within half a cell of its centre.
func _snapped_points(_center: Vector2, _p: ScatterPalette, _need: int) -> PackedVector2Array:
	return PackedVector2Array()


## The paint marker proves brush ownership, but its path can go stale on move.
## Use live links for matching. A scene rooted at a Sprite2D is still a scene.
static func _prop_key(node: Node2D) -> Variant:
	if not node.scene_file_path.is_empty():
		return node.scene_file_path
	if node is Sprite2D and node.texture != null and not node.has_meta(&"_vu_scatter_base"):
		return _source_key(node.texture)
	return null


static func _source_key(source: Resource) -> Variant:
	# Distinct embedded textures can both have empty paths before the first save.
	if source.resource_path.is_empty():
		return source
	return source.resource_path


static func _source_items(items: Array[ScatterItem]) -> Dictionary:
	var result := {}
	for item in items:
		if item == null or not item.is_valid():
			continue
		var key = _source_key(item.get_source())
		if not result.has(key):
			result[key] = item
	return result


func _erase_dab(center: Vector2, p: ScatterPalette) -> void:
	var only := _source_items(p.get_active_items()) if p.erase_only_palette else {}
	var local_root := _scene_root_of(_stroke_layer)
	for n in _stroke_hash.query_circle(center, p.radius):
		if n.owner != local_root:
			continue
		if p.erase_only_palette and not only.has(_prop_key(n)):
			continue
		if _rng.randf() > p.erase_strength:
			continue
		_erase_indices[n] = n.get_index()
		if n.get_child_count() > 0:
			_erase_owners[n] = ScatterLayer2D.detached_owners(n)
		_stroke_hash.remove(n)
		_stroke_layer.remove_child(n)
		_stroke_nodes.append(n)


func _reroll_dab(_center: Vector2, _p: ScatterPalette) -> void:
	pass


func _spawn(pos: Vector2, p: ScatterPalette) -> Node2D:
	if not _tile_ok(pos, _stroke_layer if _stroking else _layer):
		return null
	var item := p.pick_item(_rng)
	if item == null:
		return null
	var node := Placer.build(item, p, _rng, pos)
	if node == null:
		return null
	var layer := _stroke_layer if _stroking else _layer
	node.name = _unique_name(layer, item.get_display_name())
	layer.add_child(node)
	node.owner = _scene_root_of(layer)
	return node


## Cheap readable names without add_child(force_readable_name), which is slow.
func _unique_name(layer: Node, base: String) -> String:
	base = base.validate_node_name()
	if base.is_empty():
		base = "Prop"
	var n := "%s_%d" % [base, _name_counter]
	while layer.has_node(NodePath(n)):
		_name_counter += 1
		n = "%s_%d" % [base, _name_counter]
	_name_counter += 1
	return n


func _place_single(local: Vector2) -> void:
	var p := _palette()
	var cell := _cell_size()
	if cell != Vector2.ZERO:
		local = _snap(local, cell)
		# One prop per cell.
		var h := _build_hash(_layer)
		if h.has_within(local, maxf(minf(cell.x, cell.y) * 0.5 - 0.01, 0.01)):
			return
	_seed_rng()
	var node := _spawn(local, p)
	if node == null:
		return
	var nodes: Array[Node2D] = [node]
	nodes.append_array(_add_mirror_copies(node, _layer, null))
	_record_add_remove(nodes, _layer, false)
	if _dock != null:
		_dock.mark_step("painted")


# ---------------------------------------------------------------- shape tool

# The shared toolbar calls these hooks. Lite has no shape or mirror engines.
func _shape() -> int:
	return 0

func _line_snap(local: Vector2) -> Vector2:
	return local

func _constrain_line(_from: Vector2, to: Vector2, _shift: bool) -> Vector2:
	return to

func _draw_line_overlay(_overlay: Control, _es: float) -> void:
	pass

func _place_line() -> void:
	pass

func _place_fill() -> void:
	pass

func _mirrors(_pos: Vector2) -> Array:
	return []

func _add_mirror_copies(_node: Node2D, _layer_arg: ScatterLayer2D, _h: Sampler) -> Array[Node2D]:
	return []

func _draw_mirror_lines(_overlay: Control, _es: float) -> void:
	pass


func view_center_local() -> Vector2:
	if not is_instance_valid(_layer):
		return Vector2.ZERO
	var vp := EditorInterface.get_editor_viewport_2d()
	return _canvas_xform().affine_inverse() * (Vector2(vp.size) * 0.5)


# ---------------------------------------------------------------- only on tiles

## The TileMapLayer used by "Only on my TileMap": a sibling first, else the first in the scene.
func _tile_ok(_pos: Vector2, _target: ScatterLayer2D) -> bool:
	return true

func start_tile_pick() -> void:
	pass

func _pick_tile(_local: Vector2) -> void:
	pass

func tile_label(_p: ScatterPalette) -> String:
	return ""

func tile_texture(_p: ScatterPalette) -> Texture2D:
	return null

func has_tilemap() -> bool:
	return false


func lock_painted_props() -> int:
	if not is_instance_valid(_layer):
		return 0
	var props := _layer.get_local_painted_props()
	if props.is_empty():
		return 0
	var ur := get_undo_redo()
	ur.create_action("Lock scatter props", UndoRedo.MERGE_DISABLE, _scene_root_of(_layer))
	for n in props:
		ur.add_do_method(n, &"remove_meta", ScatterLayer2D.PAINTED_META)
		ur.add_undo_method(n, &"set_meta", ScatterLayer2D.PAINTED_META, n.get_meta(ScatterLayer2D.PAINTED_META))
	ur.commit_action()
	return props.size()


func _end_stroke() -> void:
	if not _stroking:
		return
	# Godot can switch tabs before it reports the selection change. A detached
	# scene then resolves to the global history, where Undo cannot reach this stroke.
	if is_instance_valid(_stroke_layer) and get_undo_redo().get_object_history_id(_scene_root_of(_stroke_layer)) != _stroke_history_id:
		_cancel_stroke()
		update_overlays()
		return
	_stroking = false
	if is_instance_valid(_stroke_layer) and not _stroke_nodes.is_empty():
		match _stroke_kind:
			Stroke.REROLL:
				_record_reroll(_stroke_nodes.duplicate())
			_:
				_record_add_remove(_stroke_nodes.duplicate(), _stroke_layer, _stroke_kind == Stroke.ERASE)
		if _dock != null:
			_dock.mark_step("erased" if _stroke_kind == Stroke.ERASE else "painted")
	_stroke_nodes.clear()
	_stroke_old.clear()
	_erase_indices.clear()
	_erase_owners.clear()
	_stroke_hash = null
	_stroke_layer = null
	update_overlays()


## Revert live changes when the plugin or the original history becomes unavailable.
func _cancel_stroke() -> void:
	if not _stroking:
		return
	_stroking = false
	if is_instance_valid(_stroke_layer):
		if _stroke_kind == Stroke.ERASE:
			_stroke_nodes.reverse()
		for n in _stroke_nodes:
			match _stroke_kind:
				Stroke.ERASE:
					_stroke_layer.add_child(n)
					_stroke_layer.move_child(n, _erase_indices[n])
					n.owner = _scene_root_of(_stroke_layer)
					if _erase_owners.has(n):
						for child in _erase_owners[n]:
							child.owner = _erase_owners[n][child]
				Stroke.REROLL:
					for prop in _stroke_old[n]:
						n.set(prop, _stroke_old[n][prop])
				_:
					_stroke_layer.remove_child(n)
					n.free()
	_stroke_nodes.clear()
	_stroke_old.clear()
	_erase_indices.clear()
	_erase_owners.clear()
	_stroke_hash = null
	_stroke_layer = null


## One undo step for everything a stroke did. The changes already happened
## live, so commit_action(false) records without re-running them.
func _record_add_remove(nodes: Array[Node2D], layer: ScatterLayer2D, erase: bool) -> void:
	var root := _scene_root_of(layer)
	var ur := get_undo_redo()
	ur.create_action("Scatter erase" if erase else "Scatter paint", UndoRedo.MERGE_DISABLE, root)
	for n in nodes:
		if erase:
			ur.add_do_method(layer, &"remove_child", n)
			ur.add_undo_reference(n)
		else:
			ur.add_do_method(layer, &"add_child", n)
			ur.add_do_method(n, &"set_owner", root)
			ur.add_do_reference(n)
			ur.add_undo_method(layer, &"remove_child", n)
	if erase:
		for i in range(nodes.size()-1, -1, -1):
			var restored := nodes[i]
			ur.add_undo_method(layer, &"add_child", restored)
			ur.add_undo_method(layer, &"move_child", restored, _erase_indices[restored])
			ur.add_undo_method(restored, &"set_owner", root)
			if _erase_owners.has(restored):
				ScatterLayer2D.record_owner_undo(ur, _erase_owners[restored])
	ur.commit_action(false)


func _record_reroll(nodes: Array[Node2D]) -> void:
	var ur := get_undo_redo()
	ur.create_action("Scatter re-roll", UndoRedo.MERGE_DISABLE, _scene_root_of(nodes[0].get_parent()))
	for n in nodes:
		var old: Dictionary = _stroke_old[n]
		for prop in old:
			ur.add_do_property(n, prop, n.get(prop))
			ur.add_undo_property(n, prop, old[prop])
	ur.commit_action(false)
