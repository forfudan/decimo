"""Build a self-contained decimo wheel, and optionally upload it.

Run it through pixi, which puts the build tools on the path:

    pixi run release                  # build the wheel, stop there
    pixi run release --testpypi       # ... and upload to TestPyPI
    pixi run release --pypi           # ... and upload to PyPI
    pixi run release --version 0.14.0 # a release instead of a dev stamp

The version defaults to the library's own, from `pixi.toml`, with a UTC
timestamp after it: `0.14.0.devYYYYMMDDHHMMSS`. The wheel is the Mojo library
packaged for Python, so the two carry the same number, and PyPI, which
refuses the same version twice, still takes every development build.

The interesting part is the vendoring. `_decimo.so` does not stand alone: it
loads the Mojo runtime libraries through an `@rpath` that points at the pixi
environment on the machine that built it. A wheel with that path in it works
only here. So the libraries are copied in next to the extension and every
`@rpath` is rewritten to `@loader_path`, which means "the directory I am in".
Since Mojo 1.3 they come to about 6 MB, and one of them ends in `.so`
rather than `.dylib`.

On Linux that job belongs to `auditwheel repair`: it copies the libraries
in, rewrites the rpath with patchelf, and retags the wheel `manylinux` so
PyPI accepts it. The environment's `lib` directory is put on
`LD_LIBRARY_PATH` so auditwheel can find them.

Run it in one of the per-interpreter environments (`pixi run -e py313
release`, `pixi run -e py314 release`): the extension is tagged for the
interpreter that built it.
"""

import argparse
import os
import re
import shutil
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
PACKAGE = HERE / "src" / "decimo"
REPOSITORY = HERE.parent
# The environment this script runs in, which is where `mojo` put the runtime.
ENVIRONMENT_LIBRARY = Path(sys.prefix) / "lib"


def run(command, **kwargs):
    print("  $", " ".join(str(part) for part in command))
    return subprocess.run(command, check=True, **kwargs)


def dependencies_of(binary):
    """The `@rpath/...` libraries a Mach-O file loads."""
    output = subprocess.run(
        ["otool", "-L", str(binary)], capture_output=True, text=True, check=True
    ).stdout
    found = []
    for line in output.splitlines()[1:]:
        name = line.strip().split(" ")[0]
        if name.startswith("@rpath/"):
            found.append(name[len("@rpath/") :])
    return found


def existing_rpaths(binary):
    output = subprocess.run(
        ["otool", "-l", str(binary)], capture_output=True, text=True, check=True
    ).stdout
    return re.findall(r"path (.+) \(offset \d+\)", output)


def point_at_own_directory(binary):
    """Rewrite the load paths so the file looks beside itself, not at pixi.

    Editing a Mach-O file invalidates its code signature, and macOS answers an
    invalid signature by killing the process outright -- no exception, no
    message, just SIGKILL on import. So every file that is touched is re-signed
    ad-hoc afterwards. Skipping this produced a wheel that imported fine while
    the pixi environment was present and died silently anywhere else.
    """
    for path in existing_rpaths(binary):
        if path == "@loader_path":
            continue
        subprocess.run(
            ["install_name_tool", "-delete_rpath", path, str(binary)],
            check=True,
            capture_output=True,
        )
    if "@loader_path" not in existing_rpaths(binary):
        run(["install_name_tool", "-add_rpath", "@loader_path", str(binary)])
    run(["codesign", "--force", "--sign", "-", str(binary)])


def vendor_runtime():
    """Copy the Mojo runtime libraries into the package and re-point them."""
    extension = PACKAGE / "_decimo.so"
    if not extension.exists():
        sys.exit(
            f"{extension} is missing -- run `pixi run buildpy` first "
            "(the `release` task normally does that for you)."
        )
    if sys.platform != "darwin":
        # Linux: nothing to do before the build; `repair_linux_wheel()`
        # runs auditwheel on the result.
        for stale in PACKAGE.glob("*.so.*"):
            stale.unlink()
        return []

    # Start from a clean package directory. Leaving last run's libraries in
    # place would skip them here and, worse, leave them unsigned after the
    # extension beside them was rebuilt.
    for stale in [*PACKAGE.glob("*.dylib"), *PACKAGE.glob("lib*.so")]:
        stale.unlink()

    copied = []
    pending = [extension]
    while pending:
        binary = pending.pop()
        for name in dependencies_of(binary):
            destination = PACKAGE / name
            if destination.exists():
                continue
            source = ENVIRONMENT_LIBRARY / name
            if not source.exists():
                sys.exit(f"cannot find {name} in {ENVIRONMENT_LIBRARY}")
            shutil.copy2(source, destination)
            destination.chmod(0o755)
            copied.append(destination)
            pending.append(destination)

    for binary in [extension, *copied]:
        point_at_own_directory(binary)

    total = sum(path.stat().st_size for path in copied)
    print(f"  vendored {len(copied)} libraries, {total / 1e6:.2f} MB")
    return copied


