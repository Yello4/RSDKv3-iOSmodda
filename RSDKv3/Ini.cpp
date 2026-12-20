#include "RetroEngine.hpp"
#if !RETRO_USE_ORIGINAL_CODE
#include <stdlib.h>
#include <algorithm>
#include <string>

int strncmp(char const *a, char const *b)
{
    for (;; a++, b++) {
        int d = tolower((unsigned char)*a) - tolower((unsigned char)*b);
        if (d != 0 || !*a)
            return d;
    }
}

IniParser::IniParser(const char *filename, bool addPath)
{
    items.clear();
    // Buffers sized for absolute iOS sandbox paths (/var/mobile/Containers/Data/Application/<id>/Documents/Games/...)
    // and long mod.ini lines (Description=...). Both used to overflow: the path buffer was 0x80 bytes and lines were
    // read into a 0x100 buffer with no bounds check.
    char buf[0x400];
    char section[0x40];
    bool hasSection = false;
    char key[0x100];
    char value[0x100];

    char pathBuffer[0x400];

    if (addPath) {
#if RETRO_PLATFORM == RETRO_UWP
        if (!usingCWD)
            snprintf(pathBuffer, sizeof(pathBuffer), "%s/%s", getResourcesPath(), filename);
        else
            snprintf(pathBuffer, sizeof(pathBuffer), "%s", filename);
#elif RETRO_PLATFORM == RETRO_OSX
        snprintf(pathBuffer, sizeof(pathBuffer), "%s/%s", gamePath, filename);
#else
        snprintf(pathBuffer, sizeof(pathBuffer), "%s", filename);
#endif
    }
    else {
        snprintf(pathBuffer, sizeof(pathBuffer), "%s", filename);
    }

    FileIO *f;
    if ((f = fOpen(pathBuffer, "r")) == NULL) {
        PrintLog("ERROR: Couldn't open file '%s'!", filename);
        return;
    }

    while (true) {
        bool flag  = false;
        int ret    = 0;
        int strLen = 0;
        while (true) {
            char c = 0;
            ret    = (int)fRead(&c, sizeof(byte), 1, f);
            flag   = ret == 0;
            if (ret == 0)
                break;
            if (strLen < (int)sizeof(buf) - 1) // overlong lines are cut, not overflowed
                buf[strLen++] = c;
            if (c == '\n')
                break;
        }
        buf[strLen] = 0;
        // skip a UTF-8 BOM (Notepad likes to add one)
        char *line = buf;
        if ((byte)line[0] == 0xEF && (byte)line[1] == 0xBB && (byte)line[2] == 0xBF)
            line += 3;
        if (line[0] == '#' || line[0] == ';') {
            if (flag)
                break;
            continue;
        }

        if (sscanf(line, "[%63[^][]]", section) == 1) {
            hasSection = true;
        }
        else if (sscanf(line, "%255[^;=]= %255[^\t\r\n]", key, value) == 2 || sscanf(line, "%255[^;=]=%255[^\t\r\n]", key, value) == 2
                 || sscanf(line, "%255[^;=] = %255[^\t\r\n]", key, value) == 2 || sscanf(line, "%255[^;=] =%255[^\t\r\n]", key, value) == 2) {
            // "Name = x": drop the spaces around the key
            int kStart = 0;
            while (key[kStart] == ' ' || key[kStart] == '\t') ++kStart;
            int kEnd = (int)strlen(key);
            while (kEnd > kStart && (key[kEnd - 1] == ' ' || key[kEnd - 1] == '\t')) --kEnd;
            key[kEnd] = 0;

            ConfigItem item;
            if (hasSection)
                snprintf(item.section, sizeof(item.section), "%s", section);
            else
                snprintf(item.section, sizeof(item.section), "%s", "");

            snprintf(item.key, sizeof(item.key), "%s", key + kStart);
            snprintf(item.value, sizeof(item.value), "%s", value);
            item.hasSection = hasSection;
            items.push_back(item);
        }
        if (flag)
            break;
    }

    fClose(f);
}

