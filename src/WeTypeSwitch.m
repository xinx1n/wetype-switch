#import <Cocoa/Cocoa.h>
#import <objc/message.h>
#import <objc/runtime.h>

#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>

#include <dlfcn.h>
#include <fcntl.h>
#include <limits.h>
#include <stddef.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
#include <pwd.h>

static const char *kSettingSymbol =
    "_$s6WeType1GV7settingAA13GlobalSettingCvpZ";
static const char *kASCIIOffsetSymbol =
    "_$s6WeType13GlobalSettingC11isASCIIModeSbvpWvd";
static const char *kInputControllerClass = "_TtC6WeType15InputController";
static const char *kSessionOffsetPrefix =
    "_$s6WeType15InputControllerC8_session";
static const char *kSessionIDOffsetSymbol =
    "_$s6WeType12InputSessionC9sessionIDSuvpWvd";
static const char *kIsActiveOffsetSymbol =
    "_$s6WeType15InputControllerC8isActiveSbvpWvd";
static const char *kShowInputModeTipsSymbol =
    "_$s6WeType5ToastC17showInputModeTips_4type11isASCIIModeySu_AC0efB0OSbtFZTf4nnnd_n";
static const char *kShowInputModeTipsPrefix =
    "_$s6WeType5ToastC17showInputModeTips";
static const char *kCursorRectSymbol =
    "_$s6WeType7WindowsV10cursorRectySo6CGRectVSuFZTf4nd_n";

static uintptr_t gSettingAddress = 0;
static uint32_t gASCIIOffset = 0;
static uintptr_t gShowInputModeTips = 0;
static uintptr_t gCursorRect = 0;
static ptrdiff_t gSessionOffset = -1;
static ptrdiff_t gSessionIDOffset = -1;
static ptrdiff_t gIsActiveOffset = -1;
static void *gWeakLoadStrong = NULL;
static void *gSwiftRelease = NULL;
static IMP gOriginalHandleEvent = NULL;
static BOOL gSwizzled = NO;
static __weak id gLastController = nil;
static dispatch_source_t gCommandSource = NULL;
static char gCommandPath[PATH_MAX] = {0};
static char gStatePath[PATH_MAX] = {0};
static int gStateASCII = -1;

static int32_t gChineseKeyCode = 56;
static int32_t gEnglishKeyCode = 60;

static BOOL gTriggerDown = NO;
static int32_t gTriggerKeyCode = 0;
static NSEventModifierFlags gTriggerModifierMask = 0;
static __weak id gTriggerController = nil;
static NSTimeInterval gTriggerDownTime = 0;
static BOOL gTriggerUsed = NO;
static BOOL gPendingValid = NO;
static BOOL gPendingASCII = NO;
static int32_t gPendingKeyCode = 0;
static NSTimeInterval gPendingTime = 0;

#define WT_TRIGGER_MAX_HOLD 0.5

static FILE *gLogFile = NULL;
static char gLogPath[PATH_MAX] = {0};
static int gLogWrites = 0;

#define WT_LOG_MAX_BYTES (4 * 1024 * 1024)

static void wtRotateLog(const char *path) {
    char backup[PATH_MAX];
    int written = snprintf(backup, sizeof(backup), "%s.1", path);
    if (written > 0 && written < (int)sizeof(backup) &&
        rename(path, backup) == 0) {
        return;
    }
    FILE *truncate = fopen(path, "w");
    if (truncate != NULL) {
        fclose(truncate);
    }
}

static void wtLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);

    const char *line = [message UTF8String];
    fprintf(stderr, "WeTypeSwitch: %s\n", line);
    if (gLogFile != NULL) {
        NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
        formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
        const char *time = [[formatter stringFromDate:[NSDate date]] UTF8String];
        fprintf(gLogFile, "%s %s\n", time, line);
        fflush(gLogFile);

        if (++gLogWrites >= 256) {
            gLogWrites = 0;
            struct stat status;
            if (fstat(fileno(gLogFile), &status) == 0 &&
                status.st_size > WT_LOG_MAX_BYTES) {
                fclose(gLogFile);
                gLogFile = NULL;
                wtRotateLog(gLogPath);
                gLogFile = fopen(gLogPath, "a");
            }
        }
    }
}

