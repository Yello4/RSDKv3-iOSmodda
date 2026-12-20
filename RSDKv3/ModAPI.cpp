#include "RetroEngine.hpp"

#if RETRO_USE_MOD_LOADER || !RETRO_USE_ORIGINAL_CODE
char savePath[0x100];
#endif

#if RETRO_USE_MOD_LOADER
std::vector<ModInfo> modList;
int activeMod = -1;

char modsPath[0x100];

bool redirectSave           = false;
bool disableSaveIniOverride = false;

char modTypeNames[OBJECT_COUNT][0x40];
char modScriptPaths[OBJECT_COUNT][0x40];
byte modScriptFlags[OBJECT_COUNT];
byte modObjCount = 0;

char playerNames[PLAYERNAME_COUNT][0x20];
byte playerCount = 0;

#include <filesystem>
#include <algorithm>

int OpenModMenu()
{
    // Engine.gameMode      = ENGINE_INITMODMENU;
    // Engine.modMenuCalled = true;
    return 1;
}

#if RETRO_PLATFORM == RETRO_ANDROID
namespace fs = std::__fs::filesystem;
#else
namespace fs = std::filesystem;
#endif

fs::path ResolvePath(fs::path given)
{
    if (given.is_relative())
        given = fs::current_path() / given; // thanks for the weird syntax!

    // never throw: a folder listed in modconfig.ini may have been deleted
    std::error_code ec;
    if (!fs::is_directory(given.parent_path(), ec))
        return given;

    std::string gstr = given.filename().string();
    std::transform(gstr.begin(), gstr.end(), gstr.begin(), [](unsigned char c) { return (char)std::tolower(c); });

    for (auto it = fs::directory_iterator(given.parent_path(), ec); !ec && it != fs::directory_iterator(); it.increment(ec)) {
        auto pstr = it->path().filename().string();
        std::transform(pstr.begin(), pstr.end(), pstr.begin(), [](unsigned char c) { return (char)std::tolower(c); });
        if (pstr == gstr) {
            return it->path();
        }
    }
    return given; // might work might not!
}

std::string ModLower(std::string s)
{
    std::transform(s.begin(), s.end(), s.begin(), [](unsigned char c) { return (char)std::tolower(c); });
    return s;
}

// Folder the mods/ folder lives in, without the trailing slash
static std::string ModRootDir()
{
    std::string root = modsPath;
    while (root.size() > 1 && (root.back() == '/' || root.back() == '\\')) root.pop_back();
    return root;
}

// Path the engine opens a mod file by. On iOS the app chdir()s into the game's folder, so files under it are kept
// relative ("mods/MyMod/Data/...") - short enough for the engine's 0x100 path buffers and still openable with
// case-insensitive lookup (fcaseopen can't walk the sandbox above Documents).
std::string ModFilePath(const fs::path &p)
{
    std::string full = p.string();
#if RETRO_PLATFORM == RETRO_iOS
    std::string root = ModRootDir();
    if (!root.empty() && full.size() > root.size() + 1 && full.compare(0, root.size(), root) == 0 && full[root.size()] == '/')
        return full.substr(root.size() + 1);
#endif
    return full;
}

// ---------------------------------------------------------------------------------------------
// mods/modlog.txt: what the mod loader saw on the last start (iOS, where there is no console)
// ---------------------------------------------------------------------------------------------
#if RETRO_PLATFORM == RETRO_iOS
#define RETRO_MOD_LOG (1)
#else
#define RETRO_MOD_LOG (0)
#endif

#include <set>
#include <cstdarg>

static std::set<std::string> modLogSeen;
static int modLogLines = 0;

static std::string ModLogPath() { return std::string(modsPath) + "mods/modlog.txt"; }

static void ModLogStart()
{
#if RETRO_MOD_LOG
    modLogSeen.clear();
    modLogLines = 0;
    FILE *f     = fopen(ModLogPath().c_str(), "w");
    if (f)
        fclose(f);
#endif
}

void ModLog(const char *fmt, ...)
{
#if RETRO_MOD_LOG
    if (modLogLines > 4000) // keep it readable
        return;
    FILE *f = fopen(ModLogPath().c_str(), "a");
    if (!f)
        return;
    va_list args;
    va_start(args, fmt);
    vfprintf(f, fmt, args);
    va_end(args);
    fputc('\n', f);
    fclose(f);
    ++modLogLines;
#endif
}