def repair_linux_wheel(wheel, distribution):
    """Make a Linux wheel self-contained and manylinux-tagged."""
    environment = dict(os.environ)
    environment["LD_LIBRARY_PATH"] = ":".join(
        part
        for part in [str(ENVIRONMENT_LIBRARY), environment.get("LD_LIBRARY_PATH")]
        if part
    )
    repaired = distribution / "repaired"
    run(
        ["auditwheel", "repair", "--wheel-dir", str(repaired), str(wheel)],
        env=environment,
    )
    wheel.unlink()
    # Hand back the wheel this call produced. Picking the newest name out of
    # `dist` instead would return another interpreter's wheel, since one per
    # interpreter is kept there on purpose.
    moved = None
    for path in repaired.glob("*.whl"):
        moved = Path(shutil.move(str(path), distribution / path.name))
    shutil.rmtree(repaired)
    if moved is None:
        raise SystemExit("auditwheel produced no wheel")
    return moved


PROJECT_FILE = HERE.parent / "pixi.toml"
LIBRARY_FILE = HERE.parent / "src" / "decimo" / "__init__.mojo"


def library_version():
    """The version of the Mojo library, which the wheel takes as its own."""
    match = re.search(r'^version = "([^"]+)"', PROJECT_FILE.read_text(), re.MULTILINE)
    if match is None:
        raise SystemExit(f"no version in {PROJECT_FILE}")
    version = match.group(1)

    # `DECIMO_VERSION` is what the CLI prints, and it is supposed to say the
    # same thing. A release with the two disagreeing would ship a package
    # whose own `--version` contradicts it.
    declared = re.search(r'DECIMO_VERSION = "([^"]+)"', LIBRARY_FILE.read_text())
    if declared is not None and declared.group(1) != version:
        print(
            f"  warning: {LIBRARY_FILE.name} says {declared.group(1)} where"
            f" pixi.toml says {version}"
        )
    return version


VERSION_FILE = PACKAGE / "_version.py"


def write_version(version):
    """Stamp the version hatchling reads, keeping the old text to put back.

    `_version.py` is tracked, so leaving a build stamp in it would leave the
    working tree dirty -- and `pixi run benchdoc` refuses to measure a dirty
    tree. The original is restored once the wheel is built.
    """
    previous = VERSION_FILE.read_text() if VERSION_FILE.exists() else None
    VERSION_FILE.write_text(
        '"""Written by `pixi run release`. Do not edit."""\n\n'
        f'__version__ = "{version}"\n'
    )
    print(f"  version {version}")
    return previous


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--version",
        help=(
            "version to stamp (default: the library version from pixi.toml"
            " with a .devYYYYMMDDHHMMSS stamp, UTC)"
        ),
    )
    parser.add_argument(
        "--pypi", action="store_true", help="upload to PyPI when the build works"
    )
    parser.add_argument(
        "--testpypi", action="store_true", help="upload to TestPyPI instead"
    )
    arguments = parser.parse_args()

    if arguments.pypi and arguments.testpypi:
        sys.exit("choose one of --pypi and --testpypi, not both")

    version = arguments.version or (
        library_version() + datetime.now(timezone.utc).strftime(".dev%Y%m%d%H%M%S")
    )

    print("Preparing the package")
    previous_version_file = write_version(version)
    vendor_runtime()

    # Only this interpreter's previous wheels are cleared, so building py313
    # and then py314 leaves both in `dist/` for one upload.
    distribution = HERE / "dist"
    distribution.mkdir(exist_ok=True)
    interpreter = f"cp{sys.version_info.major}{sys.version_info.minor}"
    for stale in distribution.glob(f"*-{interpreter}-*.whl"):
        stale.unlink()

    print("Building the wheel")
    run(
        [sys.executable, "-m", "build", "--wheel", "--outdir", str(distribution)],
        cwd=HERE,
    )

    if previous_version_file is not None:
        VERSION_FILE.write_text(previous_version_file)

    wheels = sorted(distribution.glob(f"*-{interpreter}-*.whl"))
    if not wheels:
        sys.exit("no wheel was produced")
    wheel = wheels[-1]
    if sys.platform != "darwin":
        print("Repairing the wheel for manylinux")
        wheel = repair_linux_wheel(wheel, distribution)
    print(f"\n  {wheel}  ({wheel.stat().st_size / 1e6:.2f} MB)")

    print("\nChecking the metadata")
    run([sys.executable, "-m", "twine", "check", str(wheel)])

    if not (arguments.pypi or arguments.testpypi):
        print(
            "\nBuilt, not uploaded. Add --testpypi or --pypi to upload.\n"
            "Install it here to try it out:\n"
            f"  pip install --force-reinstall {wheel}"
        )
        return 0

    target = "testpypi" if arguments.testpypi else "pypi"
    if not (os.environ.get("TWINE_PASSWORD") or os.environ.get("TWINE_API_KEY")):
        print(
            f"\nAbout to upload to {target}. twine will ask for a token, or "
            "you can set TWINE_USERNAME=__token__ and TWINE_PASSWORD=pypi-..."
        )
    print(f"\nUploading to {target}")
    command = [sys.executable, "-m", "twine", "upload"]
    if arguments.testpypi:
        command += ["--repository", "testpypi"]
    command.append(str(wheel))
    run(command)
    print(f"\nUploaded {wheel.name} to {target}.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
