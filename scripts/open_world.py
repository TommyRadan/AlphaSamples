#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2015-2026 Tomislav Radanovic

"""Makes and runs the open world demo (projects/open_world), whose content is
too large to commit: 53 MB as generated and 1.9 GB cooked, most of it the
simplified meshes and textures of its distant cells.

  open_world.py generate [--part] [--jobs n]
  open_world.py cook --cook <alpha_cook> [--jobs n] [-- <arguments of the cook>]
  open_world.py run --runner <AlphaSamples> [--drive m] [--sync] [-- <arguments of the runner>]
  open_world.py digests

generate writes the content into build/open_world/content, where the
project's file looks for it, and holds it to the digest committed beside
the seed (projects/open_world/content.sha256), so every platform makes the
same bytes. digests writes those anew, for a change of the seed or of the
generator.

cook packs the content into an archive in build/open_world/cooked. A Release
alpha_cook takes about four minutes over the whole world. A Debug one takes
two over the part and, by that, about half an hour over the whole.

run runs the cooked world until its journey is over and fails unless the
journey's checks passed, all of them (content/scripts/open_world/director.lua
lists them): an error in the log fails it, and so does a run that ends before
the journey does. The arguments after -- go to the runner (its backend, a
screenshot). The driver, the validation layer and, on Linux without a display,
xvfb-run are the caller's.

Two reductions make it fit a machine without a graphics card, and neither
changes a check: --drive keeps only that many metres of the end of the car's
drive, 4 km long in full, and --part writes only the 4 by 4 km around the
villages the journey ends in, for a Debug alpha_cook.
"""

import argparse
import os
import re
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WORLD = ROOT / "build/open_world"
GENERATOR = ROOT / "scripts/generate_open_world_content.py"
DIGESTS = ROOT / "projects/open_world/content.sha256"
PART = ("22", "18", "8")  # the cells --part keeps, as the generator's --window takes them
FRAME_TIME = 5.0 / 60.0  # seconds: the most fixed steps the engine takes in a frame


def generate_into(output, part, jobs):
    # The digest of the content, or None when the generator failed.
    command = [sys.executable, str(GENERATOR), *(["--window", *PART] if part else []),
               *(["--jobs", str(jobs)] if jobs else []), str(output)]
    done = subprocess.run(command, check=False, stdout=subprocess.PIPE, text=True)
    print(done.stdout, end="", flush=True)
    digest = re.search(r"^open world: digest ([0-9a-f]{64})$", done.stdout, re.MULTILINE)
    return digest.group(1) if done.returncode == 0 and digest else None


def generate(options):
    digest = generate_into(WORLD / "content", options.part, options.jobs)
    if digest is None:
        return 1
    kept = dict(reversed(line.split()) for line in DIGESTS.read_text(encoding="utf-8").splitlines())
    if kept["part" if options.part else "whole"] != digest:
        print("open_world.py: the content is not the one %s names: either this platform made other bytes, or the seed, "
              "the generator or the car's scene changed without `open_world.py digests`" % DIGESTS.relative_to(ROOT))
        return 1
    return 0


def write_digests(options):
    lines = []
    for name in ("part", "whole"):
        digest = generate_into(WORLD / "content", name == "part", options.jobs)
        if digest is None:
            return 1
        lines.append("%s  %s\n" % (digest, name))
    DIGESTS.write_bytes("".join(lines).encode())
    return 0


def run_logged(command, log, environment=None):
    with open(log, "wb") as out:
        code = subprocess.run(command, check=False, env=environment, stdout=out, stderr=subprocess.STDOUT).returncode
    return code, Path(log).read_text(encoding="utf-8", errors="replace").splitlines()