int IniParser::GetString(const char *section, const char *key, char *dest)
{
    if (items.size() == 0)
        return 0;

    for (int x = 0; x < items.size(); x++) {
        if (!strcmp(section, items[x].section)) {
            if (!strcmp(key, items[x].key)) {
                strcpy(dest, items[x].value);
                return 1;
            }
        }
    }

    return 0;
}
int IniParser::GetInteger(const char *section, const char *key, int *dest)
{
    if (items.size() == 0)
        return 0;

    for (int x = 0; x < items.size(); x++) {
        if (!strcmp(section, items[x].section)) {
            if (!strcmp(key, items[x].key)) {
                *dest = atoi(items[x].value);
                return 1;
            }
        }
    }

    return 0;
}
int IniParser::GetFloat(const char *section, const char *key, float *dest)
{
    if (items.size() == 0)
        return 0;

    for (int x = 0; x < items.size(); x++) {
        if (!strcmp(section, items[x].section)) {
            if (!strcmp(key, items[x].key)) {
                *dest = atof(items[x].value);
                return 1;
            }
        }
    }

    return 0;
}
int IniParser::GetBool(const char *section, const char *key, bool *dest)
{
    if (items.size() == 0)
        return 0;

    for (int x = 0; x < items.size(); x++) {
        if (!strcmp(section, items[x].section)) {
            if (!strcmp(key, items[x].key)) {
                *dest = !strncmp(items[x].value, "true") || !strcmp(items[x].value, "1");
                return 1;
            }
        }
    }

    return 0;
}

int IniParser::SetString(const char *section, const char *key, char *value)
{
    int where = -1;
    for (int x = 0; x < items.size(); x++) {
        if (strcmp(section, items[x].section) == 0) {
            if (strcmp(key, items[x].key) == 0) {
                where = x;
                break;
            }
        }
    }
    if (where < 0) {
        where = (int)items.size();
        items.push_back(ConfigItem());
    }

    strcpy(items[where].section, section);
    strcpy(items[where].key, key);
    strcpy(items[where].value, value);
    items[where].type = INI_ITEM_STRING;
    return 1;
}
int IniParser::SetInteger(const char *section, const char *key, int value)
{
    int where = -1;
    for (int x = 0; x < items.size(); x++) {
        if (strcmp(section, items[x].section) == 0) {
            if (strcmp(key, items[x].key) == 0) {
                where = x;
                break;
            }
        }
    }
    if (where < 0) {
        where = (int)items.size();
        items.push_back(ConfigItem());
    }

    strcpy(items[where].section, section);
    strcpy(items[where].key, key);
    sprintf(items[where].value, "%d", value);
    items[where].type = INI_ITEM_INT;
    return 1;
}
int IniParser::SetFloat(const char *section, const char *key, float value)
{
    int where = -1;
    for (int x = 0; x < items.size(); x++) {
        if (strcmp(section, items[x].section) == 0) {
            if (strcmp(key, items[x].key) == 0) {
                where = x;
                break;
            }
        }
    }
    if (where < 0) {
        where = (int)items.size();
        items.push_back(ConfigItem());
    }

    strcpy(items[where].section, section);
    strcpy(items[where].key, key);
    sprintf(items[where].value, "%f", value);
    items[where].type = INI_ITEM_FLOAT;
    return 1;
}
int IniParser::SetBool(const char *section, const char *key, bool value)
{
    int where = -1;
    for (int x = 0; x < items.size(); x++) {
        if (strcmp(section, items[x].section) == 0) {
            if (strcmp(key, items[x].key) == 0) {
                where = x;
                break;
            }
        }
    }
    if (where < 0) {
        where = (int)items.size();
        items.push_back(ConfigItem());
    }

    strcpy(items[where].section, section);
    strcpy(items[where].key, key);
    sprintf(items[where].value, "%s", value ? "true" : "false");
    items[where].type = INI_ITEM_BOOL;
    return 1;
}
int IniParser::SetComment(const char *section, const char *key, const char *comment)
{
    int where = -1;
    for (int x = 0; x < items.size(); x++) {
        if (strcmp(section, items[x].section) == 0) {
            if (strcmp(key, items[x].key) == 0) {
                where = x;
                break;
            }
        }
    }
    if (where < 0) {
        where = (int)items.size();
        items.push_back(ConfigItem());
    }

    strcpy(items[where].section, section);
    strcpy(items[where].key, key);
    sprintf(items[where].value, "%s", comment);
    items[where].type = INI_ITEM_COMMENT;
    return 1;
}

