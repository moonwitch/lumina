.PHONY: app run install test clean icon

app:
	scripts/build-app.sh release

run: app
	-pkill -x Lumina
	open build/Lumina.app

install: app
	-pkill -x Lumina
	rm -rf /Applications/Lumina.app
	cp -R build/Lumina.app /Applications/
	open /Applications/Lumina.app

test:
	swift test

icon:
	swift scripts/make-icon.swift Resources/AppIcon.icns

clean:
	rm -rf .build build
