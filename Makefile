# Local targets. Oracle, PSPP and the .NET TOM check run in CI (see .github/workflows/ci.yml).
PY ?= .venv/bin
.PHONY: all python r test fetch live-check

all: python r

python:
	$(PY)/cio all

r:
	Rscript r/run.R analyze
	Rscript r/run.R check-sql

test:
	$(PY)/pytest -q
	Rscript r/run.R test

fetch:          ## re-download every source and rewrite the snapshots and manifest
	$(PY)/cio fetch

live-check:     ## has a publisher revised a table since the snapshot?
	$(PY)/cio live-check
