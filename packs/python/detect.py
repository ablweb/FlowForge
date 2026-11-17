"""The python pack: how wf/mount.sh recognises a python project and what its CI runs."""
import pathlib

MARKERS = ("pyproject.toml", "setup.py", "requirements.txt")
IMAGE = "docker.io/library/python:3.12"


def commands(d):
    """(full, fast): CI installs the project first; the quick check runs in the jail, without network, so it has no install step."""
    d = pathlib.Path(d)
    install = "pip install -q -r requirements.txt" if (d / "requirements.txt").is_file() else "pip install -q -e ."
    configs = [d / n for n in ("pyproject.toml", "setup.cfg", "tox.ini")] + sorted(d.glob("requirements*.txt"))
    pytest = any((d / n).is_file() for n in ("pytest.ini", "conftest.py")) or any(f.is_file() and "pytest" in f.read_text(errors="replace").lower() for f in configs)
    if pytest:
        test, install = "python -m pytest", install + " && pip install -q pytest"
    else:
        test = "python -m unittest discover" + (" -s tests" if (d / "tests").is_dir() else "")
    return f"{install} && {test}", test
