.PHONY: site-build

site-build:
	@rm -rf build/site
	@mkdir -p build/site/assets
	@cp -R site/. build/site/
	@cp assets/app-icon.png build/site/assets/app-icon.png
	@cp Sources/AulaF75MaxDriver/Resources/F75/F75Max.glb build/site/assets/
	@cp Sources/AulaF75MaxDriver/Resources/F75-Credits.txt build/site/assets/
	@# file:// cannot fetch the GLB. Generate a local-only script from the same bytes.
	@python3 -c 'from pathlib import Path; import base64; p=Path("build/site/assets/F75Max.glb"); p.with_suffix(".js").write_text("window.aulaModel = " + repr(base64.b64encode(p.read_bytes()).decode()) + ";")'