// One line per file the first time it is actually loaded from a mod or from loose text scripts
void ModLogFile(const char *kind, const char *request, const char *path)
{
#if RETRO_MOD_LOG
    std::string key = std::string(kind) + request;
    if (!modLogSeen.insert(key).second)
        return;
    ModLog("%s %s <- %s", kind, request, path);
#endif
}

// ---------------------------------------------------------------------------------------------
// where loose text scripts (TxtScripts / forceUseScripts) are looked for, relative to the game folder
// ---------------------------------------------------------------------------------------------
std::vector<std::string> txtScriptRoots;

static void FindTxtScriptRoots()
{
    txtScriptRoots.clear();
    txtScriptRoots.push_back("Scripts/"); // upstream: <game folder>/Scripts
#if RETRO_PLATFORM == RETRO_iOS
    std::string root = ModRootDir();
    if (root.empty())
        return;
    try {
        std::vector<std::string> found;
        // the exact-case "Scripts" is tried first above; add other spellings and common mistakes:
        //   scripts/, Data/Scripts/ next to Data.rsdk, RSDKv3-Script-Decompilation-main/Scripts/ (the GitHub zip)
        for (auto &de : fs::directory_iterator(root)) {
            if (!de.is_directory())
                continue;
            std::string name  = de.path().filename().string();
            std::string lower = ModLower(name);
            if (lower == "mods" || lower == "saves" || (!name.empty() && name[0] == '.'))
                continue;
            if (lower == "scripts") {
                if (name != "Scripts")
                    found.insert(found.begin(), name + "/");
                continue;
            }
            for (auto &sub : fs::directory_iterator(de.path())) {
                if (sub.is_directory() && ModLower(sub.path().filename().string()) == "scripts")
                    found.push_back(name + "/" + sub.path().filename().string() + "/");
            }
        }
        for (auto &f : found) txtScriptRoots.push_back(f);
    } catch (fs::filesystem_error &fe) {
        ModLog("ERROR looking for Scripts folders: %s", fe.what());
    }
#endif
}

// Real path of a loose text script ("Global/Ring.txt"), or "" when none of the script folders has it
std::string FindTxtScript(const std::string &scriptPath)
{
    for (auto &root : txtScriptRoots) {
        std::string path = root + scriptPath;
        FileIO *f        = fOpen(path.c_str(), "rb");
        if (f) {
            fClose(f);
            return path;
        }
    }
    return "";
}

