#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>

#include <stdint.h>
#include <stdio.h>
#include <string.h>

@interface MockGlobalSetting : NSObject {
@public
    uint8_t pad[48];
    BOOL isASCIIMode;
}
@end

@implementation MockGlobalSetting
@end

/*
 * Match the two Swift symbols that WeTypeSwitch resolves from LC_SYMTAB.
 * The asm labels include the Mach-O leading underscore exactly once.
 */
void *wtSettingSlot
    __asm("_$s6WeType1GV7settingAA13GlobalSettingCvpZ") = NULL;
uint32_t wtASCIIOffset
    __asm("_$s6WeType13GlobalSettingC11isASCIIModeSbvpWvd") = 56;
uint32_t wtSessionOffset
    __asm("_$s6WeType15InputControllerC8_session33_TESTvpWvd") = 56;
uint32_t wtSessionIDOffset
    __asm("_$s6WeType12InputSessionC9sessionIDSuvpWvd") = 16;

static MockGlobalSetting *gSetting = nil;
static BOOL gNativeToggle = NO;

@class _TtC6WeType12InputSession;

@interface _TtC6WeType12InputSession : NSObject {
@public
    uint8_t pad[8];
    uintptr_t sessionID;
}
@end

@implementation _TtC6WeType12InputSession
@end

@interface _TtC6WeType15InputController : NSObject {
@public
    uint8_t sessionPad[48];
    _TtC6WeType12InputSession *_session;
}
- (BOOL)handleEvent:(id)event client:(id)client;
- (void)changeInputMode;
- (void)commitComposition:(id)sender;
@end

@interface MockEvent : NSObject
@property(nonatomic) NSEventType type;
@property(nonatomic) unsigned short keyCode;
@property(nonatomic) NSEventModifierFlags modifierFlags;
@property(nonatomic) BOOL isARepeat;
@end

@implementation _TtC6WeType15InputController

- (BOOL)handleEvent:(id)event client:(id)client {
    NSEventType type = [(MockEvent *)event type];
    unsigned short keyCode = [(MockEvent *)event keyCode];
    NSEventModifierFlags flags = [(MockEvent *)event modifierFlags];
    if (gNativeToggle && type == NSEventTypeFlagsChanged &&
        (keyCode == 56 || keyCode == 60) &&
        (flags & NSEventModifierFlagShift) == 0) {
        gSetting->isASCIIMode ^= 1;
    }
    return YES;
}

static int gCommitCount = 0;

- (void)changeInputMode {
    gSetting->isASCIIMode ^= 1;
}

- (void)commitComposition:(id)sender {
    (void)sender;
    gCommitCount++;
}

@end

@implementation MockEvent
@end

static uintptr_t gTipSessionID = 0;
static uint8_t gTipType = 0;
static uint8_t gTipASCIIMode = 0;
static int gTipCount = 0;
static uintptr_t gCursorSessionID = 0;
static int gCursorCount = 0;

/*
 * The real patch resolves these Swift runtime functions at load time.  This
 * host is pure Objective-C, so provide stand-ins: the mock _session ivar is a
 * plain strong pointer, and the mock session is not refcounted by Swift.
 */
__attribute__((used))
void *swift_weakLoadStrong(void *storage) {
    return *(void **)storage;
}

__attribute__((used))
void swift_release(void *object) {
    (void)object;
}

__attribute__((used))
CGRect wtMockCursorRect(uintptr_t sessionID)
    __asm("_$s6WeType7WindowsV10cursorRectySo6CGRectVSuFZTf4nd_n");

CGRect wtMockCursorRect(uintptr_t sessionID) {
    gCursorSessionID = sessionID;
    gCursorCount++;
    return CGRectMake(100, 200, 1, 18);
}

__attribute__((swiftcall, used))
void wtMockShowInputModeTips(uintptr_t sessionID, uint8_t type,
                            uint8_t isASCIIMode)
    __asm("_$s6WeType5ToastC17showInputModeTips_4type11isASCIIModeySu_AC0efB0OSbtFZTf4nnnd_n");

