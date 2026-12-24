# Model credits

## Third-party (CC0)

All three models are CC0 (public domain). Downloaded 2026-12-17; the licence line on each pack page was re-read that day and said CC0.
These are stand-ins. To replace one, see "Swapping a model" in README.md.

| File | Pack | Author | Source | Licence | Downloaded |
|---|---|---|---|---|---|
| `quaternius/zombie.glb` (+ `zombie_Zombie_Atlas.png`, extracted by Godot's importer) | Zombie Apocalypse Kit, model "Zombie" (the CC0 one of the two) | Quaternius | https://quaternius.com/packs/zombieapocalypsekit.html, fetched from its official mirror https://poly.pizza/bundle/Post-Apocolypse-Pack-jg0We8Clu0 (file https://static.poly.pizza/c4002f69-6979-42e8-ad6e-2f4e14fc3a9d.glb) | CC0 1.0 | 2026-12-17 |
| `quaternius/pistol.glb` (+ `pistol_Zombie_Atlas.png`, extracted by Godot's importer) | Zombie Apocalypse Kit, model "Pistol" | Quaternius | same pack page; mirror file https://static.poly.pizza/580a61fb-bc2a-44b4-860d-8c83cf9ff749.glb | CC0 1.0 | 2026-12-17 |
| `kenney/door-rotate-square-a.glb`, `kenney/Textures/colormap.png` | Building Kit 1.0 | Kenney (www.kenney.nl) | https://kenney.nl/assets/building-kit | CC0 1.0 | 2026-12-17 |

Why a mirror for Quaternius: the pack's own download is a Google Drive folder
that answered "Quota exceeded" for every file on 2026-12-17, so the same two
models were taken from the pack's page on Poly Pizza, which lists them as
Quaternius, CC0. Poly Pizza's two CC-BY items in that bundle were not used.

## Made for this game (CC BY-SA 4.0)

Made locally with AI generators; nothing here was modelled or painted by hand.
The art made for this game is offered under CC BY-SA 4.0, see "Licence" in README.md.
Each model was made in two steps: a picture from **FLUX 3 Image Klein** (Black
Forest Labs) in ComfyUI, then the picture turned into a 3D model by **TRELLIS.2**
(Microsoft) run by **trellis.cpp** (built from commit 6b9d57f), seed 42, with
the mesh decimated to a face target (about 20,000 here). The wrapper scenes in
`scenes/models/` set their size and orientation.

| File | What it is | Triangles | How it was made | Date |
|---|---|---|---|---|
| `local/rifle.glb` | Modern assault rifle (AR-style), used: scuffed edges worn to bare metal, no rust. The 20k level of three made (8k, 20k, 50k). | 18,712 | FLUX 3 Image Klein picture, then TRELLIS.2 via trellis.cpp commit 6b9d57f, seed 42, decimated to the face target (20,000) | 2026-12-17 |
| `local/couch.glb` | Three-seat fabric couch, abandoned: filthy and stained, torn cushion with foam showing, ripped armrest. The 20k level of three made (8k, 20k, 50k). | 19,492 | FLUX 3 Image Klein picture, then TRELLIS.2 via trellis.cpp commit 6b9d57f, seed 42, decimated to the face target (20,000) | 2026-12-17 |
| `local/pistol_parts.glb` | Realistic pistol in three moving parts (Frame, Slide, Magazine) and two marker nodes (Muzzle, Ejection); 1.0 long, real size 0.20 m (the wrapper scales it). Used by `scenes/models/pistol_model.tscn`. | about 20,000 | Picture by **FLUX.2 Klein 9B** (hosted, via fal); 3D by **TRELLIS.2** via trellis.cpp commit 6b9d57f, seed 42, about 20,000 triangles; then cut into Frame, Slide and Magazine in Blender 4.5 by script (the magazine's body box is added by that script) | 2026-12-22 |
| `local/shotgun_parts.glb` | Pump shotgun in three moving parts (Frame, Pump, Shell) and three marker nodes (Muzzle, Ejection, LoadingPort); 1.0 long = 1.0 m real size (scale 1.0), muzzle toward +Z. Used by `scenes/models/shotgun_model.tscn`. | about 20,000 | Picture by **FLUX.2 Klein 9B**; 3D by **TRELLIS.2** via trellis.cpp commit 6b9d57f, seed 42, about 20,000 triangles; then cut into Frame (stock, receiver, barrel ahead of the pump) and Pump (the fore-end) in Blender 4.5 by script; Barrel, MagTube and Shell are added primitives | 2026-12-22 |
| `local/rifle_parts.glb` | The same rifle as `local/rifle.glb`, cut into Frame and Magazine (the curved box magazine below the magwell, cut faces filled, plus an added plain box going 0.07 up inside the magwell, hidden while seated, so the magazine comes out full length) in Blender 4.5 by script, with the markers Muzzle and Ejection. 1.0 long = 0.85 m real in the wrapper. Used by `scenes/models/rifle_model.tscn`. | about 18,700 | As `local/rifle.glb` (FLUX 3 Image Klein picture, TRELLIS.2 via trellis.cpp commit 6b9d57f, seed 42, 20,000-face target); then cut in Blender 4.5 by script | 2026-12-22 |
| `local/sniper_parts.glb` | Bolt-action sniper rifle with a scope, in three parts (Frame, Bolt, Round) and three marker nodes (Muzzle, Ejection, LoadingPort); 1.0 long, 1.1 m real in the wrapper, muzzle toward -Z. Used by `scenes/models/sniper_model.tscn`. | about 20,000 | Picture by **FLUX.2 Klein 9B** (batch 6, `sniper_rifle`); 3D by **TRELLIS.2** via trellis.cpp commit 6b9d57f, seed 42, about 20,000 triangles; cut into Frame and Bolt in Blender 4.5 by script, bipod removed; the bolt body and the Round are added primitives | 2026-12-22 |
| `local/machete.glb` | Machete with a nicked rusty blade and a black riveted handle, one piece; 1.0 long, long axis X, handle at -X (its last 35 %), edge at -Y; the wrapper scales it to 0.6 m, grip (middle of the handle) at the origin, tip toward -Z, edge down (measured by tests/test_machete.gd). Used by `scenes/models/machete_model.tscn`. | about 20,000 | Picture by **FLUX.2 Klein 9B**; 3D by **TRELLIS.2** via trellis.cpp, about 20,000 triangles; used as built | 2026-12-23 |