static void wtOpenLog(void) {
    if (gLogFile != NULL) {
        return;
    }

    char path[PATH_MAX];
    const char *override = getenv("WETYPESWITCH_LOG");
    if (override != NULL && override[0] != '\0') {
        snprintf(path, sizeof(path), "%s", override);
    } else {
        const char *home = getenv("HOME");
        if (home == NULL || home[0] == '\0') {
            struct passwd *pw = getpwuid(getuid());
            home = pw != NULL ? pw->pw_dir : NULL;
        }
        if (home == NULL) {
            return;
        }
        snprintf(path, sizeof(path), "%s/Library/Logs", home);
        mkdir(path, 0755);
        snprintf(path, sizeof(path), "%s/Library/Logs/WeTypeSwitch.log", home);
    }

    struct stat status;
    if (stat(path, &status) == 0 && status.st_size > WT_LOG_MAX_BYTES) {
        wtRotateLog(path);
    }
    snprintf(gLogPath, sizeof(gLogPath), "%s", path);

    gLogFile = fopen(path, "a");
    if (gLogFile == NULL && override == NULL) {
        gLogFile = fopen("/tmp/WeTypeSwitch.log", "a");
        if (gLogFile != NULL) {
            snprintf(gLogPath, sizeof(gLogPath), "/tmp/WeTypeSwitch.log");
        }
    }
}

typedef struct {
    const char *name;
    int32_t code;
} WTKeyName;

static const WTKeyName kKeyNames[] = {
    {"left_shift", 56},    {"right_shift", 60},   {"caps_lock", 57},
    {"left_control", 59},  {"right_control", 62}, {"left_option", 58},
    {"right_option", 61},  {"left_command", 55},  {"right_command", 54},
    {"fn", 63},            {"f1", 122},           {"f2", 120},
    {"f3", 99},            {"f4", 118},           {"f5", 96},
    {"f6", 97},            {"f7", 98},            {"f8", 100},
    {"f9", 101},           {"f10", 109},          {"f11", 103},
    {"f12", 111},          {"f13", 105},          {"f14", 107},
    {"f15", 113},          {"f16", 106},          {"f17", 64},
    {"f18", 79},           {"f19", 80},           {"f20", 90},
    {"escape", 53},        {"tab", 48},
};

static char *wtTrim(char *text) {
    if (text == NULL) {
        return NULL;
    }
    while (*text == ' ' || *text == '\t' || *text == '\r' || *text == '\n') {
        text++;
    }
    size_t length = strlen(text);
    while (length > 0 &&
           (text[length - 1] == ' ' || text[length - 1] == '\t' ||
            text[length - 1] == '\r' || text[length - 1] == '\n')) {
        text[--length] = '\0';
    }
    return text;
}

static BOOL wtParseKeyName(char *value, int32_t *code) {
    char *name = wtTrim(value);
    if (name == NULL || name[0] == '\0') {
        return NO;
    }
    for (size_t i = 0; name[i] != '\0'; i++) {
        if (name[i] >= 'A' && name[i] <= 'Z') {
            name[i] = (char)(name[i] - 'A' + 'a');
        }
    }
    if (strcmp(name, "none") == 0 || strcmp(name, "off") == 0 ||
        strcmp(name, "disable") == 0) {
        *code = -1;
        return YES;
    }
    for (size_t i = 0; i < sizeof(kKeyNames) / sizeof(kKeyNames[0]); i++) {
        if (strcmp(name, kKeyNames[i].name) == 0) {
            *code = kKeyNames[i].code;
            return YES;
        }
    }
    char *end = NULL;
    long parsed = strtol(name, &end, 10);
    if (end != NULL && *end == '\0' && parsed >= 0 && parsed <= 127) {
        *code = (int32_t)parsed;
        return YES;
    }
    return NO;
}

static NSString *wtUserConfigPath(void) {
    const char *home = getenv("HOME");
    if (home == NULL || home[0] == '\0') {
        struct passwd *pw = getpwuid(getuid());
        home = pw != NULL ? pw->pw_dir : NULL;
    }
    if (home == NULL || home[0] == '\0') {
        return nil;
    }
    return [NSString stringWithFormat:@"%s/Library/Application Support/WeTypeSwitch/"
                                      @"WeTypeSwitch.conf",
                                      home];
}

