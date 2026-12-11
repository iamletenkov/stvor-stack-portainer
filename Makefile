.PHONY: check lint test ci render publish
check ci: lint test
lint:
	shellcheck scripts/*.sh
test:
	bash scripts/check.sh
render:
	bash scripts/release.sh render
publish:
	bash scripts/release.sh publish
