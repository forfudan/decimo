"""Regenerates `docs/benchmarks.md` from measurements taken right now.

    pixi run benchdoc
    pixi run benchdoc --quick

It is run before a release, on an idle machine, and not in CI: the runners
there differ from one run to the next. `--quick` is for trying out a change to
the benchmarks. It takes small precisions, allows uncommitted changes and
writes to `temp/benchmarks.md`.

Every number in the generated document comes from this run; nothing is carried
over from a previous one. The document records the `main` commit it was
measured on -- the merge base, not `HEAD`, since a branch is squashed on merge
and its own commits never reach `main` -- so a reader can tell whether it is
current, and a stale table is visibly stale rather than quietly wrong.

Five comparisons, and they are not equally fair -- the document says so:

- `BigDecimal` against libmpdec, timed in C. CPython's `decimal` module *is*
  libmpdec, so this is an engine-to-engine comparison with no interpreter in
  the way.
- `BigInt` against GMP, also timed in C. This is the honest opponent: GMP is
  what a big-integer library is measured against.
- `BigInt` against CPython's `int`, which can only be reached through the
  interpreter. Those numbers include interpreter overhead and therefore
  flatter decimo; there is no way to remove it.
- `pi()` against mpmath and MPFR, each measured in a fresh process because
  both cache the constant.
- The special functions against mpmath, MPFR and Arb, one process for each
  measurement, so that the first call can be told from the later ones.
"""

from __future__ import annotations

import json
import os
import platform
import shutil
import subprocess
import sys
from datetime import date
from decimal import Decimal
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
DOC = ROOT / "docs" / "benchmarks.md"
HERE = Path(__file__).resolve().parent
PRECISIONS = [100, 1000, 10000, 100000, 1000000]
PI_LIBRARIES = [
    ("decimo", "decimo (BigDecimal)"),
    ("decimo_binary", "decimo (BigFloat)"),
    ("mpmath_gmpy", "mpmath + GMP"),
    ("mpfr", "MPFR"),
    ("mpmath", "mpmath (pure Python)"),
]


SPECIAL_PRECISIONS = [28, 100, 1000, 10000]
SPECIAL_LIBRARIES = [("mpmath", "mpmath + GMP"), ("mpfr", "MPFR"), ("arb", "Arb")]
SPECIAL_FUNCTIONS = [
    ("real", ["gamma", "lgamma", "digamma", "beta", "erf", "erfc", "zeta"]),
    ("complex", ["gamma", "lgamma", "digamma", "beta", "erf", "erfc", "zeta"]),
]
# Seconds after which a measurement of a special function is given up.
SPECIAL_LIMIT = 120


def run(cmd: list[str], **kwargs) -> str:
    return subprocess.run(
        cmd, cwd=ROOT, capture_output=True, text=True, check=True, **kwargs
    ).stdout


def merge_base_with_main(commit: str) -> str:
    """The newest commit on `main` that `commit` descends from.

    Recording `HEAD` was wrong on a branch: the pull request is squashed on
    merge, so the branch commits never reach `main` and the link in the
    document points at an object that is eventually collected. The merge base
    is on `main` by construction, so it stays reachable and a reader can go
    to it.

    `origin/main` rather than `main`, since a local `main` is often behind,
    and the merge base rather than `origin/main` itself, because main may have
    moved past the branch point -- its tip would then name code that was never
    measured. The two are the same commit whenever the branch is current.

    `origin/main` is whatever the last fetch left; a stale ref only moves the
    answer further back, which is still an ancestor and still true.
    """
    for ref in ("origin/main", "main"):
        try:
            return run(["git", "merge-base", commit, ref]).strip()
        except subprocess.CalledProcessError:
            continue
    return commit


def git_context() -> dict:
    commit = run(["git", "rev-parse", "HEAD"]).strip()
    base = merge_base_with_main(commit)
    dirty = bool(run(["git", "status", "--porcelain"]).strip())
    branch = run(["git", "rev-parse", "--abbrev-ref", "HEAD"]).strip()
    subject = run(["git", "log", "-1", "--format=%s"]).strip()
    return {
        "commit": base,
        "short": base[:7],
        "head": commit,
        "branch": branch,
        "subject": subject,
        "dirty": dirty,
    }