static void wtLoadConfig(void) {
    gChineseKeyCode = 56;
    gEnglishKeyCode = 60;

    const char *override = getenv("WETYPESWITCH_CONFIG");
    NSString *path = nil;
    if (override != NULL && override[0] != '\0') {
        path = [NSString stringWithUTF8String:override];
    } else {
        NSString *userPath = wtUserConfigPath();
        if (userPath != nil &&
            [[NSFileManager defaultManager] fileExistsAtPath:userPath]) {
            path = userPath;
        } else {
            path = [[[NSBundle mainBundle] resourcePath]
                stringByAppendingPathComponent:@"WeTypeSwitch.conf"];
        }
    }

    FILE *file = path != nil ? fopen(path.fileSystemRepresentation, "r") : NULL;
    if (file == NULL) {
        wtLog(@"config unavailable; using left_shift=chinese right_shift=english");
        return;
    }

    char line[512];
    while (fgets(line, sizeof(line), file) != NULL) {
        char *comment = strpbrk(line, "#;");
        if (comment != NULL) {
            *comment = '\0';
        }
        char *text = wtTrim(line);
        if (text == NULL || text[0] == '\0') {
            continue;
        }
        char *equals = strchr(text, '=');
        if (equals == NULL) {
            wtLog(@"config: ignored line: %s", text);
            continue;
        }
        *equals = '\0';
        char *key = wtTrim(text);
        char *value = wtTrim(equals + 1);
        int32_t code = -1;
        if (!wtParseKeyName(value, &code)) {
            wtLog(@"config: unknown key \"%s\"", value);
            continue;
        }
        if (strcmp(key, "chinese") == 0) {
            gChineseKeyCode = code;
        } else if (strcmp(key, "english") == 0) {
            gEnglishKeyCode = code;
        } else {
            wtLog(@"config: unknown option \"%s\"", key);
        }
    }
    fclose(file);

    wtLog(@"config: %@ chinese=%d english=%d", path, gChineseKeyCode,
          gEnglishKeyCode);
}

static const struct segment_command_64 *wtSegmentForFileOffset(
    const struct mach_header_64 *header, uint32_t offset) {
    const struct load_command *command =
        (const struct load_command *)((const char *)header + sizeof(*header));
    for (uint32_t i = 0; i < header->ncmds; i++) {
        if (command->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *segment =
                (const struct segment_command_64 *)command;
            if (offset >= segment->fileoff &&
                offset < segment->fileoff + segment->filesize) {
                return segment;
            }
        }
        command =
            (const struct load_command *)((const char *)command + command->cmdsize);
    }
    return NULL;
}

static uint64_t wtTextVMAddress(const struct mach_header_64 *header) {
    const struct load_command *command =
        (const struct load_command *)((const char *)header + sizeof(*header));
    for (uint32_t i = 0; i < header->ncmds; i++) {
        if (command->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *segment =
                (const struct segment_command_64 *)command;
            if (strcmp(segment->segname, "__TEXT") == 0) {
                return segment->vmaddr;
            }
        }
        command =
            (const struct load_command *)((const char *)command + command->cmdsize);
    }
    return 0;
}

static uintptr_t wtAddressForFileOffset(const struct mach_header_64 *header,
                                        uint32_t offset) {
    const struct segment_command_64 *segment =
        wtSegmentForFileOffset(header, offset);
    if (segment == NULL) {
        return 0;
    }
    uint64_t textVMAddress = wtTextVMAddress(header);
    if (textVMAddress == 0) {
        return 0;
    }
    return (uintptr_t)header + (segment->vmaddr - textVMAddress) +
           (offset - segment->fileoff);
}

static const struct mach_header_64 *wtMainImage(intptr_t *slide,
                                                const char **path) {
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const struct mach_header_64 *header =
            (const struct mach_header_64 *)_dyld_get_image_header(i);
        if (header != NULL && header->magic == MH_MAGIC_64 &&
            header->filetype == MH_EXECUTE) {
            if (slide != NULL) {
                *slide = _dyld_get_image_vmaddr_slide(i);
            }
            if (path != NULL) {
                *path = _dyld_get_image_name(i);
            }
            return header;
        }
    }
    return NULL;
}

