.PHONY: linux-check-deps linux-build linux-install-udev linux-deb linux-run linux-test
linux-check-deps:
	@scripts/linux/linux-check-deps.sh

linux-build: linux-check-deps
	@scripts/linux/linux-build.sh

linux-install-udev:
	@scripts/linux/linux-install-udev.sh

linux-deb: linux-build
	@scripts/linux/linux-deb.sh

linux-run: linux-check-deps
	@scripts/linux/linux-run.sh

linux-test: linux-check-deps
	@bash scripts/linux/linux-gif-test.sh
	# Avoid intermittent XCTest run-loop stalls on multicore Linux containers.
	@cpu=$$(awk '/^Cpus_allowed_list:/ {print $$2}' /proc/self/status | cut -d, -f1 | cut -d- -f1); \
	if [ -n "$$cpu" ] && taskset -c "$$cpu" true 2>/dev/null; then \
	    taskset -c "$$cpu" swift test; \
	else swift test; fi
	@bash scripts/linux/linux-ui-test.sh