def pkg_config(package: str) -> tuple[list[str], list[str]] | None:
    """Compile and link flags from pkg-config, asked for separately.

    They have to stay apart. GNU ld resolves in command-line order and
    defaults to `--as-needed`, so a `-l` that comes before the source file
    sees no undefined symbols yet and is dropped, and the link fails. The
    Apple linker does not care, which is exactly why this would only show up
    on Linux.
    """
    if not shutil.which("pkg-config"):
        return None
    flags = []
    for what in ("--cflags", "--libs"):
        probe = subprocess.run(
            ["pkg-config", what, package], capture_output=True, text=True
        )
        if probe.returncode != 0:
            return None
        flags.append(probe.stdout.split())
    if not flags[1]:
        return None
    return flags[0], flags[1]


def library_prefixes(brew_package: str) -> list[str]:
    """Where to look for a library, Homebrew first if it is installed."""
    prefixes = []
    if shutil.which("brew"):
        found = subprocess.run(
            ["brew", "--prefix", brew_package], capture_output=True, text=True
        ).stdout.strip()
        if found:
            prefixes.append(found)
    return prefixes + ["/opt/homebrew", "/usr/local", "/usr"]


def libmpdec_flags() -> tuple[list[str], list[str]]:
    """Compile and link flags for libmpdec, however it is installed.

    `platforms` covers Linux as well as macOS, so this cannot assume Homebrew.
    Tries pkg-config, then Homebrew, then the usual prefixes.
    """
    from_pkg_config = pkg_config("libmpdec")
    if from_pkg_config:
        return from_pkg_config
    for prefix in library_prefixes("mpdecimal"):
        if (Path(prefix) / "include" / "mpdecimal.h").exists():
            return [f"-I{prefix}/include"], [f"-L{prefix}/lib", "-lmpdec"]
    raise SystemExit(
        "libmpdec headers not found. Install mpdecimal (macOS: "
        "`brew install mpdecimal`; Debian/Ubuntu: `apt install libmpdec-dev`)."
    )


def libgmp_flags() -> tuple[list[str], list[str]]:
    """Compile and link flags for GMP, however it is installed.

    Same shape as `libmpdec_flags()`, and the same reason: `platforms` covers
    Linux as well as macOS.
    """
    from_pkg_config = pkg_config("gmp")
    if from_pkg_config:
        return from_pkg_config
    for prefix in library_prefixes("gmp"):
        if (Path(prefix) / "include" / "gmp.h").exists():
            return [f"-I{prefix}/include"], [f"-L{prefix}/lib", "-lgmp"]
    raise SystemExit(
        "GMP headers not found. Install it (macOS: `brew install gmp`; "
        "Debian/Ubuntu: `apt install libgmp-dev`)."
    )


def build_c_benchmark(
    source: str, binary_name: str, flags: tuple[list[str], list[str]]
) -> Path:
    """Compile one of the C benchmarks.

    The source comes before the link flags, which is not cosmetic -- see
    `pkg_config()`.
    """
    binary = Path(os.environ.get("TMPDIR", "/tmp")) / binary_name
    cflags, ldflags = flags
    subprocess.run(
        [
            "cc",
            "-O2",
            *cflags,
            str(HERE / source),
            "-o",
            str(binary),
            *ldflags,
        ],
        check=True,
    )
    return binary


def build_libgmp() -> Path:
    return build_c_benchmark("bench_libgmp.c", "decimo_bench_libgmp", libgmp_flags())


def build_libmpdec() -> Path:
    return build_c_benchmark(
        "bench_libmpdec.c", "decimo_bench_libmpdec", libmpdec_flags()
    )


def pi_cold(library: str, precision: int) -> float | None:
    """Minimum over several cold measurements, each in its own process.

    One sample is not enough. A single descheduled process produced a
    10 000-digit reading fifty times too slow, which is exactly the kind of
    number that would sit in a published table looking plausible. Taking the
    minimum of a few costs a little wall-clock and removes the whole class of
    error.
    """
    if library.startswith("decimo"):
        return None  # taken from the Mojo run, which is already cold per call
    env = dict(os.environ)
    if library == "mpmath":
        env["MPMATH_NOGMPY"] = "1"
    samples = 1 if precision >= 1_000_000 else 3
    best = None
    for _ in range(samples):
        proc = subprocess.run(
            [
                "pixi",
                "run",
                "-e",
                "benchdoc",
                "python",
                str(HERE / "bench_python.py"),
                "--pi",
                library,
                str(precision),
            ],
            cwd=ROOT,
            capture_output=True,
            text=True,
            env=env,
        )
        tail = proc.stdout.strip().splitlines()
        if not tail or tail[-1] == "null":
            return None
        try:
            value = float(tail[-1])
        except ValueError:
            return None
        best = value if best is None else min(best, value)
    return best


