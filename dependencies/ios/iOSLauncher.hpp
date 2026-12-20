#ifndef IOS_LAUNCHER_H
#define IOS_LAUNCHER_H

// Shared between iOSHelpers.mm (launch + mod config) and GameLibrary.mm (the launcher library UI).

#include <string>
#include <vector>

struct IOSMod {
    std::string folder;
    std::string name;
    bool active     = false;
    bool txtScripts = false;
};

// Mods inside one game's mods folder, in the engine's order (modconfig.ini first, new folders after, off).
std::vector<IOSMod> iOS_ScanMods(const std::string &modsDir);
// Writes <modsDir>/modconfig.ini the way the engine reads it.
void iOS_SaveModConfig(const std::string &modsDir, const std::vector<IOSMod> &mods);
// Real name of `name` inside `dir` ignoring case, or "".
std::string iOS_FindNoCase(const std::string &dir, const std::string &name);
// The decompiled Scripts folder for text-script mods, relative to the game folder ("Scripts",
// "Data/Scripts", "RSDKv3-Script-Decompilation-main/Scripts"), or "" when there is none with Global/ inside.
std::string iOS_FindScriptsFolder(const std::string &root);
// One line from <modsDir>/modlog.txt about the last start ("2 of 3 mods on, 160 files replaced, ..."), or "".
std::string iOS_LastModRun(const std::string &modsDir);

struct IOSGameChoice {
    std::string root;  // game folder, no trailing slash
    std::string saves; // save folder, no trailing slash
    std::string name;  // display name
    bool legacyRoot = false;
};

// Shows the UIKit game library on top of SDL's launch screen and blocks (spinning the main run loop,
// the same way SDL's own message boxes do) until the player taps Play on a game.
bool iOS_RunGameLibrary(const std::string &docs, IOSGameChoice *choice);

#endif
