APP = /Applications/theatramp.app

.PHONY: build run clean

build:
	./build.sh release

run: build
	open $(APP)

clean:
	rm -rf .build build
