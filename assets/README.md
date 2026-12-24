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

## Monster_Painted: split model (arms + head animate)
`Monster_Painted.fbx` now contains 6 separate meshes sharing one texture atlas: `Body`, `Head`, `ArmL`, `ArmR`
(shoulder to elbow), `ForearmL`, `ForearmR` (elbow to fingertips). Each piece's origin sits on its joint (shoulder, elbow,
neck; the body's origin is the floor between the feet). ~12.2k tris total. Rebuild: `$B --background --python assets/blender/build_monster_painted.py`
(also writes the preview images `monster_painted_front/34/face/stun/stun_side/chase.png`).

Re-import (replaces the old single mesh):
1. In Studio delete the old `Monster_Painted` model from ServerStorage.
2. Asset Manager > Bulk Import (or Avatar tab > 3D Importer), choose `assets/export/Monster_Painted.fbx`, Scale Unit = Stud, Import.
3. Put the imported model in ServerStorage and name it exactly `Monster_Painted` (it should contain MeshParts named Body, Head, ArmL, ArmR, ForearmL, ForearmR).
4. If it still shows black: upload `Monster_Painted_Texture.png` as an Image and paste its id into `TEXTURE_ID` in `MonsterSkin.server.luau` (same as before).

What to expect: the Output shows `[MonsterSkin] mode: SPLIT model (arms/head animated)...`. While the monster chases, its arms reach forward and up
with a loose, lagging wobble and the head is thrust forward; when stunned (BrainState `STUNNED` / attr `StunnedUntil`) it hunches, bows its head and
presses its palms to its ears. If the log says `mode: SINGLE body`, the old mesh is still in ServerStorage (only whole-body animation, no arms/head).
If the log says `pivot not preserved ... joint position estimated`, the importer lost the piece pivots; arms still move but pivot slightly off.