void wtMockShowInputModeTips(uintptr_t sessionID, uint8_t type,
                             uint8_t isASCIIMode) {
    gTipSessionID = sessionID;
    gTipType = type;
    gTipASCIIMode = isASCIIMode;
    gTipCount++;
}

static int gFailures = 0;

static void expectTip(BOOL ascii, const char *name) {
    if (gTipCount != 1 || gTipSessionID != 0x1234 || gTipType != 0 ||
        gTipASCIIMode != (ascii ? 1 : 0) || gCursorCount != 1 ||
        gCursorSessionID != 0x1234) {
        fprintf(stderr,
                "FAIL tip %s: count=%d session=0x%lx type=%u ascii=%u "
                "cursorCount=%d cursorSession=0x%lx\n",
                name, gTipCount, (unsigned long)gTipSessionID, gTipType,
                gTipASCIIMode, gCursorCount,
                (unsigned long)gCursorSessionID);
        gFailures++;
    }
    gTipCount = 0;
    gCursorCount = 0;
}

static void expectNoTip(const char *name) {
    if (gTipCount != 0 || gCursorCount != 0) {
        fprintf(stderr, "FAIL tip %s: unexpected count=%d\n", name,
                gTipCount);
        gFailures++;
    }
}

static void expectMode(BOOL expected, const char *name) {
    BOOL actual = gSetting->isASCIIMode != 0;
    if (actual != expected) {
        fprintf(stderr, "FAIL %s: expected=%d actual=%d\n", name, expected,
                actual);
        gFailures++;
    } else {
        printf("ok %s: %d\n", name, actual);
    }
}

static MockEvent *flagsEvent(unsigned short keyCode, BOOL down) {
    MockEvent *event = [[MockEvent alloc] init];
    event.type = NSEventTypeFlagsChanged;
    event.keyCode = keyCode;
    event.modifierFlags = down ? NSEventModifierFlagShift : 0;
    return event;
}

static MockEvent *modifierEvent(unsigned short keyCode, BOOL down,
                                NSEventModifierFlags mask) {
    MockEvent *event = [[MockEvent alloc] init];
    event.type = NSEventTypeFlagsChanged;
    event.keyCode = keyCode;
    event.modifierFlags = down ? mask : 0;
    return event;
}

static MockEvent *keyEvent(unsigned short keyCode,
                           NSEventModifierFlags flags) {
    MockEvent *event = [[MockEvent alloc] init];
    event.type = NSEventTypeKeyDown;
    event.keyCode = keyCode;
    event.modifierFlags = flags;
    return event;
}

static void tap(_TtC6WeType15InputController *controller,
                unsigned short keyCode) {
    [controller handleEvent:flagsEvent(keyCode, YES) client:nil];
    [controller handleEvent:flagsEvent(keyCode, NO) client:nil];
}

static void tapModifier(_TtC6WeType15InputController *controller,
                        unsigned short keyCode,
                        NSEventModifierFlags mask) {
    [controller handleEvent:modifierEvent(keyCode, YES, mask) client:nil];
    [controller handleEvent:modifierEvent(keyCode, NO, mask) client:nil];
}

