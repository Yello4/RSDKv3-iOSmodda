// iOS launch flow for the moddable RSDKv3 iOS port.
//
// - Shows the game library (GameLibrary.mm). Every game is a folder: Documents/Games/<Game Name>/ with its own
//   Data.rsdk (or Data folder), settings.ini, log.txt, mods/ and saves/. A Data.rsdk kept at the top of
//   Documents (older setups) shows up as a game too and keeps using Documents, Documents/mods and its old saves.
// - The app chdir()s into the chosen game's folder, so every relative path the engine uses lands in it.
//   Saves go to getGameSavePath() (Userdata.cpp), mods to <game>/mods (modsPath, set in InitUserdata).
// - Makes sure the chosen game's data pack is named Data.rsdk, rotates log.txt (previous run -> log-previous.txt)
// - Mods are turned on and off per game in the library (writes <game>/mods/modconfig.ini)
//
// No game data is bundled with the app.

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#include "SDL.h"

#include <sys/utsname.h>
#include <unistd.h>
#include <string>
#include <vector>
#include <algorithm>
#include <cstdio>
#include <cstdarg>
#include <cstring>

#include "cocoaHelpers.hpp"
#include "iOSLauncher.hpp"

#ifndef RSDK_IOS_PORT_VERSION
#define RSDK_IOS_PORT_VERSION "dev"
#endif

static std::string g_docs;  // Documents
static std::string g_root;  // chosen game's folder
static std::string g_saves; // chosen game's save folder

const char *getDocumentsPath(void)
{
    static char pathStorage[1024] = { 0 };

    if (!pathStorage[0]) {
        @autoreleasepool {
            NSArray *urls = [[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask];
            if (urls.count)
                strncpy(pathStorage, [urls[0] fileSystemRepresentation], sizeof(pathStorage) - 1);
        }
    }

    return pathStorage;
}

const char *getGameRootPath(void) { return g_root.empty() ? getDocumentsPath() : g_root.c_str(); }

const char *getGameSavePath(void) { return g_saves.empty() ? getGameRootPath() : g_saves.c_str(); }

// ---------------------------------------------------------------------------------------------
// small helpers
// ---------------------------------------------------------------------------------------------

static std::string Lower(std::string s)
{
    std::transform(s.begin(), s.end(), s.begin(), [](unsigned char c) { return (char)std::tolower(c); });
    return s;
}

static std::string Trim(std::string s)
{
    size_t a = s.find_first_not_of(" \t\r\n");
    if (a == std::string::npos)
        return "";
    size_t b = s.find_last_not_of(" \t\r\n");
    return s.substr(a, b - a + 1);
}

static bool EndsWithNoCase(const std::string &s, const std::string &suffix)
{
    if (suffix.size() > s.size())
        return false;
    return Lower(s.substr(s.size() - suffix.size())) == Lower(suffix);
}

static std::string DocPath(const std::string &name) { return g_docs + "/" + name; }
static std::string GamePath(const std::string &name) { return std::string(getGameRootPath()) + "/" + name; }

static bool FileExists(const std::string &path)
{
    FILE *f = fopen(path.c_str(), "rb");
    if (f) {
        fclose(f);
        return true;
    }
    return false;
}

static bool IsDir(const std::string &path)
{
    BOOL dir = NO;
    @autoreleasepool {
        if (![[NSFileManager defaultManager] fileExistsAtPath:[NSString stringWithUTF8String:path.c_str()] isDirectory:&dir])
            return false;
    }
    return dir == YES;
}

static long long FileSize(const std::string &path)
{
    FILE *f = fopen(path.c_str(), "rb");
    if (!f)
        return -1;
    fseek(f, 0, SEEK_END);
    long long size = ftell(f);
    fclose(f);
    return size;
}

static void LogLine(const char *fmt, ...)
{
    std::string path = GamePath("log.txt");
    FILE *f          = fopen(path.c_str(), "a");
    if (!f)
        return;
    va_list args;
    va_start(args, fmt);
    vfprintf(f, fmt, args);
    va_end(args);
    fputc('\n', f);
    fclose(f);
}

static std::vector<std::string> ListDir(const std::string &dirPath)
{
    std::vector<std::string> names;
    @autoreleasepool {
        NSString *dir  = [NSString stringWithUTF8String:dirPath.c_str()];
        NSArray *items = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil];
        for (NSString *item in items) names.push_back([item UTF8String]);
    }
    std::sort(names.begin(), names.end(), [](const std::string &a, const std::string &b) { return Lower(a) < Lower(b); });
    return names;
}

