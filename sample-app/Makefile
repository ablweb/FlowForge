# One entry point for humans, agents and CI: `make ci` (full) and `make ci-fast` (lint + quick tests).
PY ?= $(shell command -v python3 || echo python)
COVERAGE_MIN ?= 100
export PYTHONPATH := $(CURDIR)/src

.PHONY: ci ci-fast lint test-fast test coverage build clean

ci: lint test coverage build
ci-fast: lint test-fast

lint:
	$(PY) scripts/lint.py src tests scripts
test-fast:
	$(PY) -m unittest discover -s tests
test: test-fast
	$(PY) -m unittest discover -s tests/slow
coverage:
	$(PY) -m coverage run --source=src --omit=*/__main__.py -m unittest discover -s tests
	$(PY) -m coverage run -a --source=src --omit=*/__main__.py -m unittest discover -s tests/slow
	$(PY) -m coverage report --fail-under=$(COVERAGE_MIN)
build:
	mkdir -p dist
	$(PY) -m zipapp src -m wordtools.cli:main -o dist/wordtools.pyz
	$(PY) dist/wordtools.pyz < README.md > /dev/null
clean:
	rm -rf dist .coverage