def special_once(command: list[str]) -> dict | None:
    """One measurement in a new process, `None` if there is nothing to show."""
    try:
        text = run(command, timeout=SPECIAL_LIMIT)
    except subprocess.TimeoutExpired:
        return {"late": True}
    return json.loads(text)


def same_value(ours: dict, theirs: dict) -> bool:
    """Whether two results agree to 20 digits, in both parts."""
    for part in ("real", "imag"):
        x, y = Decimal(ours[part]), Decimal(theirs[part])
        if abs(x - y) > abs(x).scaleb(-20):
            return False
    return True


def special_functions(precisions: list[int]) -> tuple[dict, list[str]]:
    """Times the special functions and compares their values.

    Returns the measurements by kind, function, digits and library,
    and a line for each value that differs from decimo's.
    """
    binary = Path(os.environ.get("TMPDIR", "/tmp")) / "decimo_bench_special"
    source = str(HERE / "bench_special.mojo")
    build = ["pixi", "run", "mojo", "build", "-I", "src", "-D", "ASSERT=none"]
    run([*build, source, "-o", str(binary)])
    python = run(["pixi", "run", "-e", "benchdoc", "which", "python"]).strip()
    script = str(HERE / "bench_special.py")
    table, wrong = {}, []
    for kind, names in SPECIAL_FUNCTIONS:
        for name in names:
            print(f"  {name}, {kind} ...", file=sys.stderr)
            for digits in precisions:
                what = [name, kind, str(digits)]
                row = {"decimo": special_once([str(binary), *what])}
                for library, _label in SPECIAL_LIBRARIES:
                    row[library] = special_once([python, script, library, *what])
                table[kind, name, digits] = row
                ours = row["decimo"]
                for library, theirs in row.items():
                    if "real" in (theirs or {}) and "real" in ours:
                        if not same_value(ours, theirs):
                            wrong.append(f"{library}: {' '.join(what)}")
    return table, wrong


def human(nanoseconds: float | None) -> str:
    if nanoseconds is None:
        return "—"
    if nanoseconds < 1_000:
        return f"{nanoseconds:.1f} ns"
    if nanoseconds < 1_000_000:
        return f"{nanoseconds / 1_000:.2f} µs"
    if nanoseconds < 1_000_000_000:
        return f"{nanoseconds / 1_000_000:.2f} ms"
    return f"{nanoseconds / 1_000_000_000:.3f} s"


def ratio(ours: float | None, theirs: float | None) -> str:
    if not ours or not theirs:
        return "—"
    value = theirs / ours
    if 0.95 <= value <= 1.05:
        return "parity"
    if value > 1.0:
        return f"**{value:.2f}× faster**"
    return f"{1.0 / value:.2f}× slower"