static void MakeDir(const std::string &path)
{
    @autoreleasepool {
        [[NSFileManager defaultManager] createDirectoryAtPath:[NSString stringWithUTF8String:path.c_str()]
                                  withIntermediateDirectories:YES
                                                   attributes:nil
                                                        error:nil];
    }
}

std::string iOS_FindNoCase(const std::string &dir, const std::string &name)
{
    for (const std::string &entry : ListDir(dir))
        if (Lower(entry) == Lower(name))
            return entry;
    return "";
}

// ---------------------------------------------------------------------------------------------
// mods (per game: <game folder>/mods)
// ---------------------------------------------------------------------------------------------

// Reads "key=value" pairs from a simple ini; section "" means top level (before any [section])
static std::vector<std::pair<std::string, std::string>> ReadIniSection(const std::string &path, const std::string &section)
{
    std::vector<std::pair<std::string, std::string>> out;
    FILE *f = fopen(path.c_str(), "r");
    if (!f)
        return out;
    std::string current;
    char buf[0x400];
    while (fgets(buf, sizeof(buf), f)) {
        std::string line = Trim(buf);
        if (line.empty() || line[0] == ';' || line[0] == '#')
            continue;
        if (line[0] == '[') {
            size_t end = line.find(']');
            current    = Lower(Trim(line.substr(1, end == std::string::npos ? std::string::npos : end - 1)));
            continue;
        }
        if (current != Lower(section))
            continue;
        size_t eq = line.find('=');
        if (eq == std::string::npos)
            continue;
        out.push_back({ Trim(line.substr(0, eq)), Trim(line.substr(eq + 1)) });
    }
    fclose(f);
    return out;
}

static bool IniTrue(const std::string &v)
{
    std::string l = Lower(v);
    return l == "true" || l == "1" || l == "y" || l == "yes";
}

static bool LoadModInfo(const std::string &modsDir, const std::string &folder, bool active, IOSMod *mod)
{
    std::string dir = modsDir + "/" + folder;
    if (!IsDir(dir))
        return false;
    std::string ini = iOS_FindNoCase(dir, "mod.ini");
    if (ini.empty())
        return false;

    mod->folder = folder;
    mod->name   = folder;
    mod->active = active;
    for (auto &kv : ReadIniSection(dir + "/" + ini, "")) {
        std::string key = Lower(kv.first);
        if (key == "name" && !kv.second.empty())
            mod->name = kv.second;
        else if (key == "txtscripts")
            mod->txtScripts = IniTrue(kv.second);
    }
    return true;
}

static bool IsJunkName(const std::string &n) { return n.empty() || n[0] == '.' || n == "__MACOSX"; }

static bool OnlyJunkLeft(const std::string &dir)
{
    for (const std::string &left : ListDir(dir))
        if (!IsJunkName(left))
            return false;
    return true;
}

static void RemoveTree(const std::string &path)
{
    @autoreleasepool {
        [[NSFileManager defaultManager] removeItemAtPath:[NSString stringWithUTF8String:path.c_str()] error:nil];
    }
}

