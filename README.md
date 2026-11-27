# Weird Geometry

A first-person shooter set in curved space. Walk between three regions: hyperbolic (H³),
Euclidean (E³) and spherical (S³). Walls, movement and bullets all follow the geometry of
the region you're in, and AI drones hunt you through it.

Built with Godot 4. Shots are exact geodesic raycasts, and the world is a tiling rendered
with custom shaders for each geometry.

## Play

Download the build for your platform from the [latest release](../../releases/latest).
On macOS the app isn't notarised, so the first time you open it, right-click it and choose **Open**.

Or open `project.godot` in Godot 4.7 and press F5.

## Controls

| Key | Action |
| --- | --- |
| Click | Capture the mouse |
| WASD | Move |
| Shift | Run |
| Space | Jump |
| Left mouse | Fire |
| 1 / 2 / 3 | Jump to a region |
| R | Respawn |
| V | Toggle vsync |
| F11 or Alt+Enter | Fullscreen |
| F12 | Screenshot |
| Esc | Release the mouse |
