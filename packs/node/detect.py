"""The node pack: how wf/mount.sh recognises a node project and what its CI runs."""
import pathlib

MARKERS = ("package.json",)
IMAGE = "docker.io/library/node:22"


def commands(d):
    """(full, fast): CI installs from the lock file when there is one; the quick check runs in the jail, without network, so it has no install step."""
    return ("npm ci" if (pathlib.Path(d) / "package-lock.json").is_file() else "npm install") + " && npm test", "npm test"