static void tapKeyCode(_TtC6WeType15InputController *controller,
                       unsigned short keyCode) {
    [controller handleEvent:keyEvent(keyCode, 0) client:nil];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        const char *mode = argc > 1 ? argv[1] : "default";
        gSetting = [[MockGlobalSetting alloc] init];
        wtSettingSlot = (__bridge void *)gSetting;
        Ivar modeIvar =
            class_getInstanceVariable([MockGlobalSetting class], "isASCIIMode");
        if (modeIvar == NULL || ivar_getOffset(modeIvar) != 56) {
            fprintf(stderr, "MockGlobalSetting.isASCIIMode is not at offset 56\n");
            return 1;
        }
        Ivar sessionIvar = class_getInstanceVariable(
            [_TtC6WeType15InputController class], "_session");
        Ivar sessionIDIvar = class_getInstanceVariable(
            [_TtC6WeType12InputSession class], "sessionID");
        if (sessionIvar == NULL || ivar_getOffset(sessionIvar) != 56 ||
            sessionIDIvar == NULL || ivar_getOffset(sessionIDIvar) != 16) {
            fprintf(stderr, "mock session ivar offsets are wrong\n");
            return 1;
        }
        _TtC6WeType12InputSession *session =
            [[_TtC6WeType12InputSession alloc] init];
        session->sessionID = 0x1234;
        _TtC6WeType15InputController *controller =
            [[_TtC6WeType15InputController alloc] init];
        controller->_session = session;

        if (strcmp(mode, "custom") == 0) {
            gNativeToggle = NO;
            gSetting->isASCIIMode = 0;
            tapModifier(controller, 61, NSEventModifierFlagOption);
            expectMode(YES, "custom: right option -> English");
            expectTip(YES, "custom: right option tip");
            tap(controller, 60);
            expectMode(YES, "custom: unbound right shift ignored");
            expectNoTip("custom: unbound right shift ignored tip");
            tapModifier(controller, 61, NSEventModifierFlagOption);
            expectMode(YES, "custom: right option stays English");
            expectTip(YES, "custom: right option repeats tip");
            if (gFailures != 0) {
                fprintf(stderr, "%d test(s) failed\n", gFailures);
                return 1;
            }
            printf("behavior(custom): OK\n");
            return 0;
        }

        if (strcmp(mode, "keydown") == 0) {
            gNativeToggle = NO;
            gSetting->isASCIIMode = 0;
            tapKeyCode(controller, 105);
            expectMode(YES, "keydown: F13 -> English");
            expectTip(YES, "keydown: F13 tip");
            tapKeyCode(controller, 105);
            expectMode(YES, "keydown: F13 stays English");
            expectTip(YES, "keydown: F13 repeats tip");
            tap(controller, 56);
            expectMode(NO, "keydown: left shift still Chinese");
            expectTip(NO, "keydown: left shift tip");
            if (gFailures != 0) {
                fprintf(stderr, "%d test(s) failed\n", gFailures);
                return 1;
            }
            printf("behavior(keydown): OK\n");
            return 0;
        }

        if (strcmp(mode, "command") == 0) {
            gNativeToggle = NO;
            gSetting->isASCIIMode = 0;
            [controller handleEvent:keyEvent(0, 0) client:nil];
            NSString *home =
                [[NSProcessInfo processInfo] environment][@"HOME"];
            NSString *directory = [home
                stringByAppendingPathComponent:
                    @"Library/Application Support/WeTypeSwitch"];
            [[NSFileManager defaultManager] createDirectoryAtPath:directory
                                     withIntermediateDirectories:YES
                                                      attributes:nil
                                                           error:NULL];
            NSString *path =
                [directory stringByAppendingPathComponent:@"command"];
            NSString *statePath =
                [directory stringByAppendingPathComponent:@"state/mode"];
            [@"english\n" writeToFile:path
                          atomically:YES
                            encoding:NSUTF8StringEncoding
                               error:NULL];
            [[NSRunLoop currentRunLoop]
                runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.8]];
            expectMode(YES, "command: english");
            NSString *state =
                [NSString stringWithContentsOfFile:statePath
                                          encoding:NSUTF8StringEncoding
                                             error:NULL];
            if (![state isEqualToString:@"english\n"]) {
                fprintf(stderr, "FAIL state after english: got %s\n",
                        state ? [state UTF8String] : "(null)");
                gFailures++;
            } else {
                printf("ok state after english: english\n");
            }
            [@"chinese\n" writeToFile:path
                          atomically:YES
                            encoding:NSUTF8StringEncoding
                               error:NULL];
            [[NSRunLoop currentRunLoop]
                runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.8]];
            expectMode(NO, "command: chinese");
            state = [NSString stringWithContentsOfFile:statePath
                                              encoding:NSUTF8StringEncoding
                                                 error:NULL];
            if (![state isEqualToString:@"chinese\n"]) {
                fprintf(stderr, "FAIL state after chinese: got %s\n",
                        state ? [state UTF8String] : "(null)");
                gFailures++;
            } else {
                printf("ok state after chinese: chinese\n");
            }
            if (gFailures != 0) {
                fprintf(stderr, "%d test(s) failed\n", gFailures);
                return 1;
            }
            printf("behavior(command): OK\n");
            return 0;
        }

        gNativeToggle = NO;
        gSetting->isASCIIMode = 0;
        gCommitCount = 0;
        tap(controller, 60);
        expectMode(YES, "right shift to English");
        expectTip(YES, "right shift to English");
        if (gCommitCount != 1) {
            fprintf(stderr,
                    "FAIL commitComposition on mode switch: expected=1 "
                    "actual=%d\n",
                    gCommitCount);
            gFailures++;
        } else {
            printf("ok commitComposition on mode switch: %d\n", gCommitCount);
        }
        tap(controller, 60);
        expectMode(YES, "right shift stays English");
        expectTip(YES, "right shift repeats tip");
        tap(controller, 56);
        expectMode(NO, "left shift to Chinese");
        expectTip(NO, "left shift to Chinese");
        tap(controller, 56);
        expectMode(NO, "left shift stays Chinese");
        expectTip(NO, "left shift repeats tip");

        gNativeToggle = YES;
        gSetting->isASCIIMode = 0;
        tap(controller, 56);
        expectMode(NO, "native toggle + left shift ends Chinese");
        expectTip(NO, "native toggle + left shift tip");
        gSetting->isASCIIMode = 0;
        tap(controller, 60);
        expectMode(YES, "native toggle + right shift ends English");
        expectTip(YES, "native toggle + right shift tip");

        gNativeToggle = NO;
        gSetting->isASCIIMode = 0;
        [controller handleEvent:flagsEvent(60, YES) client:nil];
        [controller handleEvent:keyEvent(0, NSEventModifierFlagShift) client:nil];
        [controller handleEvent:flagsEvent(60, NO) client:nil];
        expectMode(NO, "shift plus key does not switch");
        expectNoTip("shift plus key does not tip");

        gSetting->isASCIIMode = 0;
        [controller handleEvent:flagsEvent(60, YES) client:nil];
        MockEvent *mouseDown = [[MockEvent alloc] init];
        mouseDown.type = NSEventTypeLeftMouseDown;
        mouseDown.modifierFlags = NSEventModifierFlagShift;
        [controller handleEvent:mouseDown client:nil];
        [controller handleEvent:flagsEvent(60, NO) client:nil];
        expectMode(NO, "shift plus mouse click does not switch");
        expectNoTip("shift plus mouse click does not tip");

        gSetting->isASCIIMode = 0;
        [controller handleEvent:flagsEvent(56, YES) client:nil];
        [controller handleEvent:flagsEvent(55, NSEventModifierFlagShift |
                                                   NSEventModifierFlagCommand)
                              client:nil];
        [controller handleEvent:flagsEvent(56, NSEventModifierFlagCommand)
                              client:nil];
        expectMode(NO, "shift plus Command does not switch");
        expectNoTip("shift plus Command does not tip");

        gSetting->isASCIIMode = 0;
        _TtC6WeType15InputController *otherController =
            [[_TtC6WeType15InputController alloc] init];
        otherController->_session = session;
        [controller handleEvent:flagsEvent(60, YES) client:nil];
        [otherController handleEvent:flagsEvent(60, NO) client:nil];
        expectMode(NO, "cross-controller shift release does not switch");
        expectNoTip("cross-controller shift release does not tip");

        gSetting->isASCIIMode = 0;
        [controller handleEvent:flagsEvent(60, YES) client:nil];
        [NSThread sleepForTimeInterval:0.55];
        [controller handleEvent:flagsEvent(60, NO) client:nil];
        expectMode(NO, "long-held shift does not switch");
        expectNoTip("long-held shift does not tip");

        if (gFailures != 0) {
            fprintf(stderr, "%d test(s) failed\n", gFailures);
            return 1;
        }
        printf("behavior: OK\n");
    }
    return 0;
}