def main() -> int:
    global DOC, PRECISIONS
    quick = "--quick" in sys.argv[1:]
    special_precisions = SPECIAL_PRECISIONS
    if quick:
        DOC = ROOT / "temp" / "benchmarks.md"
        PRECISIONS = PRECISIONS[:2]
        special_precisions = SPECIAL_PRECISIONS[:2]
    context = git_context()
    if context["dirty"] and not quick:
        print(
            "refusing to generate: the working tree has uncommitted changes, "
            "so the recorded commit would not describe what was measured.\n"
            "Commit or stash first.",
            file=sys.stderr,
        )
        return 1

    print("building libmpdec benchmark ...", file=sys.stderr)
    libmpdec_binary = build_libmpdec()
    print("running libmpdec ...", file=sys.stderr)
    libmpdec = json.loads(run([str(libmpdec_binary)]))

    print("building GMP benchmark ...", file=sys.stderr)
    libgmp_binary = build_libgmp()
    print("running GMP ...", file=sys.stderr)
    libgmp = json.loads(run([str(libgmp_binary)]))

    print("running decimo ...", file=sys.stderr)
    decimo = json.loads(
        run(
            [
                "pixi",
                "run",
                "mojo",
                "run",
                "-I",
                "src",
                "-D",
                "ASSERT=none",
                str(HERE / "bench_decimo.mojo"),
            ]
        )
    )

    print("running CPython ...", file=sys.stderr)
    cpython = json.loads(run(["pixi", "run", "python", str(HERE / "bench_python.py")]))

    pi_table: dict[str, dict[int, float | None]] = {
        "decimo": {int(k): v for k, v in decimo["pi"].items()},
        "decimo_binary": {int(k): v for k, v in decimo.get("pi_binary", {}).items()},
    }
    for library, _label in PI_LIBRARIES:
        if library.startswith("decimo"):
            continue
        pi_table[library] = {}
        for precision in PRECISIONS:
            print(f"  pi: {library} at {precision} ...", file=sys.stderr)
            pi_table[library][precision] = pi_cold(library, precision)

    print("running the special functions ...", file=sys.stderr)
    special, special_wrong = special_functions(special_precisions)
    for line in special_wrong:
        print(f"warning: a value differs from decimo's, {line}", file=sys.stderr)

    print("cross-checking pi against mpmath ...", file=sys.stderr)
    reference = subprocess.run(
        [
            "pixi",
            "run",
            "-e",
            "benchdoc",
            "python",
            "-c",
            "import mpmath; mpmath.mp.dps=110; print(mpmath.nstr(+mpmath.pi, 100))",
        ],
        cwd=ROOT,
        capture_output=True,
        text=True,
    ).stdout.strip()
    ours = decimo.get("pi_digits_100", "")
    agree = bool(reference) and ours[:101] == reference[:101]

    # Both sides claim exact arithmetic in the sweep. Check it rather than
    # assume it: a precision mismatch would make every sweep row meaningless
    # while still producing plausible timings.
    sweep_agree = decimo.get("sweep_digest") == libmpdec.get("sweep_digest")
    if not sweep_agree:
        print(
            "warning: decimo and libmpdec disagree on the 1000-digit product\n"
            f"  decimo:   {decimo.get('sweep_digest')}\n"
            f"  libmpdec: {libmpdec.get('sweep_digest')}",
            file=sys.stderr,
        )

    DOC.parent.mkdir(parents=True, exist_ok=True)
    DOC.write_text(
        render(
            context,
            decimo,
            libmpdec,
            libgmp,
            cpython,
            pi_table,
            agree,
            ours,
            reference,
            sweep_agree,
            special,
            special_wrong,
        )
    )
    print(f"wrote {DOC.relative_to(ROOT)}", file=sys.stderr)
    # The document is written either way, carrying its own warning banner, but
    # the exit status is what a script or a person running this will notice. A
    # digest mismatch means the two libraries were given different numbers, and
    # every row above it is then meaningless.
    if not sweep_agree or not agree or special_wrong:
        print(
            "FAILED: a cross-check did not pass; the document is written but "
            "its figures should not be used.",
            file=sys.stderr,
        )
        return 1
    return 0