// Unzipping in the Files app often leaves a mod one folder too deep: mods/megamisadditions_65bc4/MegAmisAdditions/mod.ini.
// The engine only looks at mods/<folder>/mod.ini, so move such mods up one level (also handles packs of several mods).
static void FixNestedMods(const std::string &modsDir)
{
    for (const std::string &entry : ListDir(modsDir)) {
        if (IsJunkName(entry))
            continue;
        std::string dir = modsDir + "/" + entry;
        if (!IsDir(dir) || !iOS_FindNoCase(dir, "mod.ini").empty())
            continue;

        std::vector<std::string> inner;
        for (const std::string &sub : ListDir(dir))
            if (!IsJunkName(sub) && IsDir(dir + "/" + sub) && !iOS_FindNoCase(dir + "/" + sub, "mod.ini").empty())
                inner.push_back(sub);
        if (inner.empty())
            continue;

        // mods/X/X/mod.ini: move the wrapper out of the way first
        std::string from = dir;
        bool sameName    = false;
        for (auto &sub : inner)
            if (Lower(sub) == Lower(entry))
                sameName = true;
        if (sameName) {
            from = modsDir + "/.unpacking-" + entry;
            if (rename(dir.c_str(), from.c_str()) != 0)
                continue;
        }
        for (auto &sub : inner) {
            std::string target = modsDir + "/" + sub;
            if (!iOS_FindNoCase(modsDir, sub).empty()) {
                NSLog(@"[RSDKv3] mods/%s/%s: mods/%s already exists, left in place", entry.c_str(), sub.c_str(), sub.c_str());
                continue;
            }
            if (rename((from + "/" + sub).c_str(), target.c_str()) == 0)
                NSLog(@"[RSDKv3] moved nested mod mods/%s/%s up to mods/%s", entry.c_str(), sub.c_str(), sub.c_str());
        }
        if (OnlyJunkLeft(from))
            RemoveTree(from);
        else if (sameName)
            rename(from.c_str(), dir.c_str());
    }
}

std::string iOS_FindScriptsFolder(const std::string &root)
{
    // a usable decompiled Scripts folder has Global/ in it (the game's own Data/Scripts holds only ByteCode/)
    auto usable = [](const std::string &dir) { return IsDir(dir) && !iOS_FindNoCase(dir, "Global").empty(); };

    std::string top = iOS_FindNoCase(root, "Scripts");
    if (!top.empty() && usable(root + "/" + top))
        return top;
    for (const std::string &entry : ListDir(root)) {
        std::string l = Lower(entry);
        if (IsJunkName(entry) || l == "mods" || l == "saves" || !IsDir(root + "/" + entry))
            continue;
        std::string sub = iOS_FindNoCase(root + "/" + entry, "Scripts");
        if (!sub.empty() && usable(root + "/" + entry + "/" + sub))
            return entry + "/" + sub;
    }
    return "";
}

std::string iOS_LastModRun(const std::string &modsDir)
{
    std::string name = iOS_FindNoCase(modsDir, "modlog.txt");
    if (name.empty())
        return "";
    FILE *f = fopen((modsDir + "/" + name).c_str(), "r");
    if (!f)
        return "";
    std::string summary;
    int modFiles = 0, scripts = 0, missing = 0;
    char buf[0x400];
    while (fgets(buf, sizeof(buf), f)) {
        std::string line = buf;
        if (line.rfind("SUMMARY: ", 0) == 0)
            summary = Trim(line.substr(9));
        else if (line.rfind("mod ", 0) == 0)
            ++modFiles;
        else if (line.rfind("script ", 0) == 0)
            ++scripts;
        else if (line.rfind("MISSING ", 0) == 0)
            ++missing;
    }
    fclose(f);
    if (summary.empty())
        return "";
    char tail[0x100];
    snprintf(tail, sizeof(tail), "; used %d mod files and %d loose scripts", modFiles, scripts);
    std::string out = summary + tail;
    if (missing) {
        snprintf(tail, sizeof(tail), "; %d files MISSING", missing);
        out += tail;
    }
    return out;
}

