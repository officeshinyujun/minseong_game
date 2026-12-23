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
