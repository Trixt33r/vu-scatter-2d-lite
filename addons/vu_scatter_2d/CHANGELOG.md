# Changelog

## 1.0.4
- Look for Vu Scatter on the right or beside Scene on the left. Short panels show one step at a time. The toolbar wraps onto another row in narrow windows. Find “+ Add scatter layer” and “Use example props” above the Getting started checklist.
- Example props turn Paint on immediately. The button now reads **Stop painting** while Paint is active. Click it or press Esc to stop. Press B to resume or P for Place one.
- **Restart checklist** resets only the Getting started steps. Your layer, props and current tool stay as they are.
- **+ Layer behind** names where the new layer will draw. Create the foreground first or reorder sibling layers in the Scene dock.
- See the current layer count after an edit or Undo. Hover the count to check the local mix.
- Getting started now covers Place one and Erase. The toolbar explains when only ticked types will be erased.
- When all three slots are full, the panel shows how to make space. Removing an example leaves your painted props in place.

## 1.0.3
- Erase, Clear layer and Lock props now leave inherited props in the base scene. Local props stay editable, and source props still count toward spacing.
- Save and reopen a derived level without losing position overrides or children attached to inherited props.
- Open the base scene to change its props. Back up your project before updating. This patch cannot restore edits lost in earlier saves.

## 1.0.2
- Save newly painted props and their children in the active level when painting inside an editable instance.
- Keep props from the source scene separate from local edits. The panel shows both counts.
- Open the original scene to edit its existing props. Back up your project before updating. This change cannot restore nodes missing from earlier saves.

## 1.0.1
- The panel now shows the installed version and manual update steps for your edition.
- Custom child nodes added to painted props now survive saving after you cancel an erase or undo Erase or Clear layer.
- Pressing Undo while dragging now undoes the current stroke and leaves earlier strokes intact. Redo can restore that stroke.
- Switching tools, losing focus or missing a mouse release now ends the stroke. Undo removes the stroke in one step, and moving the pointer cannot keep painting or erasing.
- Changing palettes or editing the prop list during a drag cancels the unfinished stroke. Earlier strokes stay in place.
- Clearing a layer’s palette in the Inspector now shows Create palette. It restores the brush controls without removing painted props and supports Undo and Redo.
- Brush input and shortcuts now ignore background scenes. Switching tabs mid-stroke rolls back unfinished changes if the original Undo history is no longer available.
- Replacing the prop list updates the dock on Undo and Redo. Repeated clicks on Remove no longer delete the next prop before the list refreshes.
- During a scene tab switch, the dock ignores edits, Clear layer and Lock props on the previous scene.
- Editing a prop in the Inspector now updates its preview, checkbox and brush hints, including after Undo and Redo. Rows that share a prop stay in sync.
- Unticking the last prop updates the tutorial, painting hints and filtered erase guidance immediately. Reopening a palette with no active props shows how to enable a prop or make room for one.
- Filtered erase follows the current image or linked scene after a move. Separate unsaved textures no longer match just because both paths are empty.
- Empty prop slots now appear in the list. Remove one to free its slot, or use Undo to restore it.
- Dropping a folder keeps usable props and explains why scenes with incompatible roots or recursive level instances were skipped. Drops during a tab switch require an active layer.

## 1.0.1-rc2
- Clear Layer followed by Undo restores drawing order among manually placed and brush-painted props.

## 1.0.1-rc1
- Restore sibling order when undoing or cancelling erase strokes.
- Retain authored scale, rotation and tint of newly painted scene roots during brush placement and shuffle.
- Locate the Godot 4.8 native painting toolbar.
- Remove premium placement engines and preset actions from the Lite package.

## 1.0.0 – first release
- Fence side pieces: put a fence piece drawn running up the screen (art at least 1.5x taller than wide) in the same layer as the normal fence, and Line and Rectangle use it for the up-down runs, lined up so the corners meet. The Fences and Tour demos include one (fence_side.svg).
- Fence art with a post at one end only gets an end post where a Line or Rectangle row stops, so a fence never ends on bare rails.
- Without a side piece, long props (art at least 1.5x wider than tall) turn along a Line or Rectangle by themselves, and are never placed upside down. Trees and other upright props stay upright.
- Works from an empty project: "+ Add scatter layer" makes a 2D scene (level.tscn) when none is open and switches to the 2D view; example trees, bushes and rocks ship inside the plugin; the panel says what to do with no scene or a 3D scene.
- Shape tool (Pro): Line (snaps straight, Shift for any angle), Rectangle, Circle, Spiral, Grid (rows) and Fill area (draw around an area). Live preview with a dot per prop and a count; one undo per shape.
- Shape options: exact number of props, turn props along the shape, wobble.
- Mirror painting (Pro): left/right, up/down or both, around a dashed line you can place in the middle of the view.
- Only on my TileMap (Pro): props land only on tiles, or only on one tile type you pick by clicking it.
- Clear layer and Lock props (turns painted props into normal nodes the brush leaves alone), both undoable. Live prop count for the selected layer.
- Shortcuts: B Paint, E Erase, P Place one, Shift+B Shuffle (Pro), U Shape, Shift+U next shape, L Fill area. Shown in the tooltips.
- Every setting has a hover tip, in the panel and in the Inspector. Clicking a prop's name brings the Inspector tab forward.
- Image props stand on their bottom edge by default (Pro), so rows line up and Y-sort looks right.
- "Only on my TileMap" shows a picture of the picked tile type.
- User guide: install steps for zip and Asset Library, and a "How do I…" table.
- Fences demo (Pro) with guide lines showing where to drag, and a Pro step in Getting started for straight rows.
- Feature tour demo (Pro): one row per feature with an example and a "try it here" area.
- Getting-started list in the panel that ticks off steps as you do them, a "+ Add scatter layer" button and a "Use example props" button to try it without your own art.
- Paint turns on by itself once you've picked what to paint. The panel shows itself the first time.
- Plain-language settings with hover tips; advanced options are folded away.
- Drop a whole folder of props. Gap and brush size fit big art automatically on the first add.
- "+ New layer" button while a layer is selected (the new layer draws behind it). The Lite prop limit shows in the panel.
- The top toolbar shows thumbnails of the props you're painting and a hint for the current mode; the active mode is highlighted.
- The Vu Scatter dock comes to the front when you select a ScatterLayer2D.
- Godot 4.7: turns off Godot's own Scene Paint tool while you paint (they used to react to the same clicks).
- Brush painting of scenes and textures onto a ScatterLayer2D, with radius, density and minimum spacing.
- Erase (with strength and an "only these props" filter), Place one (one prop per click) and Shuffle (Pro).
- Weighted palette with per-prop overrides, saved as `.tres` presets.
- Random scale, rotation, horizontal/vertical flip, tint and tint jitter; seed for repeatable results.
- Grid snap, optionally using the cell size of a TileMapLayer's TileSet.
- Feet anchor and z-index for Y-sorted 2D games.
- One undo step per stroke. Painted props are normal nodes; scene props stay linked instances.
- Works on Godot 4.4, 4.5, 4.6 and 4.7. Uses the new dock API on 4.6+.
- Demo scenes: Forest, Side-scroller and Town (Pro); Forest (Lite).
