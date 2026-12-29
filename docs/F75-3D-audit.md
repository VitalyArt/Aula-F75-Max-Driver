# AULA F75 Max scene and validation

> Android uses a 2D Compose keyboard. The APK excludes the desktop scene, Filament and the native renderer.

[The shared GLB](../Sources/AulaF75MaxDriver/Resources/F75/F75Max.glb) was exported from the original F75Max.scn inside F75Max-Scene.zip. The archive remains outside the repository. See [model credits](../Sources/AulaF75MaxDriver/Resources/F75-Credits.txt).

The exported model contains 351 nodes and 346,272 triangles. Each of the 80 keys has a cap, a diffuser, front lettering and a hidden selection marker. The case, rotary control, Caps Lock indicator and LCD use the same coordinate system. Positions, normals and texture coordinates use 32-bit floats. Two UV sets preserve both tiled polymer textures and local cap coordinates. The LCD uses a top-left texture origin.

## Rendering

- macOS uses [SceneKit](../Sources/AulaF75MaxDriver/Keyboard/Keyboard3D.swift) with [the GLB reader](../Sources/AulaF75MaxDriver/Keyboard/F75Model.swift). The content behind the keyboard stays visible through the transparent view. The app reuses geometry and gives each view independent materials. Drag to rotate, pinch or scroll the wheel to zoom, and use the reset button to return home.
- Linux uses [Filament 1.53.4](../Sources/AulaF75MaxDriver/Resources/F75/Filament-LICENSE.txt) in WebKitGTK. The scripts, WebAssembly and mesh ship locally. GTK requires webkitgtk-6.0. Drag to rotate, scroll to zoom and double-click to reset.
- Each Linux window preloads one WebKit view and moves it between previews. The first frame uses the active page’s settings and fades in over 200 ms when GTK animations are enabled. Subsequent page changes preserve rotation and zoom. Cairo is reserved for missing assets, renderer errors or a startup timeout.
- Without WebGL 2, Linux can use the previous software renderer and its [quantized geometry](../scripts/export-f75.swift) from the same source scene. This path has lower material fidelity.
- Lighting, tone mapping, antialiasing and reflections can differ between SceneKit and Filament. Identical assets do not guarantee pixel parity. RGB and LCD updates use native application state. Camera gestures do not send device commands.

![Linux Lighting preview with the shared Filament scene](F75-linux-preview.png)

## Reproduction

On Linux, run `AULA_TEST_WEBGL=1 make linux-test` with WebGL 2 support to exercise the packaged scene, page changes and forced fallback under Xvfb. The default GTK test runs without the model assets.

Run the [exporter](../scripts/export-glb.swift) on macOS with the reference scene and verify the result.

```sh
swift scripts/export-glb.swift /path/to/F75Max.scn /tmp/F75Max.glb
cmp /tmp/F75Max.glb Sources/AulaF75MaxDriver/Resources/F75/F75Max.glb
make packaging-test
```

| Artifact | SHA-256 |
| --- | --- |
| Reference SCN | `3dc91248a0d04c692a4c7b7eb60c840cb7bc89fe06bdf871fc5138043eeba7ce` |
| GLB inside macOS app and Linux ARM64 DEB | `7c1306ff010a72ce0643817dd18bbf3d25759104f9c7087dad5e4592cfd9f68b` |

## Results

- macOS passed 71 tests and local signature verification. A separate SceneKit harness checked 160 key hits across two poses and sampled alpha 0 at the image corner in both snapshots. A 4.5-second rotation in an 820 × 360 point window averaged 60 fps with 17.8 ms at the 95th percentile after warm-up. This measures the isolated scene.
- Linux passed 43 Swift tests. GTK integration tests with simulated hardware passed after moving the 12-pose geometry test after the timing-sensitive tray test. The WebKitGTK smoke test used an offline Docker container and Xvfb. Docker prevented nested namespaces, so only that test process ran as nobody without WebKit's inner sandbox. The app keeps normal sandbox settings.
- Android passed 30 JVM tests. Both debug and release builds use R8 and resource shrinking. Physical Android hardware was not exercised.
- The 24 packaging tests include checks for mesh structure, materials, float data, and LCD orientation.
