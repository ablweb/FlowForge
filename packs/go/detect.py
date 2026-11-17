"""The go pack: how wf/mount.sh recognises a go project and what its CI runs."""
MARKERS = ("go.mod",)
IMAGE = "docker.io/library/golang:1.23"


def commands(d):
    return "go vet ./... && go test ./...", "go test ./..."
