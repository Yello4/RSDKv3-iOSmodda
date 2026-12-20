# RSDKv3 for iOS (moddable)

An iPhone/iPad port of the RSDKv3 decompilation (Sonic CD) with the mod loader turned on, a game library launcher and an on-device mod manager.
GitHub Actions builds an **unsigned IPA** on every push to `main` (Actions tab, artifact `RSDKv3-iOS-unsigned-ipa`); tags named `ios-v*` publish a release.

* Install the IPA with SideStore, AltStore, Sideloadly or TrollStore.
* Open the app once, then use the Files app: **On My iPhone > RSDKv3 > Games**.
* Make one folder per game (e.g. `Games/Sonic CD/`) and copy that game's **Data.rsdk** (or a `Data` folder) into it. No game data is included. You can also tap **+** in the library to make the folder.
* A `Data.rsdk` at the top of the RSDKv3 folder (setups from v1.0) still works: it shows up as its own game and keeps its saves, settings and mods where they were.

### Game library
The library shows at every app start, before the engine boots. Each game is a card with a banner, icon, logo and name.

* Tap a card to play that game.
* Tap **•••** on a card to rename it, pick its icon / banner / logo from Photos or Files (or go back to the generated art), and turn its mods on or off.
* Everything is stored in the game's folder: `game.json` (name + settings such as last played), `icon.png`, `banner.png`, `logo.png`.
* **Delete Game** (v1.3.0): long-press a card (or **•••** > Delete Game) and confirm. It deletes the whole `Games/<Game Name>/` folder: Data.rsdk, saves, mods, settings and custom art. For the top-level v1.0 game the action is **Remove Game Data** instead: it deletes only that `Data.rsdk` (or `Data` folder) and keeps the top-level saves, settings.ini and mods.

### Per-game folders
```
Games/<Game Name>/
  Data.rsdk        (or Data/)
  mods/            this game's mods, one folder each with a mod.ini; modconfig.ini is written by the library
  saves/           this game's saves (SData.bin etc.)
  Scripts/         only for script mods: from RSDKv3-Script-Decompilation
  settings.ini, log.txt, game.json, icon.png, banner.png, logo.png
```
Games never share saves, settings or mods. Set `DevMenu=true` in a game's settings.ini for the dev menu. File names are matched case-insensitively, so mods made on Windows work.

