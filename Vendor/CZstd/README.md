The decompression half of [zstd](https://github.com/facebook/zstd) 1.5.7, copied unmodified from
`lib/` in the release archive (SHA-256 `eb33e51f49a15e023950cd7825ca74a4a2b43db8354825ac24fc1b7ee09e6fa3`).
Codex compresses its older session files with zstd, and macOS has no decoder an app can call.
`module.modulemap` is ours.
