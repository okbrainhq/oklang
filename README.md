# OkLang

OkLang is a small statically typed language that compiles **a file of one or more functions** to plain C11 for native apps to link. The compiler is a single C file, `src/ok.c`, with no external dependencies.

OkLang originally targeted pure decision rules over `Int`, `Bool`, and `Text` (v0.1–v0.2). That decision-only scope is now superseded: starting in v0.3, extended by the **v0.4 contract** ([systems/v4.md](systems/v4.md)), by functions that call each other in **v0.5**, and by records in **v0.6**, OkLang expresses bounded in-language systems processing over caller-provided buffers (`Bytes`, `Samples`) and open file handles (`File`) while keeping memory allocation, file opening/closing, and OS policy on the native C host.

> **Status & scope:** Proof of concept. The compiler and [GUIDE.md](GUIDE.md) implement v0.6. The sibling project OkPhotos, where v0.6 was written, uses it with its own copy of the same compiler source and guide; that work lives in OkPhotos, and **no OkPhotos integration code** is included here. Correctness and timings against C in [systems/RESULTS.md](systems/RESULTS.md) were measured with v0.4, whose programs v0.6 translates to the same C. UI (HTML/JS/CSS) is outside the language, and there is **no frontend or WebAssembly generation target**.

```ok
// v0.4 example (from systems/current/disk.ok): chunked positional copy + sync
fn copy(input: File, output: File, scratch: Bytes, start: Int, count: Int) -> Int {
    let chunk_cap = len(scratch);
    if start < 0 or count < 0 or chunk_cap == 0 or not add_fits(start, count) {
        return -1;
    }
    for copied in 0..count step chunk_cap {
        let want = min(chunk_cap, count - copied);
        if read_at(input, scratch, start + copied, want) != want {
            return -2;
        }
        if write_at(output, scratch, copied, want) != want {
            return -2;
        }
    }
    if sync(output) != 0 {
        return -3;
    }
    return count;
}
```

v0.5 adds direct calls to functions defined earlier in the file:

```ok
fn level(value: Int, white: Int, lift: Int) -> Int {
    return clamp(value * 255 / white + lift, 0, 255);
}

fn levels(pixels: Bytes, count: Int, white: Int, lift: Int) -> Int {
    for i in 0..count {
        for c in 0..3 { pixels[3 * i + c] = level(pixels[3 * i + c], white, lift); }
    }
    return count;
}
```

v0.6 adds records, which are values with named `Int` and `Bool` fields:

```ok
record Edit { rating: Int, pick: Bool }

fn rate(old: Edit, rating: Int) -> Edit {
    if rating < 0 or rating > 5 { return old; }
    return Edit { rating: rating, pick: old.pick or rating == 5 };
}
```

## v0.6 language contract

v0.4 as defined in [systems/v4.md](systems/v4.md), plus functions and records. Implemented by `src/ok.c`; [GUIDE.md](GUIDE.md) is the full guide:

