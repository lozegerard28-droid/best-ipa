# Husk Translation Layer — vendored sources

- Origin: https://github.com/Leviidev/Husk (main @ 2026-12-19 archive, 26,619,277 B tarball).
- Directories: `translation-layer-next/` (126 files, the maintained TL) + `translation-layer/` (22 files; provides stb_vorbis.inc and earlier components).
- License: **GPL-2.0-or-later** (Husk's own TL code, no ATL/AOSP). NOTICE file + docs/00-architecture.md + docs/04-translation-layer.md copied from upstream.
- Integration plan: docs/RESEARCH-TRANSLATION-LAYER-M6.md + docs/PLAN-M6-TRANSLATION-LAYER.md (JIT one-shot arena constraint: sub-allocate from the single 256 MiB helper-granted region).
- These sources are NOT compiled into the IPA yet (wiring = next step); CI guard does not require them in the IPA.
