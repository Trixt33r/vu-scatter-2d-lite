# Vu Scatter 2D Lite 1.0.4

Brush-paint props onto 2D levels in the Godot 4 editor.

Quick start (works in an empty project):
1. Project > Project Settings > Plugins: tick **Vu Scatter 2D**. The **Vu Scatter** panel usually opens on the right. If you cannot see it, check the tabs beside Scene on the left. The panel shows a short Getting started list.
2. Click **+ Add scatter layer**. With no scene open, it makes a 2D scene (`level.tscn`) for you.
3. Click **Use example props** to load trees, bushes and rocks. **Paint** turns on immediately. When the button says **Stop painting**, you can start dragging. Click it or press **Esc** to stop.
4. Drag in the 2D view to paint. Press **P** for **Place one** and click once. Press **B** to resume painting. Shift-drag erases. Ctrl+Z undoes the last edit. Save your scene with Ctrl+S.
5. Hover the painted count under the prop list to check the local mix. To erase just one type, tick only that type and enable **Erase only ticked props** under **Erasing & more**.

**Restart checklist** resets only the Getting started steps. Your layer, props and current tool stay as they are.

Paint the foreground first. Select that layer and click **+ Layer behind** to add ground cover behind it. To change the order, drag the sibling layers in the Scene dock.

For your own props, drag images or scenes with a **Node2D** root into the panel. You can drop a whole folder. The panel skips incompatible scenes and scenes that would put the open level inside itself.

The full guide with pictures: click the **?** button at the top of the Vu Scatter panel, or open `USER_GUIDE.pdf` or `USER_GUIDE.html` in this folder (any web browser opens them). The same guide is in `USER_GUIDE.md` as plain text.

**In this update**

Look for Vu Scatter on the right or beside Scene on the left. Short panels show one step at a time. The toolbar wraps onto another row in narrow windows. Find “+ Add scatter layer” and “Use example props” above the Getting started checklist.

## Updating an existing project

Click **How to update** at the bottom of the Vu Scatter panel to see the installed version and instructions. Pro owners can use their original itch.io purchase link. For Lite, use **Download demo** on the [product page](https://vustudio.itch.io/vu-scatter-2d).

1. Save, close Godot and back up the project. Keep a copy of any personal edits inside the plugin folder.
2. Move the old `addons/vu_scatter_2d` outside the project. Copy the new folder into the same location. Install only one edition. Leave existing demos and project assets alone.
3. Reopen the project. Check **Project > Project Settings > Plugins**, then verify the version in the Vu Scatter panel. Open a familiar scene and check your props before saving. If anything is missing, close without saving and restore your backup.
