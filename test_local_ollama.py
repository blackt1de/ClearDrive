"""Offline tests for scripts/local_ollama.py. ollama_client.py and vehicle_data.py call
load_dotenv(..., override=True), and this machine's .env points OLLAMA_HOST at the A4500,
so a shell OLLAMA_HOST is silently replaced. Seen 2026-11-05: the sampling probe meant for
the 5090 ran on the A4500. The launcher must pin the host after every .env load."""

import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent
LAUNCHER = ROOT / "scripts" / "local_ollama.py"


def _target(tmp_path: Path) -> Path:
    env = tmp_path / ".env"
    env.write_text("OLLAMA_HOST=100.64.0.1\nOTHER_KEY=kept\n", encoding="utf-8")
    t = tmp_path / "target.py"
    t.write_text(
        "import os, sys\n"
        "from dotenv import load_dotenv\n"
        f"load_dotenv({str(env)!r}, override=True)\n"
        "print(os.environ['OLLAMA_HOST'], os.environ['OTHER_KEY'], sys.argv[1:])\n",
        encoding="utf-8")
    return t


def _run(*args):
    return subprocess.run([sys.executable, str(LAUNCHER), *args], capture_output=True,
                          text=True, check=True).stdout.split("\n")[0]


def test_host_is_pinned_after_an_overriding_dotenv_load(tmp_path):
    out = _run(str(_target(tmp_path)), "--flag", "x")
    assert out == "127.0.0.1 kept ['--flag', 'x']"


def test_module_form_runs_from_cwd(tmp_path):
    _target(tmp_path)
    out = subprocess.run([sys.executable, str(LAUNCHER), "-m", "target", "y"], cwd=tmp_path,
                         capture_output=True, text=True, check=True).stdout.split("\n")[0]
    assert out == "127.0.0.1 kept ['y']"
