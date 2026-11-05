# wordtools

A tiny text toolkit used as the sample project of the workflow environment. It is deliberately small:
a library (`src/wordtools`), unit tests, a golden-output CLI test and one `make ci` entry point.

## Usage

Pipe text into the module to recieve a short report:

    echo "Hello, World" | PYTHONPATH=src python -m wordtools

See `docs/usage.md` for the library functions.

## Checks

    make ci-fast   # lint + quick unit tests (the local loop)
    make ci        # lint + all tests + coverage threshold + build (what CI runs)
