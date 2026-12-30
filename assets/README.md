# Blender assets (Subway Train + Monster)
Rebuild (headless, Blender 5.3): `B=/Applications/Blender.app/Contents/MacOS/Blender`
`$B --background --python assets/blender/build_train.py` and `... build_monster.py`
Each script rebuilds from scratch, writes `assets/export/*.fbx` and `assets/preview/*.png`.
Import: Studio > Asset Manager > Bulk Import (or Avatar tab > 3D Importer), pick the FBX, set Scale Unit = Stud, Import.
1 Blender unit = 1 stud; FBX is Y-up, front = +Z, origin at floor, centred. Unit scale is FBX Units Scale (Roblox docs).
Train: ~13 x 52 studs, shell 9.5 high (roof boxes to 10.45, wheels to -1.5), 5084 tris, 7 meshes:
Body, Interior, Doors, Glass, Undercarriage, Stripe, Lights (one plain material each; set Color/Material in code).
Doors/openings: Z=-6 and Z=14, 8.4 wide, both sides. Hollow: use CollisionFidelity = PreciseConvexDecomposition
on Body (or keep your invisible collision parts); set Interior/Doors/Glass CanCollide as needed.
Monster: single mesh, 8 studs tall, ~3.5 wide, 478 tris, feet at Y=0, facing +Z; recolour black in code.

Train in Roblox: import SubwayTrain_Painted.fbx (Scale Unit = Stud; texture SubwayTrain_Painted_Texture.png, rebuild with build_train_painted.py), put the model in ServerStorage named `SubwayTrain_Painted`;
src/ServerScriptService/TrainSkin.server.luau overlays it on the part-built train (old shell hidden, collision/doors kept; the mesh Doors piece is not used).

## Monster_Painted: split model (legs + arms + head animate)
`Monster_Painted.fbx` contains 10 separate meshes sharing one texture atlas: `Body`, `Head`, `ArmL`, `ArmR`
(shoulder to elbow), `ForearmL`, `ForearmR` (elbow to fingertips), `LegL`, `LegR` (hip to knee), `ShinL`, `ShinR`
(knee to toes). Each piece's origin sits on its joint (shoulder, elbow, neck, hip, knee; the body's origin is the
floor between the feet). Feet and the longest claws both touch Y=0 (the legs are stretched in the build script to
reach it). ~13.6k tris total. Rebuild: `$B --background --python assets/blender/build_monster_painted.py`
(also writes the preview images `monster_painted_front/34/face/stun/stun_side/chase.png`).

Re-import (replaces the old model):
1. In Studio delete the old `Monster_Painted` model from ServerStorage (and any copy left in Workspace).
2. Asset Manager > Bulk Import (or Avatar tab > 3D Importer), choose `assets/export/Monster_Painted.fbx`, Scale Unit = Stud, Import.
3. Put the imported model in ServerStorage and name it exactly `Monster_Painted` (it should contain the 10 MeshParts above, with those names).
4. If it still shows black: upload `Monster_Painted_Texture.png` as an Image and paste its id into `TEXTURE_ID` in `MonsterSkin.server.luau` (same as before).

What to expect: the Output shows `[MonsterSkin] mode: SPLIT model, animated pieces: ...` listing 9 pieces (all but Body).
The legs walk/run with planted feet (two-bone IK, matched to the movement speed); while chasing the torso folds over the
hips and the arms reach forward; when stunned (BrainState `STUNNED` / attr `StunnedUntil`) it sinks onto knocked knees
and presses its palms to its ears; on a catch it plays the keyframed execution (`EXEC_KEYS` in `MonsterAnimate.client.luau`).
Older imports still work: the 6-piece model keeps its rigid legs, and `mode: SINGLE body` means the single mesh is still
in ServerStorage (whole-body animation only).
If the log says `pivot not preserved ... joint position estimated`, the importer lost the piece pivots; limbs still move but
pivot slightly off (check the knees and hips first).

## Fuel can (`FuelCan.fbx`)
Rebuild: `$B --background --python assets/blender/build_fuelcan.py` (single mesh, 1.31 x 1.96 x 0.6 studs, 1442 tris).
In the place it is a MeshPart named `FuelCan_Painted` in ServerStorage (uploaded Model asset 133367015966647, TextureID = Image asset 98722768269347);
`ItemFactory.luau` welds it over the invisible Handle. Without it the part-built can is used.