### Mods
```
Games/Sonic CD/
  Data.rsdk
  Scripts/                         <- Scripts folder from RSDKv3-Script-Decompilation (Scripts/Global, Scripts/R1, ...)
  mods/
    modconfig.ini                  <- written by the library's Mods switches
    modlog.txt                     <- written by the engine at every start (what loaded)
    MegAmisAdditions/
      mod.ini
      Data/Scripts/... Data/Sprites/... Data/Game/game.xml
```
1. Unzip each mod so `mods/<ModFolder>/mod.ini` exists (a mod unzipped one folder too deep is moved up automatically).
2. Library > **•••** > **Mods**: switch it on (new mods start off).
3. Mods with `TxtScripts=true` (almost every Sonic CD script mod) load *all* scripts as text, but ship only the ones they change. Copy the `Scripts` folder of [RSDKv3-Script-Decompilation](https://github.com/RSDKModding/RSDKv3-Script-Decompilation) into the game's folder next to `Data.rsdk` (`Data/Scripts/` or an unzipped `RSDKv3-Script-Decompilation-main/Scripts/` are found too). No settings.ini change is needed.
4. After playing, `mods/modlog.txt` lists each mod (ON/off, files it replaces), where the scripts were found, and every file loaded from a mod (`mod`), from the decompiled scripts (`script`) or not found (`MISSING`). The Mods screen shows a summary of the last start.

v1.3.0 fixed mods never loading on iOS: the mod loader built its file table by searching the full path for the first `Data/`, and every iOS app path contains `/Containers/Data/Application/`, so no mod file was ever matched. It also fixed a path buffer overflow in the ini reader with long iOS paths.

### Launcher music
The library can loop your own background music; **no music is included** (use a track you own).

* Tap the **♪** button (top left of the library): **Choose Music** (pick a file from Files; it's copied into `Launcher/`), **Music** on/off, **Volume**, **Remove Music**.
* Or put one audio file in **On My iPhone > RSDKv3 > Launcher** yourself (the folder is made on first run): `.ogg`, `.mp3`, `.m4a` or `.wav`, e.g. `Main Menu.ogg`. A file named `music.ogg` / `music.mp3` / `music.m4a` wins if there are several; otherwise the first one alphabetically plays.
* Ogg Vorbis is stream-decoded with the engine's own libvorbis (AVAudioPlayer can't play Ogg); other formats are streamed with AVAudioFile. Long tracks (15 min / 30 MB) are read a few buffers at a time, never fully decoded in memory. Ogg files with `LOOPSTART` / `LOOPLENGTH` tags loop between those points.
* The music plays only in the library: it is stopped and released before the engine starts (the engine uses SDL audio). The silent switch mutes it.

### Switching games
The engine runs one data pack per process, so there is no in-game "switch game" button. To go back to the library, close the app from the app switcher (swipe it up) and open it again.

iOS port files: `platforms/iOS.cmake`, `dependencies/ios/iOSHelpers.mm` (launch flow, per-game paths, mod config), `dependencies/ios/GameLibrary.mm` (library UI), `dependencies/ios/LauncherMusic.mm` (launcher music), `.github/workflows/build-ios.yml`.

---

![](header.png?raw=true)

A complete decompilation of Retro Engine v3.

# **SUPPORT THE OFFICIAL RELEASE OF SONIC CD**
+ Without assets from the official release, this decompilation will not run.

+ You can get an official release of Sonic CD from:
  * Windows
    * Via Steam, whether it's the original release or from [Sonic Origins](https://store.steampowered.com/app/1794960)
    * Via the Epic Games Store, from [Sonic Origins](https://store.epicgames.com/en-US/p/sonic-origins)
  * Nintendo Switch, from [Sonic Origins on the eShop](https://www.nintendo.com/games/detail/sonic-origins-switch/)
  * iOS, Via the App Store
  * Android, Via Google Play or Amazon
    * Note that the mobile releases have been delisted. However, if you have downloaded one of these releases in the past, you can redownload it at any time in your device or store account's purchase history.

Even if your platform isn't supported by the official releases, you **must** buy or officially download it for the assets (you don't need to run the official release, you just need the game assets). See [here](https://rsdkmodding.com/Guides/Games/SonicCD/Datapack/) for a guide on how to find the required assets from your legally obtained copy of the game. Note that only FMV files from the original Steam release of the game are supported; mobile and Origins video files do not work.

# Advantages over the PC version of Sonic CD
* Sharp, pixel-perfect display.
* Controls are completely remappable via the settings.ini file.
* The window allows windows shortcuts to be used.
* Complete support for using mobile/updated scripts, allowing for features the official PC version never got to be played on PC.
* Native Windows x64 version, as well as an x86 version.

# Advantages over the Mobile versions of Sonic CD
* The rendering backend is based off the PC version by default, so palettes are fully supported (Tidal Tempest water in particular).

# Additional Tweaks
* Added a built in mod loader and API, allowing to easily create and play mods with features such as save file redirection and XML GameConfig data.
* There is now a settings.ini file that the game uses to load all settings, similar to Sonic Mania.
* The dev menu can now be accessed from anywhere by pressing the `ESC` key if enabled in the config.
* The `F12` pause, `F11` step over & fast forward debug features from Sonic Mania have all been ported and are enabled if `devMenu` is enabled in the config.
* A number of additional dev menu debug features have been added:
  * `F1` will load the first scene in the Presentation stage list (usually the title screen).
  * `F2` and `F3` will load the previous and next scene in the current stage list.
  * `F5` will reload the current scene, as well as all assets and scripts.
  * `F8` and `F9` will visualize touch screen and object hitboxes.
  * `F10` will activate a palette overlay that shows the game's 8 internal palettes in real time.
* If `useSteamDir` is set in the config (Windows only), the game will try to load savedata from Steam's `userdata` directory (where the original Steam version saves to).
* Added the idle screen dimming feature from Sonic Mania Plus, as well as allowing the user to disable it or set how long it takes for the screen to dim.

# How to Build

This project uses [CMake](https://cmake.org/), a versatile building system that supports many different compilers and platforms. You can download CMake [here](https://cmake.org/download/). **(Make sure to enable the feature to add CMake to the system PATH during the installation!)**

## Get the source code

**DO NOT** download the source code ZIP archive from GitHub, as they do not include the submodules required to build the decompilation.

Instead, you will need to clone the repository using Git, which you can get [here](https://git-scm.com/downloads).

Clone the repo **recursively**, using:
`git clone --recursive https://github.com/RSDKModding/RSDKv3-Decompilation`

If you've already cloned the repo, run this command inside of the repository:
```git submodule update --init --recursive```

## Getting dependencies

### Windows
To handle dependencies, you'll need to install [Visual Studio Community](https://visualstudio.microsoft.com/downloads/) (make sure to install the `Desktop development with C++` package during the installation) and [vcpkg](https://learn.microsoft.com/en-us/vcpkg/get_started/get-started?pivots=shell-cmd#1---set-up-vcpkg) (You only need to follow `1 - Set up vcpkg`).

After installing those, run the following in Command Prompt (make sure to replace `[vcpkg root]` with the path to the vcpkg installation!):
- `[vcpkg root]\vcpkg.exe install glew sdl2 libogg libtheora libvorbis --triplet=x64-windows-static` (If you're compiling a 32-bit build, replace `x64-windows-static` with `x86-windows-static`.)

Finally, follow the [compilation steps below](#compiling) using `-DCMAKE_TOOLCHAIN_FILE=[vcpkg root]/scripts/buildsystems/vcpkg.cmake -DVCPKG_TARGET_TRIPLET=x64-windows-static -DCMAKE_PREFIX_PATH=[vcpkg root]/installed/x64-windows-static/` as arguments for `cmake -B build`.
  - Make sure to replace each instance of `[vcpkg root]` with the path to the vcpkg installation!
  - If you're compiling a 32-bit build, replace each instance of `x64-windows-static` with `x86-windows-static`.

### Linux
Install the following dependencies: then follow the [compilation steps below](#compiling):
- **pacman (Arch):** `sudo pacman -S base-devel cmake glew sdl2 libogg libtheora libvorbis`
- **apt (Debian/Ubuntu):** `sudo apt install build-essential cmake libglew-dev libglfw3-dev libsdl2-dev libogg-dev libtheora-dev libvorbis-dev`
- **rpm (Fedora):** `sudo dnf install make gcc cmake glew-devel glfw-devel SDL2-devel libogg-devel libtheora-devel libvorbis-devel zlib-devel`
- **apk (Alpine/PostmarketOS)** `sudo apk add build-base cmake glew-dev glfw-dev sdl2-dev libogg-dev libtheora-dev libvorbis-dev`
- Your favorite package manager here, [make a pull request](https://github.com/RSDKModding/RSDKv3-Decompilation/fork)

### Mac
Follow the build instructions [here.](./dependencies/mac/README.md)

### Android
Follow the android build instructions [here.](./dependencies/android/README.md)

## Compiling

Compiling is as simple as typing the following in the root repository directory:
```
cmake -B build
cmake --build build --config release
```

The resulting build will be located somewhere in `build/` depending on your system.

The following cmake arguments are available when compiling:
- Use these by adding `-D[flag-name]=[value]` to the end of the `cmake -B build` command. For example, to build with `RETRO_DISABLE_PLUS` set to on, add `-DRETRO_DISABLE_PLUS=on` to the command.

### RSDKv3 flags
- `RETRO_DISABLE_PLUS`: Whether or not to disable the Plus DLC. Takes a boolean (on/off): build with `on` when compiling for distribution. Defaults to `off`.
- `RETRO_FORCE_CASE_INSENSITIVE`: Forces case insensivity when loading files. Takes a boolean, defaults to `off`.
- `RETRO_MOD_LOADER`: Enables or disables the mod loader. Takes a boolean, defaults to `on`.
- `RETRO_USE_HW_RENDER`: Enables the Hardware Renderer as an option. Takes a boolean, defaults to `on`.
- `RETRO_ORIGINAL_CODE`: Removes any custom code. *A playable game will not be built with this enabled.* Takes a boolean, defaults to `off`.
- `RETRO_SDL_VERSION`: *Only change this if you know what you're doing.* Switches between using SDL1 or SDL2. Takes an integer of either `1` or `2`, defaults to `2`.

## Unofficial Branches
Follow the installation instructions in the readme of each branch.
* For the **Nintendo Switch**, go to [heyjoeway's fork](https://github.com/heyjoeway/Sonic-CD-11-Decompilation).
* For the **Nintendo 3DS**, go to [SaturnSH2x2's fork](https://github.com/SaturnSH2x2/Sonic-CD-11-3DS).
  * A New Nintendo 3DS is required for the game to run smoothly.
  
Because these branches are unofficial, we can't provide support for them and they may not be up-to-date.

## Other Platforms
Currently the only supported platforms are the ones listed above, however the backend uses libogg, libvorbis, libtheora & SDL2 to power it (as well as tinyxml2 for the mod API), so the codebase is very multiplatform.
If you're able to, you can clone this repo and port it to a platform not on the list.

# FAQ
You can find the FAQ [here](./FAQ.md).

# Special Thanks
* [Xeeynamo](https://github.com/Xeeynamo): for creating the RSDK Animation editor & an early version of the script unpacker, both of which got me into RSDK modding.
* [Sappharad](https://github.com/Sappharad): for making a decompilation of the Windows Phone 7 version of Sonic CD (found [here](https://github.com/Sappharad/rvm_soniccd)) which gave me the idea & motivation to decompile the PC/iOS/Android versions.
* [SuperSonic16](https://github.com/TheSuperSonic16): for creating & adding some stuff to the Sonic CD mod loader that I asked for.
* [biscuitball425](https://github.com/biscuitball425): for creating the header logo along with similar assets.
* Everyone in the [Retro Engine Modding Server](https://dc.railgun.works/retroengine) for being supportive of me and for giving me a place to show off these things that I've found.

# Contact:
Join the [Retro Engine Modding Discord Server](https://dc.railgun.works/retroengine) for any extra questions you may need to know about the decompilation or modding it.
