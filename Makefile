.PHONY: app dmg clean

app:
	./scripts/build.sh app

dmg:
	./scripts/build.sh dmg

clean:
	rm -rf .build dist
