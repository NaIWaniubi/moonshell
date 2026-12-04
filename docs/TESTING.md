# Testing and compatibility methodology

Run `moon check --deny-warn`, `moon test -j 1`, native release build, `bash web/build.sh`, Node/replay contracts, `python -I scripts/crosscheck.py --count 1000` and `python -I scripts/fuzz.py --count 1000`.

The external oracle compares exit code, stdout and stderr against both bash and dash. Fuzzing checks for crashes and timeouts. Browser tests verify single-step replay, VFS diffs and budget-attack termination. The project does not claim full POSIX certification.