def cook(options):
    started = time.monotonic()
    code, log = run_logged([str(Path(options.cook).resolve()), "--archive",
                            *(["--jobs", str(options.jobs)] if options.jobs else []), *options.arguments,
                            str(ROOT / "projects/open_world"), str(WORLD / "cooked")], options.log)
    text = "\n".join(log)
    archive = WORLD / "cooked/content.apak"
    trouble = [line for line in log if re.search(r"\[(WRN|ERR|FTL)\]", line)]
    hlods = re.search(r"(\d+) world cell HLODs", text)
    coarse = re.search(r"(\d+) HLODs of coarser levels", text)
    if code != 0 or trouble or not archive.is_file() or not hlods or not coarse:
        print("\n".join(trouble[:20] or log[-20:]))
        print("open_world.py: the cook failed (exit %d), see %s" % (code, options.log))
        return 1
    print("open world: cooked in %.0f s: the HLODs of %d cells and %s of coarser levels, an archive of %.0f MB"
          % (time.monotonic() - started, int(hlods.group(1)) - int(coarse.group(1)), coarse.group(1),
             archive.stat().st_size / 1e6))
    return 0


def run(options):
    if not (WORLD / "cooked/content.apak").is_file():
        print("open_world.py: there is no cooked world in %s: generate and cook it first" % WORLD)
        return 1
    started = time.monotonic()
    environment = dict(os.environ, ALPHAENGINE_OPEN_WORLD_QUIT="1")
    if options.drive is not None:
        environment["ALPHAENGINE_OPEN_WORLD_DRIVE"] = str(options.drive)
    if options.sync:
        environment["VK_LAYER_ENABLES"] = "VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT"
    code, log = run_logged([str(Path(options.runner).resolve()), "--project", str(WORLD / "cooked"), "--width", "640",
                            "--height", "360", "--frames", str(options.frames), "--frame-time", "%.7f" % FRAME_TIME,
                            "--fail-on-error", *options.arguments], options.log, environment)
    for line in log:
        if "open world: " in line:
            print(line[line.index("open world: "):])
    passed = any("open world: the journey's checks passed" in line for line in log)
    if code != 0 or not passed:
        print("\n".join([line for line in log if re.search(r"\[(ERR|FTL)\]|Validation Error", line)][:20]))
        print("open_world.py: the run failed (exit %d%s), see %s"
              % (code, "" if passed else ", the journey's checks did not pass", options.log))
        return 1
    print("open world: ran in %.0f s" % (time.monotonic() - started))
    return 0


def main():
    parser = argparse.ArgumentParser(description="Makes and runs the open world demo; see the top of this file.")
    verbs = parser.add_subparsers(dest="verb", required=True)
    verb = verbs.add_parser("generate", help="write the content into build/open_world/content")
    verb.add_argument("--part", action="store_true", help="only the 4 by 4 km around the journey's end")
    verb.add_argument("--jobs", type=int)
    verb.set_defaults(do=generate)
    verb = verbs.add_parser("digests", help="write the committed digests anew")
    verb.add_argument("--jobs", type=int)
    verb.set_defaults(do=write_digests)
    verb = verbs.add_parser("cook", help="pack the content into an archive in build/open_world/cooked")
    verb.add_argument("--cook", required=True, help="the alpha_cook to use")
    verb.add_argument("--jobs", type=int)
    verb.add_argument("--log", default="cook-open_world.log")
    verb.set_defaults(do=cook)
    verb = verbs.add_parser("run", help="run the cooked world's journey and hold it to its checks")
    verb.add_argument("--runner", required=True, help="the AlphaSamples to run")
    verb.add_argument("--drive", type=float, help="only this many metres of the end of the drive")
    verb.add_argument("--sync", action="store_true", help="with synchronization validation (Vulkan)")
    verb.add_argument("--frames", type=int, default=6000, help="the most frames; the run ends with the journey")
    verb.add_argument("--log", default="smoke-open_world.log")
    verb.set_defaults(do=run)
    arguments, passed_on = sys.argv[1:], []
    if "--" in arguments:
        at = arguments.index("--")
        arguments, passed_on = arguments[:at], arguments[at + 1:]
    options = parser.parse_args(arguments)
    options.arguments = passed_on
    return options.do(options)


if __name__ == "__main__":
    sys.exit(main())