- **Records (v0.6):** `record NAME { FIELD: TYPE, ... }` above its first use, with 1 to 64 `Int` or `Bool` fields; up to 256 in a file. A literal gives every field by name, in the declared order; `name.field` reads one. Records never change and are passed by value as parameters, results, `let` values and conditional results. They cannot be compared, nested or held in a `var`.
- **C header (v0.6):** `ok header FILE.ok` prints the C declarations of every function and record of a file. Headers of several files can be included together, also if they declare the same record; one with other fields stops the C compiler.
- **Functions (v0.5):** up to 256 in a file, each callable from the ones below it. Arguments match the parameter types exactly and are evaluated once, left to right; `Bytes`, `Samples` and `File` parameters can be passed on. A trap in a called function returns its status from every caller. Every function is exported as `ok_fn_<name>`; `ok check` and the CLI describe the last one. Every v0.2 to v0.5 program gives the same C as before.
- **Types:** scalar `Int` (signed 64-bit), `Bool`, and `Text`; borrowed parameter-only `Bytes` (mutable `0..255`), `Samples` (mutable `-32768..32767`), and `File` (open file descriptor). Borrowed values cannot be returned, bound with `let`/`var`, or compared.
- **Bindings & control flow:** immutable parameters and `let`, mutable `Int`-only `var`, `if`/`else` statements, short-circuit `if ... then ... else ...` conditional expressions, definite-return checking on every path, and bounded half-open loops `for i in 0..UPPER [step STRIDE] { ... }`. Bounds and optional `STRIDE` are evaluated once left-to-right before the loop starts; `STRIDE <= 0` traps even when `UPPER <= 0`, and the final advance past `UPPER` never overflows `Int`.
- **Checked `Int` arithmetic & v0.4 `Int` built-ins:** overflow and `/` or `%` by zero trap at run time instead of wrapping. v0.4 adds `add_fits(x, y) -> Bool` (overflow check without trapping), `min(a, b) -> Int`, and `clamp(x, lo, hi) -> Int` (traps if `lo > hi`).
- **Buffer & file built-ins:** `len(buf)`, checked `buf[i]` reads and `buf[i] = val;` writes (index and element-range traps), `read_at(file, buf, offset, count)` / `write_at(file, buf, offset, count)` (one positional syscall starting at `buf[0]`, retrying `EINTR` only, returning bytes transferred or `-1`), and `sync(file)` (`0` or `-1`).
- **C11 embedding ABI (`-DOK_NO_MAIN`):** emits `int ok_fn_<name>(..., <ret> *ok_out)` returning `0` on success (result stored in `*ok_out`) or a nonzero runtime error code (`*ok_out` untouched). It is the same for every function of a file. Each `Bytes` parameter expands to `(uint8_t *, int64_t)`, `Samples` to `(int16_t *, int64_t)`, and `File` to `int` fd. A record `R` is passed as `const ok_rec_R *` and returned through `ok_rec_R *ok_out`. A file whose last function takes and returns only scalars also emits a standalone CLI `main` when compiled without `-DOK_NO_MAIN`.

## Real processing vs. current host boundary

| Layer | Responsibility |
|---|---|
| **In OkLang** | Pure scalar decision rules; bounded buffer kernels (e.g., signed PCM16 mixing with saturation in `audio.ok`, 2×2 RGB8 box-filter downsampling in `image.ok`); chunked positional file transfer and flush control (`disk.ok`); checked arithmetic, bounds/range checks, and guaranteed-terminating loops. |
| **Native C host** | Opening, creating, truncating, and closing files (`File` fds; OkLang has no paths); allocating, sizing, and owning non-overlapping `Bytes`/`Samples` buffers; codecs, parsing/serialization, networking, locking, concurrency, `errno` inspection, and platform policy. |
| **Outside OkLang** | All UI code (HTML, JS, CSS). There is no frontend/JS/WASM generation target and no OkPhotos (or other app) integration code here. |

The standalone [demo](demo/README.md) illustrates offline C11 embedding (`-DOK_NO_MAIN`) of a single scalar rule (`demo/fits.ok`); it emulates predicates locally and does not modify or link against OkPhotos.

## Quickstart & test commands

Needs Linux with a C11 compiler (`cc`), `make`, and a POSIX shell. The random-program and record tests also need `python3` (3.8+), and the record tests a compiler with `-fsanitize=address,undefined`; without `python3` they are skipped. `make test-v5` needs `patch`. Systems verification (`systems/run.sh`, `systems/score.sh`) additionally needs Linux 5.9+, `nm`, `sha256sum`, and `awk`.

From `oklang/`:

```sh
# Build compiler and try a scalar CLI example
make
./ok check examples/parking.ok
mkdir -p build
./ok emit examples/parking.ok > build/parking.c
cc -std=c11 build/parking.c -o build/parking
./build/parking 130 car false                       # prints 1200

# Optional: the same compiler, but it emits faster C with the same results
make ok-opt
./ok-opt emit examples/parking.ok > build/parking-opt.c

# Core compiler, embedding demo, and historical scalar benchmark
make test                                           # language/compiler tests (default, -v1, then records), fuzzing included
make test-v5                                        # the same C as the v0.5 compiler for every v0.5 program here
sh demo/test.sh                                     # standalone C11 embedding demo
sh bench/all.sh                                     # v0.1 vs v0.2 scalar benchmark

# Systems tasks (audio.ok, image.ok, disk.ok)
sh systems/run.sh systems/base                      # correctness vs C reference (264 + 310 + 255 cases)
sh systems/run.sh systems/base perf                 # correctness + paired timings vs C
sh systems/score.sh systems/v4                      # score all 7 v4 submissions
sh systems/size.sh                                  # static v3 vs v4 code-size & feature-adoption summary
```

## Systems evaluation & benchmarks

