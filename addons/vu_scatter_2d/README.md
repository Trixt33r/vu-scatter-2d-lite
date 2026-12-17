# Vu Scatter 2D

Brush-paint props onto 2D levels in the Godot 4 editor (4.4 to 4.7).

Quick start (works in an empty project):
1. Project > Project Settings > Plugins: tick **Vu Scatter 2D**. The **Vu Scatter** panel opens on the right with a short Getting started list.
2. Click **+ Add scatter layer**. With no scene open, it makes a 2D scene (`level.tscn`) for you.
3. Click **Use example props** (trees, bushes, rocks that come with the plugin), or drag your own images in.
4. Drag over the 2D view to paint. Shift + drag erases, Ctrl+Z undoes.

For your own props, drag images or scenes with a **Node2D** root into the panel. You can drop a whole folder. The panel skips incompatible scenes and scenes that would put the open level inside itself.

The full guide with pictures: click the **?** button at the top of the Vu Scatter panel, or open `USER_GUIDE.pdf` or `USER_GUIDE.html` in this folder (any web browser opens them). The same guide is in `USER_GUIDE.md` as plain text.

## Updating an existing project

Click **How to update** at the bottom of the Vu Scatter panel to see the installed version and instructions. Pro owners can use their original itch.io purchase link. For Lite, use **Download demo** on the [product page](https://vustudio.itch.io/vu-scatter-2d).

1. Save, close Godot and back up the project. Keep a copy of any personal edits inside the plugin folder.
2. Move the old `addons/vu_scatter_2d` outside the project. Copy the new folder into the same location. Install only one edition. Leave existing demos and project assets alone.
3. Reopen the project. Check **Project > Project Settings > Plugins**, then verify the version in the Vu Scatter panel. Open a familiar scene and check your props before saving. If anything is missing, close without saving and restore your backup.