static uintptr_t wtFindSymbolImpl(const char *name, BOOL prefix) {
    intptr_t slide = 0;
    const char *imageName = NULL;
    const struct mach_header_64 *header = wtMainImage(&slide, &imageName);
    wtLog(@"resolve %s%s main=%s header=%p magic=0x%x ncmds=%u slide=%ld",
          name, prefix ? "*" : "", imageName != NULL ? imageName : "(null)",
          header,
          header != NULL ? header->magic : 0,
          header != NULL ? header->ncmds : 0, (long)slide);
    if (header == NULL || header->magic != MH_MAGIC_64) {
        return 0;
    }

    const struct symtab_command *symtab = NULL;
    const struct load_command *command =
        (const struct load_command *)((const char *)header + sizeof(*header));
    for (uint32_t i = 0; i < header->ncmds; i++) {
        if (command->cmd == LC_SYMTAB) {
            symtab = (const struct symtab_command *)command;
            break;
        }
        command =
            (const struct load_command *)((const char *)command + command->cmdsize);
    }
    if (symtab == NULL) {
        wtLog(@"LC_SYMTAB missing");
        return 0;
    }

    wtLog(@"symtab symoff=%u nsyms=%u stroff=%u strsize=%u textvm=0x%llx",
          symtab->symoff, symtab->nsyms, symtab->stroff, symtab->strsize,
          (unsigned long long)wtTextVMAddress(header));
    const struct nlist_64 *symbols =
        (const struct nlist_64 *)wtAddressForFileOffset(header, symtab->symoff);
    const char *strings =
        (const char *)wtAddressForFileOffset(header, symtab->stroff);
    if (symbols == NULL || strings == NULL) {
        wtLog(@"symtab mapping failed symbols=%p strings=%p", symbols, strings);
        return 0;
    }

    for (uint32_t i = 0; i < symtab->nsyms; i++) {
        uint32_t index = symbols[i].n_un.n_strx;
        if (index == 0 || index >= symtab->strsize) {
            continue;
        }
        const char *candidate = strings + index;
        BOOL match =
            prefix ? strncmp(candidate, name, strlen(name)) == 0
                   : strcmp(candidate, name) == 0;
        if (match) {
            wtLog(@"found %s at 0x%llx", name,
                  (unsigned long long)(symbols[i].n_value + slide));
            return (uintptr_t)(symbols[i].n_value + slide);
        }
    }
    wtLog(@"symbol not found");
    return 0;
}

static uintptr_t wtFindSymbol(const char *name) {
    return wtFindSymbolImpl(name, NO);
}

static uintptr_t wtFindSymbolPrefix(const char *prefix) {
    return wtFindSymbolImpl(prefix, YES);
}

static BOOL wtReadASCIIMode(BOOL *ascii) {
    if (gSettingAddress == 0 || gASCIIOffset == 0 || ascii == NULL) {
        return NO;
    }

    void *rawSetting = *(void **)gSettingAddress;
    id setting = (__bridge id)rawSetting;
    if (setting == nil) {
        return NO;
    }

    const char *className = object_getClassName(setting);
    if (className == NULL || strstr(className, "GlobalSetting") == NULL) {
        return NO;
    }

    *ascii = *(BOOL *)((char *)(__bridge void *)setting + gASCIIOffset);
    return YES;
}

static void wtCommitComposition(id controller, id client) {
    SEL selector = @selector(commitComposition:);
    if (controller == nil || ![controller respondsToSelector:selector]) {
        return;
    }
    typedef void (*WTSendObject)(id, SEL, id);
    ((WTSendObject)objc_msgSend)(controller, selector, client);
}

static BOOL wtToggleMode(id controller, id client) {
    wtCommitComposition(controller, client);
    SEL selector = @selector(changeInputMode);
    id target = controller;
    if (target == nil || ![target respondsToSelector:selector]) {
        target = [NSApp delegate];
    }
    if (target == nil || ![target respondsToSelector:selector]) {
        return NO;
    }
    typedef void (*WTSendVoid)(id, SEL);
    ((WTSendVoid)objc_msgSend)(target, selector);
    return YES;
}

static void wtWriteState(BOOL ascii) {
    if (gStatePath[0] == '\0') {
        return;
    }
    if ((int)ascii == gStateASCII) {
        return;
    }
    char temporary[PATH_MAX];
    snprintf(temporary, sizeof(temporary), "%s.tmp", gStatePath);
    FILE *file = fopen(temporary, "w");
    if (file == NULL) {
        return;
    }
    fprintf(file, "%s\n", ascii ? "english" : "chinese");
    fclose(file);
    if (rename(temporary, gStatePath) == 0) {
        gStateASCII = (int)ascii;
    } else {
        unlink(temporary);
    }
}