void InitMods()
{
    modList.clear();
    forceUseScripts        = forceUseScripts_Config;
    disableFocusPause      = disableFocusPause_Config;
    redirectSave           = false;
    disableSaveIniOverride = false;
    sprintf(savePath, "");

    char modBuf[0x200];
    snprintf(modBuf, sizeof(modBuf), "%smods", modsPath);
    fs::path modPath = ResolvePath(modBuf);

    ModLogStart();
    ModLog("RSDKv3 mod loader log (rewritten every start)");
    ModLog("mods folder: %s (%s)", modPath.string().c_str(), fs::exists(modPath) ? "found" : "MISSING");

    if (fs::exists(modPath) && fs::is_directory(modPath)) {
        std::string mod_config = ResolvePath(modPath.string() + "/modconfig.ini").string();
        FileIO *configFile     = fOpen(mod_config.c_str(), "r");
        if (configFile) {
            fClose(configFile);
            IniParser modConfig(mod_config.c_str(), false);

            for (int m = 0; m < modConfig.items.size(); ++m) {
                bool active = false;
                ModInfo info;
                modConfig.GetBool("mods", modConfig.items[m].key, &active);
                if (LoadMod(&info, modPath.string(), modConfig.items[m].key, active))
                    modList.push_back(info);
                else
                    ModLog("modconfig.ini lists \"%s\" but mods/%s/mod.ini wasn't found - skipped", modConfig.items[m].key, modConfig.items[m].key);
            }
        }

        try {
            auto rdi = fs::directory_iterator(modPath);
            for (auto de : rdi) {
                if (de.is_directory()) {
                    fs::path modDirPath = de.path();

                    ModInfo info;

                    std::string modDir            = modDirPath.string().c_str();
                    const std::string mod_inifile = modDir + "/mod.ini";
                    std::string folder            = modDirPath.filename().string();

                    bool flag = true;
                    for (int m = 0; m < modList.size(); ++m) {
                        if (modList[m].folder == folder) {
                            flag = false;
                            break;
                        }
                    }

                    if (flag) {
                        if (LoadMod(&info, modPath.string(), modDirPath.filename().string(), false))
                            modList.push_back(info);
                        else
                            ModLog("folder mods/%s has no mod.ini - not a mod (a mod folder needs mod.ini next to its Data folder)", folder.c_str());
                    }
                }
            }
        } catch (fs::filesystem_error &fe) {
            PrintLog("Mods Folder Scanning Error: ");
            PrintLog(fe.what());
            ModLog("ERROR scanning mods folder: %s", fe.what());
        }
    }

    disableFocusPause = disableFocusPause_Config;
    forceUseScripts   = forceUseScripts_Config;
    sprintf(savePath, "");
    redirectSave           = false;
    disableSaveIniOverride = false;
    for (int m = 0; m < modList.size(); ++m) {
        if (!modList[m].active)
            continue;
        if (modList[m].useScripts)
            forceUseScripts = true;
        if (modList[m].disableFocusPause)
            disableFocusPause |= modList[m].disableFocusPause;
        if (modList[m].redirectSave) {
            sprintf(savePath, "%s", modList[m].savePath.c_str());
            redirectSave = true;
        }
        if (modList[m].disableSaveIniOverride)
            disableSaveIniOverride = true;
    }

    FindTxtScriptRoots();

    int activeCount = 0;
    int activeFiles = 0;
    for (int m = 0; m < modList.size(); ++m) {
        ModInfo &mod = modList[m];
        if (mod.active) {
            ++activeCount;
            activeFiles += (int)mod.fileMap.size();
        }
        ModLog("[%s] %s | \"%s\" %s by %s | Data: %d files, Scripts: %d, Videos: %d%s%s", mod.active ? "ON " : "off", mod.folder.c_str(),
               mod.name.c_str(), mod.version.c_str(), mod.author.c_str(), mod.dataFileCount, mod.scriptFileCount, mod.videoFileCount,
               mod.useScripts ? " | TxtScripts" : "", mod.redirectSave ? " | RedirectSaveRAM" : "");
        if (mod.active && mod.fileMap.empty())
            ModLog("      WARNING: no files found in %s/Data, /Scripts or /Videos - is the mod nested one folder too deep?", mod.folder.c_str());
    }
    ModLog("text scripts (TxtScripts): %s", forceUseScripts ? "ON - every script is loaded as text" : "off - scripts come from the game's bytecode");
    if (forceUseScripts) {
        std::string roots;
        for (auto &r : txtScriptRoots) roots += (roots.empty() ? "" : ", ") + r;
        ModLog("  looking for scripts a mod doesn't include in: %s", roots.c_str());
        bool haveAny = false;
        for (auto &r : txtScriptRoots) {
            FileIO *f = fOpen((r + "Global/StageSetup.txt").c_str(), "rb");
            if (f) {
                fClose(f);
                ModLog("  found the decompiled scripts in %s", r.c_str());
                haveAny = true;
                break;
            }
        }
        if (!haveAny)
            ModLog("  WARNING: no Scripts folder with Global/StageSetup.txt found. Put the Scripts folder from "
                   "github.com/RSDKModding/RSDKv3-Script-Decompilation in the game's folder (next to Data.rsdk).");
    }
    ModLog("SUMMARY: %d of %d mods on, %d files replaced, text scripts %s", activeCount, (int)modList.size(), activeFiles,
           forceUseScripts ? "on" : "off");
    ModLog("---- files loaded from mods / loose scripts this run ----");

    ReadSaveRAMData();
    ReadUserdata();
}

