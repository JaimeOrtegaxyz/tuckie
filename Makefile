.PHONY: build clean run install

APP = tuckie

build:
	swift build -c release
	mkdir -p $(APP).app/Contents/MacOS
	mkdir -p $(APP).app/Contents/Resources
	cp .build/release/$(APP) $(APP).app/Contents/MacOS/
	cp Resources/Info.plist $(APP).app/Contents/
	codesign --force --sign - $(APP).app

clean:
	rm -rf .build $(APP).app

# Relaunches if already running, so `make run` is the iterate loop.
run: build
	-pkill -x $(APP)
	open $(APP).app

# Puts it in /Applications. Enable "Launch at Login" from the menu after this,
# so the login item points at the /Applications copy, not the one in this repo.
install: build
	-pkill -x $(APP)
	rm -rf /Applications/$(APP).app
	cp -R $(APP).app /Applications/
	open /Applications/$(APP).app