void IniParser::Write(const char *filename, bool addPath)
{
    char pathBuffer[0x400];

    if (addPath) {
#if RETRO_PLATFORM == RETRO_UWP
        if (!usingCWD)
            snprintf(pathBuffer, sizeof(pathBuffer), "%s/%s", getResourcesPath(), filename);
        else
            snprintf(pathBuffer, sizeof(pathBuffer), "%s", filename);
#elif RETRO_PLATFORM == RETRO_OSX
        snprintf(pathBuffer, sizeof(pathBuffer), "%s/%s", gamePath, filename);
#else
        snprintf(pathBuffer, sizeof(pathBuffer), "%s", filename);
#endif
    }
    else {
        snprintf(pathBuffer, sizeof(pathBuffer), "%s", filename);
    }

    FileIO *f;
    if ((f = fOpen(pathBuffer, "w")) == NULL) {
        PrintLog("ERROR: Couldn't open file '%s' for writing!", filename);
        return;
    }

    char sections[10][60];
    char past[60];
    int c = 0;
    sprintf(past, "");
    for (int i = 0; i < items.size(); ++i) {
        if (std::find(std::begin(sections), std::end(sections), items[i].section) == std::end(sections) && strcmp(past, items[i].section) != 0) {
            sprintf(past, "%s", items[i].section);
            sprintf(sections[c], "%s", items[i].section);
            c++;
        }
    }

    if (c > 1) {
        if (strcmp(sections[0], sections[c - 1]) == 0)
            c--;
    }

    char buffer[0x100];

    // Sectionless items
    for (int i = 0; i < items.size(); ++i) {
        if (strcmp("", items[i].section) == 0) {
            switch (items[i].type) {
                default:
                case INI_ITEM_STRING:
                case INI_ITEM_INT:
                case INI_ITEM_FLOAT:
                case INI_ITEM_BOOL:
                    sprintf(buffer, "%s=%s\n", items[i].key, items[i].value);
                    fWrite(&buffer, 1, StrLength(buffer), f);
                    break;
                case INI_ITEM_COMMENT:
                    sprintf(buffer, "; %s\n", items[i].value);
                    fWrite(&buffer, 1, StrLength(buffer), f);
                    break;
            }
        }
    }
    sprintf(buffer, "\n");
    fWrite(&buffer, StrLength(buffer), 1, f);

    // Sections
    for (int s = 0; s < c; ++s) {
        sprintf(buffer, "[%s]\n", sections[s]);
        fWrite(&buffer, 1, StrLength(buffer), f);
        for (int i = 0; i < items.size(); ++i) {
            if (strcmp(sections[s], items[i].section) == 0) {
                switch (items[i].type) {
                    default:
                    case INI_ITEM_STRING:
                    case INI_ITEM_INT:
                    case INI_ITEM_FLOAT:
                    case INI_ITEM_BOOL:
                        sprintf(buffer, "%s=%s\n", items[i].key, items[i].value);
                        fWrite(&buffer, 1, StrLength(buffer), f);
                        break;
                    case INI_ITEM_COMMENT:
                        sprintf(buffer, "; %s\n", items[i].value);
                        fWrite(&buffer, 1, StrLength(buffer), f);
                        break;
                }
            }
        }

        if (s + 1 < c) {
            sprintf(buffer, "\n");
            fWrite(&buffer, StrLength(buffer), 1, f);
        }
    }

    fClose(f);
}
#endif
