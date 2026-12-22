CC ?= cc
CFLAGS ?= -std=c11 -O2 -Wall -Wextra -Wpedantic

# Built beside the target and renamed, so a running ./ok is never half-written.
ok: src/ok.c
	$(CC) $(CFLAGS) -o $@.new src/ok.c
	mv -f $@.new $@

# The same compiler, but it emits faster C with the same results; see "Faster C" in GUIDE.md.
ok-opt: src/ok.c
	$(CC) $(CFLAGS) -DOKLANG_OPTIMIZE -o $@.new src/ok.c
	mv -f $@.new $@

test: ok
	sh tests/run.sh
	OK_MODE=-v1 sh tests/run.sh
	@if python3 -c 'import sys; sys.exit(sys.version_info < (3, 8))' 2> /dev/null; then \
		echo python3 tests/records/run.py; CC="$(CC)" python3 tests/records/run.py; \
	else echo "note: no python3; skipping tests/records/run.py"; fi

# Compares the C of every v0.5 program here, and of random ones, with that of the v0.5 compiler. Needs python3.
test-v5:
	mkdir -p build
	patch -s -o build/ok-v5.c src/ok.c tests/records/ok-v6-to-v5.patch
	python3 tests/records/run.py --old build/ok-v5.c

# More random programs than `make test` runs; another SEED gives other programs. Needs python3.
SEED ?= 1
fuzz: ok
	python3 tests/fuzz.py --programs 300 --cases 100 --seed $(SEED)

clean:
	rm -rf ok ok.new ok-opt ok-opt.new build

.PHONY: test test-v5 fuzz clean