static void wtApplyExternalMode(BOOL ascii) {
    BOOL current = NO;
    if (!wtReadASCIIMode(&current)) {
        wtLog(@"command: cannot read current mode");
        return;
    }
    if (current == ascii) {
        wtLog(@"command: already %s", ascii ? "english" : "chinese");
        wtWriteState(ascii);
        return;
    }
    BOOL toggled = wtToggleMode(gLastController, nil);
    BOOL final = NO;
    BOOL haveFinal = wtReadASCIIMode(&final);
    if (haveFinal) {
        wtWriteState(final);
    }
    wtLog(@"command: target=%d toggled=%d final=%d", ascii, toggled,
          haveFinal ? final : -1);
}

static void wtHandleCommandFile(void) {
    if (gCommandPath[0] == '\0') {
        return;
    }
    FILE *file = fopen(gCommandPath, "r");
    if (file == NULL) {
        return;
    }
    char buffer[32] = {0};
    char *line = fgets(buffer, sizeof(buffer), file);
    fclose(file);
    if (line == NULL) {
        return;
    }
    char *value = wtTrim(buffer);
    for (char *p = value; *p != '\0'; p++) {
        if (*p >= 'A' && *p <= 'Z') {
            *p = (char)(*p - 'A' + 'a');
        }
    }
    if (strcmp(value, "english") == 0 || strcmp(value, "en") == 0 ||
        strcmp(value, "1") == 0) {
        wtApplyExternalMode(YES);
    } else if (strcmp(value, "chinese") == 0 || strcmp(value, "zh") == 0 ||
               strcmp(value, "0") == 0) {
        wtApplyExternalMode(NO);
    } else {
        wtLog(@"command: unknown \"%s\"", value);
    }
}

static void wtStartCommandWatcher(void) {
    if (gCommandSource != NULL) {
        return;
    }
    const char *home = getenv("HOME");
    if (home == NULL || home[0] == '\0') {
        struct passwd *pw = getpwuid(getuid());
        home = pw != NULL ? pw->pw_dir : NULL;
    }
    if (home == NULL || home[0] == '\0') {
        return;
    }
    char directory[PATH_MAX];
    char library[PATH_MAX];
    char support[PATH_MAX];
    snprintf(library, sizeof(library), "%s/Library", home);
    mkdir(library, 0755);
    snprintf(support, sizeof(support), "%s/Library/Application Support", home);
    mkdir(support, 0755);
    snprintf(directory, sizeof(directory),
             "%s/Library/Application Support/WeTypeSwitch", home);
    mkdir(directory, 0755);
    snprintf(gCommandPath, sizeof(gCommandPath), "%s/command", directory);
    char stateDirectory[PATH_MAX];
    snprintf(stateDirectory, sizeof(stateDirectory), "%s/state", directory);
    mkdir(stateDirectory, 0755);
    snprintf(gStatePath, sizeof(gStatePath), "%s/mode", stateDirectory);

    int descriptor = open(directory, O_EVTONLY);
    if (descriptor < 0) {
        wtLog(@"command: watch unavailable");
        return;
    }
    dispatch_source_t source = dispatch_source_create(
        DISPATCH_SOURCE_TYPE_VNODE, (uintptr_t)descriptor,
        DISPATCH_VNODE_WRITE | DISPATCH_VNODE_EXTEND | DISPATCH_VNODE_RENAME |
            DISPATCH_VNODE_DELETE,
        dispatch_get_main_queue());
    if (source == NULL) {
        close(descriptor);
        return;
    }
    dispatch_source_set_event_handler(source, ^{
        wtHandleCommandFile();
    });
    dispatch_source_set_cancel_handler(source, ^{
        close(descriptor);
    });
    dispatch_resume(source);
    gCommandSource = source;
    wtLog(@"command: watching %s", gCommandPath);

    BOOL current = NO;
    if (wtReadASCIIMode(&current)) {
        wtWriteState(current);
    }
}

typedef void (__attribute__((swiftcall)) *WTShowInputModeTipsFn)(
    uintptr_t sessionID, uint8_t type, uint8_t isASCIIMode);

typedef void *(*WTWeakLoadStrongFn)(void *storage);
typedef void (*WTSwiftReleaseFn)(void *object);
typedef CGRect (*WTCursorRectFn)(uintptr_t sessionID);

