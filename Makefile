# Entry points of the workflow environment. The sample project has its own Makefile (sample-app/Makefile, `make ci`).
.PHONY: image up down bootstrap seed env-check check regress gc
image:
	podman build -t localhost/wf-tools:dev -f Containerfile.wf-tools .
up:
	wf/forgejo.sh up
down:
	wf/forgejo.sh down
bootstrap:
	wf/bootstrap.sh
seed:
	wf/seed-tasks.sh
env-check:
	wf/env-check.sh
check:   # about 8 s
	wf/env-check.sh quick
regress: # about 18 minutes; never run two check groups at once
	wf/env-check.sh && wf/phase2-check.sh all
gc:
	wf/forgejo.sh gc