std::vector<IOSMod> iOS_ScanMods(const std::string &modsDir)
{
    std::vector<IOSMod> mods;
    if (!IsDir(modsDir))
        return mods;

    FixNestedMods(modsDir);

    std::string cfgName = iOS_FindNoCase(modsDir, "modconfig.ini");
    if (!cfgName.empty()) {
        for (auto &kv : ReadIniSection(modsDir + "/" + cfgName, "mods")) {
            IOSMod mod;
            if (LoadModInfo(modsDir, kv.first, IniTrue(kv.second), &mod))
                mods.push_back(mod);
        }
    }

    for (const std::string &entry : ListDir(modsDir)) {
        bool known = false;
        for (auto &m : mods)
            if (m.folder == entry)
                known = true;
        if (known || IsJunkName(entry))
            continue;
        IOSMod mod;
        if (LoadModInfo(modsDir, entry, false, &mod))
            mods.push_back(mod);
    }
    return mods;
}

void iOS_SaveModConfig(const std::string &modsDir, const std::vector<IOSMod> &mods)
{
    MakeDir(modsDir);
    std::string cfgName = iOS_FindNoCase(modsDir, "modconfig.ini");
    if (!cfgName.empty() && cfgName != "modconfig.ini")
        remove((modsDir + "/" + cfgName).c_str());

    FILE *f = fopen((modsDir + "/modconfig.ini").c_str(), "w");
    if (!f) {
        LogLine("[iOS] could not write %s/modconfig.ini", modsDir.c_str());
        return;
    }
    fprintf(f, "[mods]\n");
    for (auto &m : mods) fprintf(f, "%s=%s\n", m.folder.c_str(), m.active ? "true" : "false");
    fclose(f);
}

// ---------------------------------------------------------------------------------------------

