#!/usr/bin/env python3
"""Run a script or module against this machine's Ollama (127.0.0.1:11434).

ollama_client.py and vehicle_data.py load .env with override=True. On the 5090, .env points
OLLAMA_HOST at the A4500, so `OLLAMA_HOST=127.0.0.1 python ...` is silently overridden.
This launcher wraps dotenv.load_dotenv so .env still loads (API keys and all) and then
OLLAMA_HOST is set back to 127.0.0.1. .env itself is not touched.

    python scripts/local_ollama.py scripts/sampling_probe.py --out DIR
    python scripts/local_ollama.py -m uvicorn main:app --host 127.0.0.1 --port 8000
"""

import os
import runpy
import sys

import dotenv

LOCAL = "127.0.0.1"
_original = dotenv.load_dotenv


def _load_then_pin(*args, **kwargs):
    loaded = _original(*args, **kwargs)
    os.environ["OLLAMA_HOST"] = LOCAL
    return loaded


def main() -> None:
    dotenv.load_dotenv = _load_then_pin
    os.environ["OLLAMA_HOST"] = LOCAL
    args = sys.argv[1:]
    if not args:
        sys.exit(__doc__)
    if args[0] == "-m":
        sys.path.insert(0, os.getcwd())
        sys.argv = args[1:]
        runpy.run_module(args[1], run_name="__main__", alter_sys=True)
    else:
        sys.path.insert(0, os.path.dirname(os.path.abspath(args[0])))
        sys.argv = args
        runpy.run_path(args[0], run_name="__main__")


if __name__ == "__main__":
    main()