bool LoadMod(ModInfo *info, std::string modsPath, std::string folder, bool active)
{
    if (!info)
        return false;

    info->fileMap.clear();
    info->name    = "";
    info->desc    = "";
    info->author  = "";
    info->version = "";
    info->folder  = "";
    info->active  = false;

    const std::string modDir = modsPath + "/" + folder;
    // Mod.ini / MOD.INI: fcaseopen can't fix the case of an absolute path inside the iOS sandbox, so look it up here
    const std::string modIni = ResolvePath(modDir + "/mod.ini").string();

    info->dataFileCount   = 0;
    info->scriptFileCount = 0;
    info->videoFileCount  = 0;

    FileIO *f = fOpen(modIni.c_str(), "r");
    if (f) {
        fClose(f);
        IniParser modSettings(modIni.c_str(), false);

        info->name    = "Unnamed Mod";
        info->desc    = "";
        info->author  = "Unknown Author";
        info->version = "1.0.0";
        info->folder  = folder;

        char infoBuf[0x100];
        // Name
        StrCopy(infoBuf, "");
        modSettings.GetString("", "Name", infoBuf);
        if (!StrComp(infoBuf, ""))
            info->name = infoBuf;
        // Desc
        StrCopy(infoBuf, "");
        modSettings.GetString("", "Description", infoBuf);
        if (!StrComp(infoBuf, ""))
            info->desc = infoBuf;
        // Author
        StrCopy(infoBuf, "");
        modSettings.GetString("", "Author", infoBuf);
        if (!StrComp(infoBuf, ""))
            info->author = infoBuf;
        // Version
        StrCopy(infoBuf, "");
        modSettings.GetString("", "Version", infoBuf);
        if (!StrComp(infoBuf, ""))
            info->version = infoBuf;

        info->active = active;

        ScanModFolder(info);

        info->useScripts = false;
        modSettings.GetBool("", "TxtScripts", &info->useScripts);
        if (info->useScripts && info->active)
            forceUseScripts = true;

        info->disableFocusPause = false;
        modSettings.GetInteger("", "DisableFocusPause", &info->disableFocusPause);
        if (info->disableFocusPause && info->active)
            disableFocusPause |= info->disableFocusPause;

        info->redirectSave = false;
        modSettings.GetBool("", "RedirectSaveRAM", &info->redirectSave);
        if (info->redirectSave) {
            char path[0x100];
            sprintf(path, "mods/%s/", folder.c_str());
            info->savePath = path;
        }

        info->disableSaveIniOverride = false;
        modSettings.GetBool("", "DisableSaveIniOverride", &info->disableSaveIniOverride);
        if (info->disableSaveIniOverride && info->active)
            disableSaveIniOverride = true;

        return true;
    }
    return false;
}

// Adds every file under folderPath to info->fileMap as keyPrefix + <path inside folderPath> (lowercase).
// The key is built from the path *relative to the mod's own folder*. The old code searched the full path for the
// first "Data/" (or "Scripts/", "Videos/") token, which breaks whenever the mods folder itself sits below a folder
// with that name: on iOS every app lives in /var/mobile/Containers/Data/Application/<id>/..., so every key became
// "data/application/<id>/documents/..." and no mod file was ever redirected.
static int AddModFiles(ModInfo *info, const fs::path &folderPath, const char *keyPrefix, const char *altPrefix)
{
    int count = 0;
    if (!fs::exists(folderPath) || !fs::is_directory(folderPath))
        return 0;

    try {
        for (auto &de : fs::recursive_directory_iterator(folderPath)) {
            if (!de.is_regular_file())
                continue;

            std::string rel = de.path().lexically_relative(folderPath).generic_string();
            if (rel.empty() || rel.rfind("..", 0) == 0)
                continue;
            // skip macOS zip junk (._Ring.txt, .DS_Store) so it can never shadow a real file
            std::string fname = de.path().filename().string();
            if (!fname.empty() && fname[0] == '.')
                continue;

            std::string value = ModFilePath(de.path());

            std::string key = ModLower(std::string(keyPrefix) + rel);
            if (info->fileMap.insert(std::pair<std::string, std::string>(key, value)).second)
                ++count;
            if (altPrefix) {
                std::string altKey = ModLower(std::string(altPrefix) + rel);
                info->fileMap.insert(std::pair<std::string, std::string>(altKey, value));
            }
        }
    } catch (fs::filesystem_error &fe) {
        PrintLog("Mod Folder Scanning Error: ");
        PrintLog(fe.what());
        ModLog("  ERROR scanning %s: %s", folderPath.string().c_str(), fe.what());
    }
    return count;
}