static void WriteHelpFile()
{
    FILE *f = fopen(DocPath("HOW TO USE.txt").c_str(), "w");
    if (!f)
        return;
    fprintf(f, "RSDKv3 for iOS (moddable) - Files app > On My iPhone > RSDKv3\n\n");
    fprintf(f, "GAME LIBRARY\n");
    fprintf(f, "  Every game gets its own folder inside 'Games', e.g. Games/Sonic CD/Data.rsdk\n");
    fprintf(f, "  A loose 'Data' folder works instead of Data.rsdk too. No game data comes with the app:\n");
    fprintf(f, "  copy Data.rsdk from your own copy (Steam, Sonic Origins, the old mobile app, or a fan game).\n");
    fprintf(f, "  You can also tap + in the library to make the folder, then copy the data into it.\n");
    fprintf(f, "  A Data.rsdk at the top of this folder (older setups) shows up as a game too.\n\n");
    fprintf(f, "EACH GAME FOLDER\n");
    fprintf(f, "  Data.rsdk      the game data (or a Data folder)\n");
    fprintf(f, "  mods/          that game's mods, one folder each (see MODS below)\n");
    fprintf(f, "  saves/         that game's saves (the top-level game keeps its saves next to its Data.rsdk)\n");
    fprintf(f, "  Scripts/       decompiled scripts, only for script mods (see MODS below)\n");
    fprintf(f, "  settings.ini, log.txt\n");
    fprintf(f, "  game.json, icon.png, banner.png, logo.png   library name and art (change them in the app with the ... button)\n\n");
    fprintf(f, "MODS (Sonic CD decomp mods, e.g. from GameBanana)\n");
    fprintf(f, "  1. Unzip the mod. Put its folder in Games/<game>/mods so mod.ini sits directly inside it:\n");
    fprintf(f, "       Games/Sonic CD/mods/MegAmisAdditions/mod.ini\n");
    fprintf(f, "       Games/Sonic CD/mods/MegAmisAdditions/Data/Scripts/...   Data/Sprites/...   (Data/ = files it replaces)\n");
    fprintf(f, "     A mod unzipped one folder too deep (mods/megamisadditions_65bc4/MegAmisAdditions/mod.ini)\n");
    fprintf(f, "     is moved up automatically the next time the library opens.\n");
    fprintf(f, "  2. In the library tap ... on the game > Mods and switch the mod on. New mods start switched OFF.\n");
    fprintf(f, "     The switches are saved in mods/modconfig.ini; mods higher in the list win when two replace the same file.\n");
    fprintf(f, "  3. Mods with TxtScripts=true in mod.ini (most Sonic CD mods, incl. MegAmi's Additions, Time Trax Title\n");
    fprintf(f, "     Screen, Sonic CD Harmony) run the game from text scripts instead of the game's own bytecode. The mod only\n");
    fprintf(f, "     ships the scripts it changes, so ALL the other scripts must come from the decompiled scripts:\n");
    fprintf(f, "       - download github.com/RSDKModding/RSDKv3-Script-Decompilation (Code > Download ZIP)\n");
    fprintf(f, "       - copy its Scripts folder into the game's folder, next to Data.rsdk:\n");
    fprintf(f, "           Games/Sonic CD/Scripts/Global/StageSetup.txt  (Scripts/Global, Scripts/Players, Scripts/R1 ...)\n");
    fprintf(f, "         (Games/Sonic CD/Data/Scripts/... or the unzipped RSDKv3-Script-Decompilation-main/Scripts work too)\n");
    fprintf(f, "     Do not put the decompiled Scripts inside a mod's folder. No extra setting is needed: TxtScripts in\n");
    fprintf(f, "     the mod's mod.ini turns text scripts on by itself while the mod is on.\n");
    fprintf(f, "  4. Play. Then open Games/<game>/mods/modlog.txt: it lists every mod (ON/off), how many files each\n");
    fprintf(f, "     replaces, where the scripts were found, and every file that was loaded from a mod ('mod'),\n");
    fprintf(f, "     from the decompiled scripts ('script') or could not be found ('MISSING'). The Mods screen shows a\n");
    fprintf(f, "     one-line summary of the last start.\n\n");
    fprintf(f, "DELETING A GAME\n");
    fprintf(f, "  Long-press a game in the library (or open ... > Delete Game) and confirm. This deletes the whole\n");
    fprintf(f, "  Games/<game> folder: its Data.rsdk, saves, mods, settings and custom art. It can't be undone.\n");
    fprintf(f, "  For a Data.rsdk kept at the top of this folder (older setups) the button is 'Remove Game Data': it\n");
    fprintf(f, "  deletes only that Data.rsdk; the saves, settings.ini and mods at the top level are kept.\n\n");
    fprintf(f, "LAUNCHER MUSIC\n");
    fprintf(f, "  The library can loop your own background music. Tap the music button (top left) in the library:\n");
    fprintf(f, "  Choose Music (pick a file from Files), Music on/off, Volume, Remove Music.\n");
    fprintf(f, "  Or put one audio file in the 'Launcher' folder here (.ogg, .mp3, .m4a or .wav, e.g. 'Main Menu.ogg').\n");
    fprintf(f, "  A file named music.ogg / music.mp3 / music.m4a wins if there are several. No music comes with the app.\n");
    fprintf(f, "  It stops as soon as a game starts. The silent switch mutes it.\n\n");
    fprintf(f, "SWITCHING GAMES\n");
    fprintf(f, "  The library shows every time the app starts. To switch games, close the app from the app switcher\n");
    fprintf(f, "  (swipe it up) and open it again. Games never share saves, settings or mods.\n\n");
    fprintf(f, "Send log.txt from the game's folder if something goes wrong.\n");
    fclose(f);
}

static void RotateLog()
{
    std::string log  = GamePath("log.txt");
    std::string prev = GamePath("log-previous.txt");
    if (FileExists(log)) {
        remove(prev.c_str());
        rename(log.c_str(), prev.c_str());
    }
}

