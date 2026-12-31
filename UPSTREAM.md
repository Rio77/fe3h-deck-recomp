# Source provenance

Public reference: FE3H Recomp `v0.2.3`, commit `4e21e7bff4a2df979e57ca82639c72931c726423`, from https://git.onerag90.de/recomps/fe3h-recomp. The selected later changes were reviewed against revision `9f850992e7`. The project originated in Peiikai's LASRecomp; upstream copyright and license notices are retained.

This source export is selective. It is not an unmodified checkout of the upstream main branch. It retains the native fork's opt4 behavior and adds the accepted opt5 changes. No history of private development files is included.

Selected groups:

- CPU limiter and cache prewarm profile; limiter call site validated against the original FE3H 1.2.0 modules.
- GPU sequence waits; texture reference cleanup and its follow-up correction; normalized pipeline keys; atomic periodic Vulkan cache saves.
- Robust configuration and logging, audio-period pacing, movie resource cleanup, brief controller presses and active-controller selection. Existing menu combination and restart controls remain.
- Confirmed-save protection and UI-thread notices; layered data mods, index merging, DLC support and regional English settings.
- Native resource ownership: compilation queues, pipeline/program lifetimes, movie buffers, reverb buffers, thread signal stacks, shader compiler contexts, kernel/IPC objects and shared AM storage.
- Linux distribution, maintainer-supplied icon, local importer verification and recoverable installation.

Excluded: upstream memory-block replacement, experimental Linux page tracking, giant compute shaders, FSR/temporal upscalers, portrait smoothing, vibration, amiibo and an official automatic updater. The extra fragment-compiler lighting optimization, packed-half experiment and descriptor-reuse experiment were discarded after measurements. Existing structured lighting remains enabled in the Deck profile and is not counted as a new opt5 gain.

The checked-in generator and its interface headers produce game libraries locally. They do not contain the recompiled game. Build identifiers and file sizes used by the importer are format/version metadata, not game content.

Development branch based on Linux 1.0.3 (9e92ca4)
-------------------------------------------------
Selected changes from https://git.onerag90.de/recomps/fe3h-recomp through
v0.4.0 (903d1ddf738c2f373f2e29266db7edc1ee98349e), under the upstream
license. The changes are local backports rather than a full merge.

* 865a4d8 (#79) and 7056ceb (#78): descriptor counts, profiler bounds,
  Vulkan debug flags and per-stage scale constants. The Deck shader defaults,
  async submission, image calibration and frame limiter remain fork-specific.
* 82945b6 (#90): in-memory filter metadata and layout test. Linux restricts
  fallback to the known id after DLC lookup and frees layouts on reboot.
  This enables initialization, not word filtering.
* 9763bca (#92): offline applet handling and stock message substitution.
* 96e27f9 (#93): one handle for stub events using Linux per-boot allocation.
  Retain both handles for live events and persistent Amiibo events.
* Rio77/fe3h-deck-recomp issue #5: check the existing same-list cache key
  before hashing. Define FE3H_PROFILE_GCOPY at compile time and run with
  LARECOMP_VK_PROF=1 for diagnostic counters. Bytes count the reused payload
  once even though the old path traversed it twice. Normal builds omit them.
