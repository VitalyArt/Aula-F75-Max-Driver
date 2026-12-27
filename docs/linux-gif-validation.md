# Linux GIF import: issue #42

The Linux importer now reads GIF records through giflib instead of identifying
the end of an animation by comparing each frame with the first rendered frame.
Equal frames are valid and retain their individual delays. The decoder composites
palettes, transparency, offsets, interlacing and disposal before the existing
128×128 RGB565 renderer receives each frame.

## Reproduction

The supplied GIF is 500×440, with 181 frames at 30 ms each. Its file SHA256 is
`0d4537c308a11c197f9f4da4e3d50278034bbe57d457a30b654d7dd235bed229`.
The file is not included in the repository.

A Fedora 44 container was configured with the official Nobara rolling package
repositories. With GdkPixbuf runtime 2.44.4
(`gdk-pixbuf2-2.44.6^really2.44.4-3.fc44`) and glycin 2.1.5, the animation iterator
returned the first frame twice. The previous encoder treated the second copy as
the end and emitted a single frame in every fit mode. On Ubuntu 26.04 with
GdkPixbuf 2.44.5 and glycin 2.1.5, the same encoder emitted 181 frames.

The container reproduced the library environment, not a complete Nobara desktop.
GIF loaders were present; a missing dependency was not needed to trigger the bug.

## Automated checks

Run the focused checks from the repository root:

```sh
bash scripts/linux/linux-gif-test.sh
# Optional local integration sample; not needed by CI:
bash scripts/linux/linux-gif-test.sh /path/to/the/issue-42-sample.gif
```

The optional sample check expects this particular 181-frame file. The regular
suite generates original fixtures without Pillow or downloaded images. It covers
repeated frames, a return to the first frame, loop extensions, GIF87a, detection
independent of filename, graphics-control reset, delays, transparency, local
palettes, interlacing, offsets, disposal 2/3, the 255-frame device limit, malformed
palettes, out-of-bounds frames, oversized canvases, truncated files and callback
failure. Encoder checks exercise all fit modes, delay conversion, repeated RGB565
frames, failure without a partial output, and still-image cropping.

The supplied sample passed decoding and encoding in all three fit modes on:

| Environment | giflib | Result |
| --- | --- | --- |
| Ubuntu 26.04 | 5.x | 181 frames |
| Ubuntu 24.04 container | 5.2.2 | 181 frames |
| Container with Nobara packages | 6.1.3 | 181 frames |

The SHA256 of concatenated composited RGBA frames was identical across these
environments and matched an independent Pillow decode:
`a53bd8d87b32f38c2178cea7dd454e74a2752c708bc34402878a884b795bbbd8`.

On the Ubuntu 26.04 host, `make linux-test` passed 43 Swift tests and the GTK
integration suite. `make linux-build`, `make linux-deb`, and `make packaging-test`
also passed (21 packaging tests). The built DEB declares `libgif7`, and the release
binary links `libgif.so.7`. Host validation used Swift 6.4.1's native build backend
and giflib development files extracted into a temporary prefix because system
package installation was unavailable. Ubuntu 24.04 container validation covered
the C decoder and actual RGB565 encoding, not a complete Swift build.
The decoder also passed the fixtures and supplied sample under AddressSanitizer
and UndefinedBehaviorSanitizer.

## Clean DEB installation follow-up

The amd64 DEB from CI run `52103251782`, version `0.1.0+dev.98c55419`, was
installed into a fresh `ubuntu:24.04` container using `apt-get install` without
preinstalling application libraries. Apt configured the declared dependencies,
but the application failed to start because `libcurl.so.4` was missing.
The bundled Swift FoundationNetworking library requires it.

The package dependency list now includes `libcurl4t64 | libcurl4`. The same CI
binary was repackaged with only this dependency correction and installed into a
second fresh Ubuntu 24.04 container. Apt installed libcurl automatically;
`apt-get check`, `dpkg --audit`, and the shared-library check passed. After adding
virtual-display test tools, the installed launcher opened its 1100×840 GTK window
as an ordinary user and remained running until the test stopped it. No USB device
or host display was passed to the container.

`Tests/Packaging/check_deb_install.sh` provides a repeatable container check.
The original downloaded CI artifact still lacks libcurl in its metadata; a new
DEB build is required to distribute the correction.

## Remaining hardware validation

USB upload and playback on a physical Aula F75 Max were not tested. The existing
GTK integration suite verifies that preview and mocked upload use the same RGB565
stream. Native arm64 and Swift 6.0 builds remain covered by the existing CI matrix;
they were not run locally for this change.