def render(
    context,
    decimo,
    libmpdec,
    libgmp,
    cpython,
    pi_table,
    agree,
    ours,
    reference,
    sweep_agree,
    special,
    special_wrong,
) -> str:
    lines: list[str] = []
    add = lines.append

    add("# Benchmarks")
    add("")
    add("<!-- Generated by `pixi run benchdoc`. Do not edit: the next run")
    add("     overwrites this file. See benches/doc/generate.py. -->")
    add("")
    add(
        f"decimo {decimo_version()} · {date.today().isoformat()} · main [`{context['short']}`]"
        f"(https://github.com/forfudan/decimo/commit/{context['commit']})"
        f" · {cpython['machine']}, {cpython['platform']}"
    )
    add("")
    add(
        f"Mojo {mojo_version().replace('Mojo ', '')} · CPython "
        f"{cpython['python']} · libmpdec {libmpdec['version']} and GMP "
        f"{libgmp['version']}, both linked from C"
    )
    add("")
    add("*Input digits* is the size of the numbers that go in. *Precision* is")
    add("the most significant digits that a result may keep, as in Python's")
    add("`decimal`, where the default is 28.")
    add("")
    add("Each figure is the time of one call, on an idle machine: the fastest of")
    add("several rounds, or a single run for first calls and some slow ones.")
    add("*Faster* and *slower* say how decimo compares with the library to the")
    add("left. Regenerate with `pixi run benchdoc`.")
    add("")

    add("## BigDecimal")
    add("")
    add("Both inputs are integers of the same size. libmpdec is the C library")
    add("behind CPython's `decimal`, timed without the interpreter. `round`")
    add("drops the low half of the input; `parse` builds the value from its")
    add("string. The precision does not matter for these two.")
    add("")
    if sweep_agree:
        add("Verified this run: decimo and libmpdec agree on the length and the")
        add("last 24 digits of the product of two 1000-digit numbers.")
    else:
        add("> **Cross-check failed.** decimo and libmpdec produced different")
        add("> products from the same operands. Do not trust this table.")
    add("")
    add(
        "| Input digits | Precision | Operation | decimo | libmpdec | |"
        " CPython `decimal` | |"
    )
    add("|---|---|---|---|---|---|---|---|")
    for combo in sorted(decimo["bigdecimal"], key=lambda c: int(c.split(":")[0])):
        width, precision = combo.split(":")
        label = f"{int(width):,} | {int(precision):,}"
        for key, name in [
            ("add", "add"),
            ("subtract", "subtract"),
            ("multiply", "multiply"),
            ("divide", "divide"),
            ("round", "round"),
            ("from_string", "parse"),
        ]:
            ours_ns = decimo["bigdecimal"][combo][key]
            theirs = libmpdec["bigdecimal"][combo][key]
            python = cpython["cpython_decimal"][combo][key]
            add(
                f"| {label} | {name} | {human(ours_ns)} | {human(theirs)} | "
                f"{ratio(ours_ns, theirs)} | {human(python)} | "
                f"{ratio(ours_ns, python)} |"
            )
    add("")

    add("## sqrt, exp, ln, power")
    add("")
    add("The input is always `2.3456789`, and power is `2.3456789 ** 1.5`. A")
    add("precision of 100,000 is left out because `mpd_exp` needs 82 seconds")
    add("there and `mpd_ln` 239 seconds.")
    add("")
    add("| Precision | Operation | decimo | libmpdec | |")
    add("|---|---|---|---|---|")
    for precision in sorted(decimo["higher"], key=int):
        for key, name in [
            ("sqrt", "sqrt"),
            ("exp", "exp"),
            ("ln", "ln"),
            ("power", "power"),
        ]:
            ours_ns = decimo["higher"][precision][key]
            theirs = libmpdec["higher"][precision][key]
            add(
                f"| {int(precision):,} | {name} | {human(ours_ns)} | "
                f"{human(theirs)} | {ratio(ours_ns, theirs)} |"
            )
    add("")

    render_special(add, special, special_wrong)

    add("## BigInt against GMP and CPython's int")
    add("")
    add("GMP is the reference implementation for big integers and the harder")
    add("opponent, timed in C. CPython's integers can only be reached through")
    add("the interpreter, so those include its overhead — read the large sizes")
    add("as the real ones. Results are exact, so there is no precision. For")
    add("division, the input digits are those of the divisor, and the dividend")
    add("has about twice as many.")
    add("")
    reused = libgmp.get("bigint_reused", {}).get("100", {}).get("add")
    fresh = libgmp.get("bigint", {}).get("100", {}).get("add")
    if reused and fresh:
        add("An `mpz_t` always lives on the heap. Adding two 100-digit values")
        add(f"costs GMP {human(fresh)} into a fresh result against {human(reused)}")
        add("into a reused one, so most of it is `malloc` and `free`. decimo")
        add("keeps small values inside the struct, which is why it leads at the")
        add("small end and trails at the large one, where the algorithm is all")
        add("that is left.")
        add("")
    add("| Input digits | Operation | decimo | GMP | | CPython `int` | |")
    add("|---|---|---|---|---|---|---|")
    for width in sorted(decimo["bigint"], key=int):
        for key, name in [
            ("add", "add"),
            ("multiply", "multiply"),
            ("floor_divide", "floor divide"),
            ("sqrt", "sqrt"),
        ]:
            ours_ns = decimo["bigint"][width][key]
            gmp_ns = libgmp["bigint"][width][key]
            theirs = cpython["cpython_int"][width][key]
            add(
                f"| {int(width):,} | {name} | {human(ours_ns)} | "
                f"{human(gmp_ns)} | {ratio(ours_ns, gmp_ns)} | "
                f"{human(theirs)} | {ratio(ours_ns, theirs)} |"
            )
    add("")

    add("## pi()")
    add("")
    add("mpmath and MPFR cache the constant, so each of their measurements runs")
    add("in a new process. decimo is timed on the computation itself, without")
    add("its cache. Every figure includes the conversion to a decimal string.")
    add("")
    add("The two decimo columns compute the same series through the same")
    add("integer code and differ only in where the digits end up.")
    add("")
    header = "| Precision | " + " | ".join(label for _, label in PI_LIBRARIES) + " |"
    add(header)
    add("|" + "---|" * (len(PI_LIBRARIES) + 1))
    for precision in PRECISIONS:
        cells = [
            human(pi_table.get(library, {}).get(precision))
            for library, _label in PI_LIBRARIES
        ]
        add(f"| {precision:,} | " + " | ".join(cells) + " |")
    add("")
    if not agree:
        add("> **Cross-check failed.** decimo's pi(100) did not match mpmath")
        add("> in this run. Treat the table above as unverified.")
        add(">")
        add(f"> decimo: `{ours[:60]}`")
        add(f"> mpmath: `{reference[:60]}`")
        add("")
    if any(
        v is None
        for lib in ("mpmath", "mpmath_gmpy", "mpfr")
        for v in pi_table.get(lib, {}).values()
    ):
        add("Entries shown as — need the optional environment:")
        add("`pixi install -e benchdoc`.")
        add("")
    return "\n".join(lines)


