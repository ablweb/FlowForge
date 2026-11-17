"""The rust pack: how wf/mount.sh recognises a rust project and what its CI runs."""
MARKERS = ("Cargo.toml",)
IMAGE = "docker.io/library/rust:1"


def commands(d):
    return "cargo test", "cargo test"