static BOOL wtShowInputModeTip(id controller, BOOL ascii) {
    if (gShowInputModeTips == 0 || gSessionOffset < 0 ||
        gSessionIDOffset < 0) {
        return NO;
    }

    /*
     * InputController._session is a Swift weak reference, so the field holds
     * a side-table pointer rather than the InputSession itself.  Reading it
     * directly yields a bogus sessionID and Windows.cursorRect() then returns
     * (0,0), which makes Toast.showInputModeTips() bail out before drawing.
     */
    void *storage = (char *)(__bridge void *)controller + gSessionOffset;
    void *raw = *(void **)storage;
    void *session = raw;
    BOOL retained = NO;
    if (raw != NULL && gWeakLoadStrong != NULL) {
        session = ((WTWeakLoadStrongFn)gWeakLoadStrong)(storage);
        retained = YES;
    }
    if (session == NULL) {
        wtLog(@"tipdiag storage=%p raw=%p session=null strong=%d", storage, raw,
              gWeakLoadStrong != NULL);
        return NO;
    }

    uintptr_t sessionID =
        *(uintptr_t *)((char *)session + gSessionIDOffset);
    int active = -1;
    if (gIsActiveOffset >= 0) {
        active = *(BOOL *)((char *)(__bridge void *)controller +
                           gIsActiveOffset)
                     ? 1
                     : 0;
    }
    CGRect rect = CGRectZero;
    if (gCursorRect != 0) {
        rect = ((WTCursorRectFn)gCursorRect)(sessionID);
    }
    wtLog(@"tipdiag storage=%p raw=%p session=%p sessionID=%llu "
          @"active=%d cursor=(%.1f,%.1f,%.1f,%.1f)",
          storage, raw, session, (unsigned long long)sessionID, active,
          rect.origin.x, rect.origin.y, rect.size.width, rect.size.height);
    if (retained && gSwiftRelease != NULL) {
        ((WTSwiftReleaseFn)gSwiftRelease)(session);
    }

    WTShowInputModeTipsFn show = (WTShowInputModeTipsFn)gShowInputModeTips;
    show(sessionID, 0, ascii ? 1 : 0);
    return YES;
}

static BOOL wtModifierMaskForKeyCode(int32_t keyCode,
                                    NSEventModifierFlags *mask) {
    switch (keyCode) {
        case 56:
        case 60:
            *mask = NSEventModifierFlagShift;
            return YES;
        case 58:
        case 61:
            *mask = NSEventModifierFlagOption;
            return YES;
        case 59:
        case 62:
            *mask = NSEventModifierFlagControl;
            return YES;
        case 55:
        case 54:
            *mask = NSEventModifierFlagCommand;
            return YES;
        case 57:
            *mask = NSEventModifierFlagCapsLock;
            return YES;
        case 63:
            *mask = NSEventModifierFlagFunction;
            return YES;
        default:
            return NO;
    }
}

static BOOL wtTargetForKeyCode(int32_t keyCode, BOOL *ascii) {
    if (keyCode == gChineseKeyCode) {
        *ascii = NO;
        return YES;
    }
    if (keyCode == gEnglishKeyCode) {
        *ascii = YES;
        return YES;
    }
    return NO;
}

static BOOL wtConfigKeyIsModifier(int32_t keyCode) {
    NSEventModifierFlags mask = 0;
    return wtModifierMaskForKeyCode(keyCode, &mask);
}

static BOOL wtHasShortcutModifier(NSEvent *event,
                                  NSEventModifierFlags ownMask) {
    NSEventModifierFlags shortcut =
        NSEventModifierFlagCommand | NSEventModifierFlagControl |
        NSEventModifierFlagOption;
    shortcut &= ~ownMask;
    return (event.modifierFlags & shortcut) != 0;
}