def render_special(add, special: dict, wrong: list[str]) -> None:
    """Writes the tables of the special functions."""

    def cell(row: dict, library: str, key: str) -> str:
        found = row[library] or {}
        return f"over {SPECIAL_LIMIT} s" if "late" in found else human(found.get(key))

    def against(row: dict, library: str, key: str) -> str:
        ours, theirs = row["decimo"] or {}, row[library] or {}
        return ratio(ours.get(key), theirs.get(key))

    add("## Special functions")
    add("")
    add("The input is about 2.2, or about 2.2 + 1.7i, and the second one of")
    add("`beta` about 3.7, or about 3.7 + 1.2i. Inputs have as many digits as")
    add("the precision. MPFR is called through gmpy2, which has no `beta`, and")
    add(
        f"Arb through python-flint. *Over {SPECIAL_LIMIT} s* means that the first call and"
    )
    add("the later ones together did not finish in that time.")
    add("")
    add("They do not promise the same. decimo rounds correctly and gives a")
    add("decimal number. MPFR rounds correctly to a binary one. Arb gives an")
    add("interval that holds the value, and mpmath a value that is nearly")
    add("always right to the last digits. Arb has no `beta`, so it is three")
    add("gammas there.")
    add("")
    if wrong:
        add("> **Cross-check failed.** These values differ from decimo's:")
        add("> " + "; ".join(wrong) + ".")
    else:
        add("Verified this run: all results agree to 20 digits.")
    add("")
    for kind, title in [("real", "BigDecimal"), ("complex", "BigComplex")]:
        rows = {key[1:]: row for key, row in special.items() if key[0] == kind}
        shown = [
            (library, label)
            for library, label in SPECIAL_LIBRARIES
            if any(row[library] for row in rows.values())
        ]
        labels = "".join(f" {label} | |" for _, label in shown)
        add(f"### {title}")
        add("")
        add("| Function | Precision | decimo |" + labels)
        add("|---" * (3 + 2 * len(shown)) + "|")
        for (name, digits), row in rows.items():
            cells = [name, f"{digits:,}", cell(row, "decimo", "best")]
            for library, _label in shown:
                cells += [cell(row, library, "best"), against(row, library, "best")]
            add("| " + " | ".join(cells) + " |")
        add("")
        add("The table above leaves out the first call in a process. That call")
        add("also works out constants and Bernoulli numbers, which later ones find")
        add("in a cache:")
        add("")
        add("| Function | Precision | decimo |" + labels)
        add("|---" * (3 + 2 * len(shown)) + "|")
        for (name, digits), row in rows.items():
            if digits < 1000 < max(key[1] for key in rows):
                continue
            cells = [name, f"{digits:,}", cell(row, "decimo", "first")]
            for library, _label in shown:
                cells += [cell(row, library, "first"), against(row, library, "first")]
            add("| " + " | ".join(cells) + " |")
        add("")


def decimo_version() -> str:
    """The version in `pixi.toml`."""
    for line in (ROOT / "pixi.toml").read_text().splitlines():
        if line.startswith("version = "):
            return line.split('"')[1]
    return "unknown"


def mojo_version() -> str:
    try:
        return (
            subprocess.run(
                ["pixi", "run", "mojo", "--version"],
                cwd=ROOT,
                capture_output=True,
                text=True,
            )
            .stdout.strip()
            .splitlines()[-1]
        )
    except Exception:
        return "unknown"


if __name__ == "__main__":
    sys.exit(main())