- **Systems authoring (v3 vs v4):** [systems/AUTHORING.md](systems/AUTHORING.md) (reproduced by `sh systems/size.sh`) summarizes static code size and v4 feature adoption across all 7 unassisted model submissions (comments and whitespace excluded: **8,963 → 8,017** code chars, **-10.6%**; **497 → 427** code lines, **-14.1%**; 27 v4 feature uses across 7/7 models) plus a descriptive `base .ok` vs `ref C` size comparison. It does not score correctness or performance.
- **Systems correctness & performance:** [systems/RESULTS.md](systems/RESULTS.md) — all 14 submission sets (7 models, v3 and v4) pass every case. Idiomatic v4 took 0.97x to 1.05x the time of plain C on audio, image and disk; the v3 compiler took 1.59x to 2.02x on audio and image. One machine; see the report for noise and caveats, and [systems/results/](systems/results/) for raw data.
- **Earlier scalar benchmark (v0.1 vs v0.2):** [bench/RESULTS.md](bench/RESULTS.md) (all 14 scalar submissions passed 67/67 cases; v0.2 code was 27% smaller on those three decision tasks).

## Limitations

- **Calls only go up the file:** no recursion, forward calls, overloads, modules or imports; a helper needed in two files must be written in both, under different names, because every function is exported. In a file with several functions none can have the name of a built-in one.
- **Calls are opaque by default:** the compiler assumes nothing about a helper's result, so an index or a stored value that comes from one stays checked (`ok-opt` uses the range of an `Int` result, see [Faster C](GUIDE.md#faster-c-optional)), and a loop that calls a helper is vectorized only if the C compiler can inline the helper and its checks. Compile with `-O3` where a helper runs per element.
- **Bounded loops and `Int`-only `var`:** no `while`, `break`, or `continue`; mutable `var` supports `Int` only.
- **Small type and operator set:** no `Text`, buffer or nested record fields, record comparison or in-place field updates, slices, heap allocation, floats/decimals, unsigned integers, bitwise operators, or `Text` operations beyond `==` and `!=`.
- **Host-trusted borrowed arguments:** `Bytes`, `Samples`, and `File` cannot be returned, stored in locals, or created in OkLang; overlapping buffers are unsupported, and runtime checks trust the lengths and descriptors passed by C.
- **Runtime traps without rollback:** overflow, `/` or `%` by zero, out-of-bounds/out-of-range buffer ops, bad `read_at`/`write_at` ranges, non-positive `step`, and invalid `clamp` (`lo > hi`) trap at run time rather than compile time, and prior buffer or file writes remain visible.
- **Raw single-syscall file I/O:** `read_at`/`write_at` perform one positional syscall (retrying `EINTR` only) and return `-1` without `errno`; short transfers must be handled in OkLang.
- **Scalar representations:** `Int` is signed 64-bit (C callers must range-check larger/unsigned values); `Text` is NUL-terminated `const char *` whose return value may alias an input argument.
- **C11 output only:** no HTML, JS, CSS, or WebAssembly generation target; UI stays outside OkLang.
- **Toolchain & maturity:** only the first compile error is reported; tested on Linux x86_64 with POSIX 64-bit `off_t` (systems harness requires Linux 5.9+); OkPhotos uses v0.6, no other app does.

## More

- [GUIDE.md](GUIDE.md) — full v0.6 language guide, exit codes, and C embedding ABI
- [systems/v3.md](systems/v3.md) & [systems/v4.md](systems/v4.md) — frozen v3 and v4 syntax mini-guides
- [systems/TASKS.md](systems/TASKS.md) — exact contracts for `audio.ok`, `image.ok`, and `disk.ok`
- [systems/MEASURE.md](systems/MEASURE.md) — correctness and paired-timing harness
- [systems/AUTHORING.md](systems/AUTHORING.md) — v3 vs v4 code-size and feature-adoption summary
- [systems/RESULTS.md](systems/RESULTS.md) — systems correctness and performance results, with raw data in [systems/results/](systems/results/)
- [tests/records](tests/records) — tests of records and `ok header`, from OkPhotos `lang/toolchain/tests` with the paths adapted; they cover both `ok` and `ok-opt`; `ok-v6-to-v5.patch` turns `src/ok.c` back into the exact v0.5 source (sha256 `920ab9a2…`)
- [demo/README.md](demo/README.md) — standalone offline C11 embedding demo
- [bench/README.md](bench/README.md) & [bench/RESULTS.md](bench/RESULTS.md) — earlier v0.1 vs v0.2 scalar benchmark