// Makes the chosen game's data pack Data.rsdk (fixes case, renames a lone .rsdk). A Data folder works as is.
static void FixDataFile()
{
    std::string root = getGameRootPath();
    std::string real = iOS_FindNoCase(root, "Data.rsdk");
    if (!real.empty()) {
        if (real != "Data.rsdk") {
            rename(GamePath(real).c_str(), GamePath("Data.rsdk").c_str());
            LogLine("[iOS] renamed %s to Data.rsdk", real.c_str());
        }
        LogLine("[iOS] Data.rsdk: %lld bytes", FileSize(GamePath("Data.rsdk")));
        return;
    }

    std::vector<std::string> packs;
    for (const std::string &name : ListDir(root))
        if (EndsWithNoCase(name, ".rsdk"))
            packs.push_back(name);
    if (packs.size() == 1) {
        rename(GamePath(packs[0]).c_str(), GamePath("Data.rsdk").c_str());
        LogLine("[iOS] renamed %s to Data.rsdk", packs[0].c_str());
        return;
    }

    if (!iOS_FindNoCase(root, "Data").empty())
        LogLine("[iOS] no Data.rsdk, using the Data folder");
    else
        LogLine("[iOS] no game data found in %s", root.c_str());
}

bool iOS_PrepareLaunch(void)
{
    g_docs = getDocumentsPath();
    MakeDir(g_docs);
    MakeDir(DocPath("Games"));
    WriteHelpFile();

    IOSGameChoice choice;
    if (!iOS_RunGameLibrary(g_docs, &choice))
        return false;

    g_root  = choice.root;
    g_saves = choice.saves;
    MakeDir(g_root);
    MakeDir(g_saves);
    MakeDir(GamePath("mods"));
    chdir(g_root.c_str());

    RotateLog();

    SDL_SetHint(SDL_HINT_ORIENTATIONS, "LandscapeLeft LandscapeRight");
    SDL_SetHint(SDL_HINT_TOUCH_MOUSE_EVENTS, "0"); // the engine reads fingers directly
    SDL_SetHint(SDL_HINT_IOS_HIDE_HOME_INDICATOR, "2");
    SDL_SetHint(SDL_HINT_VIDEO_ALLOW_SCREENSAVER, "0");
    SDL_InitSubSystem(SDL_INIT_VIDEO | SDL_INIT_EVENTS);

    {
        struct utsname sys;
        uname(&sys);
        NSString *osVersion = [[UIDevice currentDevice] systemVersion];
        LogLine("==== RSDKv3 iOS port %s | %s | iOS %s ====", RSDK_IOS_PORT_VERSION, sys.machine, [osVersion UTF8String]);
        LogLine("[iOS] game: %s%s", choice.name.c_str(), choice.legacyRoot ? " (top-level Documents game)" : "");
        LogLine("[iOS] game folder: %s", g_root.c_str());
        LogLine("[iOS] saves: %s", g_saves.c_str());
    }

    FixDataFile();

    std::vector<IOSMod> mods = iOS_ScanMods(GamePath("mods"));
    LogLine("[iOS] %d mods found", (int)mods.size());
    if (!mods.empty())
        iOS_SaveModConfig(GamePath("mods"), mods); // keep new folders listed so the engine and the dev menu agree
    bool wantsScripts = false;
    for (auto &m : mods) {
        if (m.active)
            LogLine("[iOS] active mod: %s (%s)%s", m.name.c_str(), m.folder.c_str(), m.txtScripts ? " [TxtScripts]" : "");
        if (m.active && m.txtScripts)
            wantsScripts = true;
    }
    if (wantsScripts) {
        std::string scripts = iOS_FindScriptsFolder(g_root);
        if (scripts.empty())
            LogLine("[iOS] WARNING: a mod uses text scripts but there is no Scripts folder (with Global/ inside) in the game folder");
        else
            LogLine("[iOS] decompiled scripts: %s", scripts.c_str());
    }
    LogLine("[iOS] mod loader details: mods/modlog.txt");

    @autoreleasepool {
        dispatch_block_t keepAwake = ^{ [UIApplication sharedApplication].idleTimerDisabled = YES; };
        if ([NSThread isMainThread])
            keepAwake();
        else
            dispatch_sync(dispatch_get_main_queue(), keepAwake);
    }

    LogLine("[iOS] starting engine");
    return true;
}
