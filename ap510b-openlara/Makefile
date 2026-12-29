.PHONY: check board m55 speed source host

check: board speed m55 host
	python3 -I tests/verify.py

board speed m55: source
	bash build.sh $@

source:
	bash engine-source.sh

host: board
	bash tests/host.sh