void ScanModFolder(ModInfo *info)
{
    if (!info)
        return;

    char modBuf[0x200];
    snprintf(modBuf, sizeof(modBuf), "%smods", modsPath);

    fs::path modPath = ResolvePath(modBuf);

    const std::string modDir = modPath.string() + "/" + info->folder;

    // Data/ replacements: mods/<mod>/Data/Sprites/Title/Title.gif -> "data/sprites/title/title.gif"
    info->dataFileCount = AddModFiles(info, ResolvePath(modDir + "/Data"), "Data/", nullptr);
    // Scripts/ at the mod's top level: also answer "Data/Scripts/..." requests (that is the path text scripts are
    // loaded by), Data/Scripts in the same mod wins
    info->scriptFileCount = AddModFiles(info, ResolvePath(modDir + "/Scripts"), "Scripts/", "Data/Scripts/");
    // Videos/ replacements
    info->videoFileCount = AddModFiles(info, ResolvePath(modDir + "/Videos"), "Videos/", nullptr);
}

void SaveMods()
{
    char modBuf[0x200];
    snprintf(modBuf, sizeof(modBuf), "%smods", modsPath);
    fs::path modPath = ResolvePath(modBuf);

    if (fs::exists(modPath) && fs::is_directory(modPath)) {
        std::string mod_config = modPath.string() + "/modconfig.ini";
        IniParser modConfig;

        for (int m = 0; m < modList.size(); ++m) {
            ModInfo *info = &modList[m];

            modConfig.SetBool("mods", info->folder.c_str(), info->active);
        }

        modConfig.Write(mod_config.c_str(), false);
    }
}

void RefreshEngine()
{
    // Reload entire engine
    Engine.LoadGameConfig("Data/Game/GameConfig.bin");
#if RETRO_USING_SDL2
    if (Engine.window) {
        char gameTitle[0x40];
        sprintf(gameTitle, "%s%s", Engine.gameWindowText, Engine.usingDataFile_Config ? "" : " (Using Data Folder)");
        SDL_SetWindowTitle(Engine.window, gameTitle);
    }
#elif RETRO_USING_SDL1
    char gameTitle[0x40];
    sprintf(gameTitle, "%s%s", Engine.gameWindowText, Engine.usingDataFile_Config ? "" : " (Using Data Folder)");
    SDL_WM_SetCaption(gameTitle, NULL);
#endif

    ReleaseGlobalSfx();
    LoadGlobalSfx();

    disableFocusPause = disableFocusPause_Config;
    forceUseScripts   = forceUseScripts_Config;
    sprintf(savePath, "");
    redirectSave           = false;
    disableSaveIniOverride = false;
    for (int m = 0; m < modList.size(); ++m) {
        if (!modList[m].active)
            continue;
        if (modList[m].useScripts)
            forceUseScripts = true;
        if (modList[m].disableFocusPause)
            disableFocusPause |= modList[m].disableFocusPause;
        if (modList[m].redirectSave) {
            sprintf(savePath, "%s", modList[m].savePath.c_str());
            redirectSave = true;
        }
        if (modList[m].disableSaveIniOverride)
            disableSaveIniOverride = true;
    }

    SaveMods();

    ReadSaveRAMData();
    ReadUserdata();
}

#endif

#if RETRO_USE_MOD_LOADER || !RETRO_USE_ORIGINAL_CODE
int GetSceneID(byte listID, const char *sceneName)
{
    if (listID >= 3)
        return -1;

    char scnName[0x40];
    int scnPos = 0;
    int pos    = 0;
    while (sceneName[scnPos]) {
        if (sceneName[scnPos] != ' ')
            scnName[pos++] = sceneName[scnPos];
        ++scnPos;
    }
    scnName[pos] = 0;

    for (int s = 0; s < stageListCount[listID]; ++s) {
        char nameBuffer[0x40];

        scnPos = 0;
        pos    = 0;
        while (stageList[listID][s].name[scnPos]) {
            if (stageList[listID][s].name[scnPos] != ' ')
                nameBuffer[pos++] = stageList[listID][s].name[scnPos];
            ++scnPos;
        }
        nameBuffer[pos] = 0;

        if (StrComp(scnName, nameBuffer)) {
            return s;
        }
    }
    return -1;
}
#endif