static BOOL wtHandleEvent(id self, SEL command, NSEvent *event, id client) {
    if (gOriginalHandleEvent == NULL) {
        return NO;
    }
    gLastController = self;
    BOOL (*original)(id, SEL, NSEvent *, id) =
        (BOOL (*)(id, SEL, NSEvent *, id))gOriginalHandleEvent;

    if (event != nil) {
        NSEventType type = event.type;
        if (type == NSEventTypeFlagsChanged) {
            int32_t keyCode = (int32_t)event.keyCode;
            NSEventModifierFlags ownMask = 0;
            NSEventModifierFlags mask = 0;
            BOOL ascii = NO;
            BOOL isTarget = wtTargetForKeyCode(keyCode, &ascii);
            if (wtModifierMaskForKeyCode(keyCode, &mask)) {
                ownMask = mask;
                if (isTarget && keyCode == 57) {
                    /*
                     * Caps Lock reports a flagsChanged on every press, with
                     * the flag toggling on/off.  Treat each event as one
                     * press instead of looking for a key release.
                     */
                    if (!wtHasShortcutModifier(event, ownMask)) {
                        gPendingValid = YES;
                        gPendingASCII = ascii;
                        gPendingKeyCode = keyCode;
                        gPendingTime =
                            [NSProcessInfo processInfo].systemUptime;
                    }
                } else if (isTarget) {
                    BOOL isDown =
                        (event.modifierFlags & ownMask) != 0;
                    if (isDown) {
                        gTriggerDown = YES;
                        gTriggerKeyCode = keyCode;
                        gTriggerModifierMask = ownMask;
                        gTriggerController = self;
                        gTriggerDownTime =
                            [NSProcessInfo processInfo].systemUptime;
                        gTriggerUsed =
                            wtHasShortcutModifier(event, ownMask);
                    } else {
                        NSTimeInterval now =
                            [NSProcessInfo processInfo].systemUptime;
                        if (gTriggerDown && !gTriggerUsed &&
                            gTriggerKeyCode == keyCode &&
                            gTriggerController == self &&
                            now - gTriggerDownTime <= WT_TRIGGER_MAX_HOLD &&
                            !wtHasShortcutModifier(event, ownMask)) {
                            gPendingValid = YES;
                            gPendingASCII = ascii;
                            gPendingKeyCode = keyCode;
                            gPendingTime = now;
                        }
                        gTriggerDown = NO;
                        gTriggerController = nil;
                    }
                } else if (gTriggerDown &&
                           wtHasShortcutModifier(event,
                                                 gTriggerModifierMask)) {
                    gTriggerUsed = YES;
                }
            }
        } else if (type == NSEventTypeKeyDown) {
            int32_t keyCode = (int32_t)event.keyCode;
            BOOL ascii = NO;
            BOOL isTarget = wtTargetForKeyCode(keyCode, &ascii) &&
                            !wtConfigKeyIsModifier(keyCode);
            if (isTarget && !event.isARepeat &&
                !wtHasShortcutModifier(event, 0)) {
                gPendingValid = YES;
                gPendingASCII = ascii;
                gPendingKeyCode = keyCode;
                gPendingTime = [NSProcessInfo processInfo].systemUptime;
            } else {
                gPendingValid = NO;
            }
            if (gTriggerDown) {
                gTriggerUsed = YES;
            }
        } else if (type == NSEventTypeLeftMouseDown ||
                   type == NSEventTypeRightMouseDown ||
                   type == NSEventTypeOtherMouseDown) {
            if (gTriggerDown) {
                gTriggerUsed = YES;
            }
            gPendingValid = NO;
        }
    }

    BOOL before = NO;
    BOOL haveBefore = wtReadASCIIMode(&before);
    BOOL result = original(self, command, event, client);

    if (gPendingValid) {
        NSTimeInterval now = [NSProcessInfo processInfo].systemUptime;
        if (now - gPendingTime <= 0.5) {
            BOOL after = NO;
            BOOL haveAfter = wtReadASCIIMode(&after);
            BOOL tipASCII = haveAfter ? after : gPendingASCII;
            BOOL haveFinal = NO;
            BOOL final = NO;
            BOOL toggled = NO;
            if (haveAfter && after != gPendingASCII) {
                toggled = wtToggleMode(self, client);
                haveFinal = wtReadASCIIMode(&final);
                if (haveFinal) {
                    tipASCII = final;
                    wtWriteState(final);
                }
                wtLog(@"key key=%d target=%d before=%d after=%d toggled=%d "
                      @"final=%d",
                      gPendingKeyCode, gPendingASCII, haveBefore ? before : -1,
                      after, toggled, haveFinal ? final : -1);
            } else {
                wtLog(@"key key=%d target=%d before=%d after=%d already",
                      gPendingKeyCode, gPendingASCII, haveBefore ? before : -1,
                      haveAfter ? after : -1);
                if (haveAfter) {
                    wtWriteState(after);
                }
            }
            BOOL tipShown = wtShowInputModeTip(self, tipASCII);
            wtLog(@"tip key=%d ascii=%d shown=%d", gPendingKeyCode, tipASCII,
                  tipShown);
        }
        gPendingValid = NO;
    } else {
        BOOL after = NO;
        if (wtReadASCIIMode(&after)) {
            wtWriteState(after);
        }
    }

    return result;
}

