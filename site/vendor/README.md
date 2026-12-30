The local Three.js bundle allows the keyboard to render offline. To reproduce
it from this directory, install three@0.188.0 and esbuild@0.28.2 in a temporary
directory, copy three-entry.js there, and run the following in that directory.

    ./node_modules/.bin/esbuild three-entry.js --bundle --minify --global-name=AulaThree --outfile=three.min.js

Copy three.min.js and node_modules/three/LICENSE (as three-LICENSE.txt) back here.
The model and its attribution are copied from the desktop resources by make site-build.
