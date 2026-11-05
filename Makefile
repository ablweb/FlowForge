# Lab entry points. The sample project has its own Makefile (sample-app/Makefile, `make ci`).
.PHONY: image up down bootstrap seed env-check
image:
	podman build -t localhost/lab-tools:dev -f Containerfile.lab-tools .
up:
	lab/forgejo.sh up
down:
	lab/forgejo.sh down
bootstrap:
	lab/bootstrap.sh
seed:
	lab/seed-tasks.sh
env-check:
	lab/env-check.sh