static void wtSetup(void) {
    if (gSwizzled) {
        return;
    }

    wtOpenLog();
    wtLoadConfig();

    NSDictionary *info = [[NSBundle mainBundle] infoDictionary];
    wtLog(@"=== WeTypeSwitch load version=%@ build=%@ ===",
          info[@"CFBundleShortVersionString"], info[@"CFBundleVersion"]);

    gSettingAddress = wtFindSymbol(kSettingSymbol);
    uintptr_t offsetAddress = wtFindSymbol(kASCIIOffsetSymbol);
    if (offsetAddress != 0) {
        gASCIIOffset = *(uint32_t *)offsetAddress;
    }

    wtLog(@"setting=%p asciiOffset=%u", (void *)gSettingAddress, gASCIIOffset);
    if (gSettingAddress == 0 || gASCIIOffset == 0) {
        wtLog(@"symbol resolution failed; disabled");
        return;
    }

    Class controllerClass = NSClassFromString(@(kInputControllerClass));
    if (controllerClass == Nil) {
        controllerClass = objc_getClass(kInputControllerClass);
    }
    if (controllerClass == Nil) {
        wtLog(@"InputController class not found; disabled");
        return;
    }

    SEL selector = @selector(handleEvent:client:);
    Method method = class_getInstanceMethod(controllerClass, selector);
    if (method == NULL) {
        wtLog(@"handleEvent:client: not found; disabled");
        return;
    }

    gShowInputModeTips = wtFindSymbol(kShowInputModeTipsSymbol);
    if (gShowInputModeTips == 0) {
        gShowInputModeTips = wtFindSymbolPrefix(kShowInputModeTipsPrefix);
    }

    uintptr_t sessionOffsetAddress = wtFindSymbolPrefix(kSessionOffsetPrefix);
    uintptr_t sessionIDOffsetAddress = wtFindSymbol(kSessionIDOffsetSymbol);
    if (sessionOffsetAddress != 0) {
        gSessionOffset = *(uint32_t *)sessionOffsetAddress;
    }
    if (sessionIDOffsetAddress != 0) {
        gSessionIDOffset = *(uint32_t *)sessionIDOffsetAddress;
    }
    gCursorRect = wtFindSymbol(kCursorRectSymbol);
    uintptr_t isActiveOffsetAddress = wtFindSymbol(kIsActiveOffsetSymbol);
    if (isActiveOffsetAddress != 0) {
        gIsActiveOffset = *(uint32_t *)isActiveOffsetAddress;
    }
    gWeakLoadStrong = dlsym(RTLD_DEFAULT, "swift_weakLoadStrong");
    gSwiftRelease = dlsym(RTLD_DEFAULT, "swift_release");
    wtLog(@"tip=%p sessionOffset=%ld sessionIDOffset=%ld",
          (void *)gShowInputModeTips, (long)gSessionOffset,
          (long)gSessionIDOffset);
    wtLog(@"tipdiag isActiveOffset=%ld cursorRect=%p weakLoadStrong=%p "
          @"swiftRelease=%p",
          (long)gIsActiveOffset, (void *)gCursorRect, gWeakLoadStrong,
          gSwiftRelease);
    if (gShowInputModeTips == 0 || gSessionOffset < 0 ||
        gSessionIDOffset < 0) {
        wtLog(@"input-mode tips unavailable; switching continues without tips");
    }

    gOriginalHandleEvent = method_getImplementation(method);
    method_setImplementation(method, (IMP)wtHandleEvent);
    gSwizzled = YES;

    wtLog(@"swizzled %@", NSStringFromClass(controllerClass));
    wtStartCommandWatcher();
}

__attribute__((constructor)) static void wtInitialize(void) {
    wtSetup();
    if (gSwizzled) {
        return;
    }
    dispatch_after(
        dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)),
        dispatch_get_main_queue(), ^{
            wtSetup();
        });
}
