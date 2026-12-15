Review-round patch notes for ps3recomp-lbp-paths.patch / littlebigrecomp-win-paths.patch
=========================================================================================

UNVERIFIED MANUAL GOLDEN RE-RECORD (needs confirmation by someone owning YDKJ)
------------------------------------------------------------------------------
tools/regress/youdontknowjack.txt key 95 was manually changed:

  - 95	hle:unresolved:0x9638F766
  + 95	hle:cellHttpInitCookie

because cellHttpInitCookie (0x9638F766) now has a registered handler. The
regression gate could not be run here (the game trees /ps3games/* are absent on
this machine; all ports SKIP). This is an UNVERIFIED hand edit of a recorded
golden, not a real re-record. Someone who owns YDKJ must confirm it by running:

  python tools/regress.py check youdontknowjack

with the patched toolkit and the game tree present. docs/MODULE_STATUS.md,
docs/REGRESSION_GATE.md and CHANGELOG.md carry the same warning.

Other review-round notes
------------------------
- edat.c decrypted-cache temp files now use pid + thread id + atomic sequence,
  reserved with O_EXCL/CREATE_NEW (Windows InterlockedIncrement +
  GetCurrentThreadId + GetCurrentProcessId; POSIX __atomic + pthread_self +
  getpid). Multi-threaded test: 4 threads resolve the same SDAT concurrently.
- SDAT cache caveats documented in code: when PS3_VFS_ROOT is unset the cache
  falls back to the relative ./cache/sdat (process CWD); the cache key uses
  mtime in whole seconds + size + source-path hash, so a same-second same-size
  rewrite could reuse the old cache.
- YDKJ_NETOFFLINE now also applies post-lookup to registered
  cellHttpInitCookie (0x9638F766); inert when the knob is unset. Test:
  tests/test_ydkj_netoffline.cpp + tools/test_ydkj_netoffline.py.
- cellHttp: null userAgent returns CELL_HTTP_ERROR_NO_BUFFER; InitCookie
  documents its stateless/idempotent deviation (no ALREADY_INITIALIZED state).
- Static BSS growth from PS3_HOST_PATH_MAX buffers: ~2.2 MB (~2.1 MiB), almost
  all in sys_fs fd/dir path arrays and ppu_fs/cellFs directory path tables.
- tools/test_game_long_paths.py now builds an exact 215-char VFS root
  (previously the report said 246; the test now asserts 215).
