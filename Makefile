.PHONY: test lint

test:
	bash tests/test_shellswitch.sh

lint:
	bash -n shellswitch.sh
