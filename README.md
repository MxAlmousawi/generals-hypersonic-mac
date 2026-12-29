<p align="center">
  <img src="assets/hypersonic-zh_icon.png" alt="Generals Hypersonic" width="128" height="128">
</p>

<h1 align="center">Generals Hypersonic for macOS (experimental)</h1>

This is the engine of **Generals Hypersonic**, a Command & Conquer: Generals - Zero Hour mod that adds Iran as a
fourth faction, built natively for **Apple Silicon Macs (M1 and later) on macOS 15 or newer**.

It is [GeneralsX](https://github.com/fbraz3/GeneralsX) by fbraz3 and contributors (tag `1.5.1`), itself based on
[TheSuperHackers GeneralsGameCode](https://github.com/TheSuperHackers/GeneralsGameCode), with the Hypersonic engine
changes merged in (branch `hypersonic-mac`). All platform work (SDL3, DXVK + MoltenVK, MiniAudio, 64-bit) is
GeneralsX's; thank you to them. Mod website: https://mxalmousawi.github.io/generals-hypersonic-site/

## Status

- **Experimental.** Skirmish and campaign. Small behaviour differences from the Windows version are possible;
  balance is decided on Windows.
- **No multiplayer with Windows or Android players** (different engine builds). No Generals Online (no server is set).
- Intel Macs are not supported.

## What you need

- Your own copy of **Zero Hour and Generals** game data (not included). Use the same folders as GeneralsX:
  `~/GeneralsX/GeneralsZH` and `~/GeneralsX/Generals` (see the
  [GeneralsX guide](https://github.com/fbraz3/GeneralsX/wiki)). If GeneralsX already runs on your Mac, you are set.
- The app is not signed by Apple: on the first start, allow it once in System Settings -> Privacy & Security ->
  "Open Anyway".

The mod keeps its own settings, saves and replays in `~/Library/Application Support/Generals Hypersonic/` and never
writes into the game folders.

## Linux (experimental)

The same engine runs natively on 64-bit Linux with a Vulkan driver. Open
`GeneralsHypersonic-linux-x86_64.AppImage`, or unpack the `.tar.gz` outside the game folder and run `./hypersonic.sh`.
It finds the game in Steam, `~/GeneralsX`, `~/Games` or `~/.wine`, and asks for the folder otherwise (see
`scripts/build/linux/how-to-install.txt`). Settings, saves and replays are in `~/.local/share/Generals Hypersonic/`.

To build it yourself, with `VCPKG_ROOT` set and the packages from the workflow installed:

```bash
cmake --preset linux64-deploy -DSAGE_UPDATE_CHECK=OFF
cmake --build build/linux64-deploy --target z_generals
HYPERSONIC_MOD_DIR=/path/to/folder/with/Hypersonic.big ./scripts/build/linux/bundle-hypersonic.sh
```

## Building

GitHub Actions (`.github/workflows/build-hypersonic.yml`): the Linux package
(`GeneralsHypersonic-linux-x86_64.AppImage` and `.tar.gz`) and the macOS app (`macos-arm64-GeneralsHypersonic.zip`). The mod archive (`Hypersonic.big`) is added by the mod's own build tool.

## License

GPL-3.0, as GeneralsX and the original source release (see `LICENSE.md`; EA's additional terms apply). The original
GeneralsX readme is kept in `README-GeneralsX.md`.
