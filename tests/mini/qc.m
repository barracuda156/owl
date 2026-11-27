/* qc: native Quartz helper for the owl harness (10.5+, any arch).
 * Run inside the Aqua session (see inses). Coordinates are global,
 * top-left origin, in points.
 *
 *   qc windows [OWNER]                 on-screen windows, one JSON per line
 *   qc waitwin OWNER [SECS]            wait until OWNER has a window
 *   qc waitgone OWNER [SECS]           wait until OWNER has no window
 *   qc shot OUT.png OWNER|ID|x,y,w,h|screen
 *   qc move X Y | down X Y [BTN] | up X Y [BTN] | click X Y [BTN] [COUNT]
 *   qc drag X1 Y1 X2 Y2 [STEPS] [BTN]  BTN: left right middle
 *   qc scroll DY [DX]
 *   qc key NAME|CODE [MODS]            MODS: shift,ctrl,alt,cmd
 *   qc type TEXT
 *   qc cursor | gamma | frontmost | activate PID
 */
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static void die(const char *msg) {
    fprintf(stderr, "qc: %s\n", msg);
    exit(1);
}

static void usleep_ms(int ms) {
    usleep((useconds_t) ms * 1000);
}

static NSArray *window_list(const char *owner) {
    CFArrayRef all = CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements,
        kCGNullWindowID);
    NSMutableArray *out = [NSMutableArray array];
    if (all == NULL) {
        return out;
    }
    for (NSDictionary *w in (NSArray *) all) {
        NSString *name = [w objectForKey: (id) kCGWindowOwnerName];
        if (owner != NULL && ![name isEqualToString: [NSString stringWithUTF8String: owner]]) {
            continue;
        }
        CGRect b;
        CGRectMakeWithDictionaryRepresentation(
            (CFDictionaryRef) [w objectForKey: (id) kCGWindowBounds], &b);
        if (b.size.width <= 1 || b.size.height <= 1) {
            continue;
        }
        [out addObject: w];
    }
    CFRelease(all);
    return out;
}

static void print_window(NSDictionary *w) {
    CGRect b;
    CGRectMakeWithDictionaryRepresentation(
        (CFDictionaryRef) [w objectForKey: (id) kCGWindowBounds], &b);
    NSString *title = [w objectForKey: (id) kCGWindowName];
    printf("{\"id\": %d, \"owner\": \"%s\", \"pid\": %d, \"title\": \"%s\", "
           "\"layer\": %d, \"alpha\": %.2f, \"x\": %d, \"y\": %d, \"w\": %d, \"h\": %d}\n",
           [[w objectForKey: (id) kCGWindowNumber] intValue],
           [[w objectForKey: (id) kCGWindowOwnerName] UTF8String],
           [[w objectForKey: (id) kCGWindowOwnerPID] intValue],
           title ? [title UTF8String] : "",
           [[w objectForKey: (id) kCGWindowLayer] intValue],
           [[w objectForKey: (id) kCGWindowAlpha] doubleValue],
           (int) b.origin.x, (int) b.origin.y, (int) b.size.width, (int) b.size.height);
}

static void save_png(CGImageRef img, const char *path) {
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(
        NULL, (const UInt8 *) path, strlen(path), false);
    CGImageDestinationRef dest = CGImageDestinationCreateWithURL(
        url, CFSTR("public.png"), 1, NULL);
    CFRelease(url);
    if (dest == NULL) {
        die("cannot create output file");
    }
    CGImageDestinationAddImage(dest, img, NULL);
    if (!CGImageDestinationFinalize(dest)) {
        die("cannot write png");
    }
    CFRelease(dest);
}

static void shot(const char *path, const char *what) {
    CGImageRef img = NULL;
    int x, y, w, h;
    if (strcmp(what, "screen") == 0) {
        img = CGWindowListCreateImage(CGRectInfinite, kCGWindowListOptionOnScreenOnly,
                                      kCGNullWindowID, kCGWindowImageDefault);
    } else if (sscanf(what, "%d,%d,%d,%d", &x, &y, &w, &h) == 4) {
        img = CGWindowListCreateImage(CGRectMake(x, y, w, h), kCGWindowListOptionOnScreenOnly,
                                      kCGNullWindowID, kCGWindowImageDefault);
    } else if (what[0] >= '0' && what[0] <= '9') {
        img = CGWindowListCreateImage(CGRectNull, kCGWindowListOptionIncludingWindow,
                                      (CGWindowID) atoi(what), kCGWindowImageBoundsIgnoreFraming);
    } else {
        NSArray *ws = window_list(what);
        if ([ws count] == 0) {
            die("no on-screen windows for that owner");
        }
        CGRect u = CGRectNull;
        for (NSDictionary *d in ws) {
            CGRect b;
            CGRectMakeWithDictionaryRepresentation(
                (CFDictionaryRef) [d objectForKey: (id) kCGWindowBounds], &b);
            u = CGRectUnion(u, b);
        }
        img = CGWindowListCreateImage(u, kCGWindowListOptionOnScreenOnly,
                                      kCGNullWindowID, kCGWindowImageDefault);
        printf("{\"origin\": [%d, %d], \"size\": [%d, %d]}\n",
               (int) u.origin.x, (int) u.origin.y, (int) u.size.width, (int) u.size.height);
    }
    if (img == NULL) {
        die("capture failed");
    }
    save_png(img, path);
    CGImageRelease(img);
}

static CGEventFlags current_flags;

static void post(CGEventRef ev) {
    CGEventPost(kCGHIDEventTap, ev);
    CFRelease(ev);
}

static void button_info(const char *name, CGMouseButton *b, CGEventType *down,
                        CGEventType *up, CGEventType *drag) {
    if (name == NULL || strcmp(name, "left") == 0) {
        *b = kCGMouseButtonLeft; *down = kCGEventLeftMouseDown;
        *up = kCGEventLeftMouseUp; *drag = kCGEventLeftMouseDragged;
    } else if (strcmp(name, "right") == 0) {
        *b = kCGMouseButtonRight; *down = kCGEventRightMouseDown;
        *up = kCGEventRightMouseUp; *drag = kCGEventRightMouseDragged;
    } else if (strcmp(name, "middle") == 0) {
        *b = kCGMouseButtonCenter; *down = kCGEventOtherMouseDown;
        *up = kCGEventOtherMouseUp; *drag = kCGEventOtherMouseDragged;
    } else {
        die("unknown button");
    }
}

static void mouse(const char *kind, double x, double y, const char *btn, int count) {
    CGMouseButton b; CGEventType down, up, drag, t;
    button_info(btn, &b, &down, &up, &drag);
    if (strcmp(kind, "move") == 0) t = kCGEventMouseMoved;
    else if (strcmp(kind, "down") == 0) t = down;
    else if (strcmp(kind, "up") == 0) t = up;
    else t = drag;
    CGEventRef ev = CGEventCreateMouseEvent(NULL, t, CGPointMake(x, y), b);
    if (t == down || t == up) {
        CGEventSetIntegerValueField(ev, kCGMouseEventClickState, count);
    }
    CGEventSetFlags(ev, current_flags);
    post(ev);
}

struct keyname { const char *name; CGKeyCode code; };
static const struct keyname keys[] = {
    {"a", 0}, {"s", 1}, {"d", 2}, {"f", 3}, {"h", 4}, {"g", 5}, {"z", 6}, {"x", 7},
    {"c", 8}, {"v", 9}, {"b", 11}, {"q", 12}, {"w", 13}, {"e", 14}, {"r", 15},
    {"y", 16}, {"t", 17}, {"1", 18}, {"2", 19}, {"3", 20}, {"4", 21}, {"6", 22},
    {"5", 23}, {"=", 24}, {"9", 25}, {"7", 26}, {"-", 27}, {"8", 28}, {"0", 29},
    {"]", 30}, {"o", 31}, {"u", 32}, {"[", 33}, {"i", 34}, {"p", 35}, {"l", 37},
    {"j", 38}, {"'", 39}, {"k", 40}, {";", 41}, {"\\", 42}, {",", 43}, {"/", 44},
    {"n", 45}, {"m", 46}, {".", 47}, {"`", 50}, {" ", 49},
    {"return", 36}, {"tab", 48}, {"space", 49}, {"delete", 51}, {"escape", 53},
    {"cmd", 55}, {"shift", 56}, {"capslock", 57}, {"alt", 58}, {"ctrl", 59},
    {"left", 123}, {"right", 124}, {"down", 125}, {"up", 126}, {"f1", 122},
    {"f2", 120}, {"f3", 99}, {"f4", 118}, {"home", 115}, {"end", 119},
    {"pageup", 116}, {"pagedown", 121}, {"fwddelete", 117}, {NULL, 0}
};
static const char *shifted_from = "!@#$%^&*()_+{}|:\"<>?~";
static const char *shifted_to   = "1234567890-=[]\\;',./`";

static int key_code(const char *name) {
    const struct keyname *k;
    for (k = keys; k->name; k++) {
        if (strcmp(k->name, name) == 0) {
            return k->code;
        }
    }
    if (name[0] >= '0' && name[0] <= '9' && name[1] != '\0') {
        return atoi(name);
    }
    return -1;
}

struct mod { const char *name; CGEventFlags flag; CGKeyCode code; };
static const struct mod mods[] = {
    {"shift", kCGEventFlagMaskShift, 56}, {"ctrl", kCGEventFlagMaskControl, 59},
    {"alt", kCGEventFlagMaskAlternate, 58}, {"cmd", kCGEventFlagMaskCommand, 55},
    {NULL, 0, 0}
};

static void key_event(CGKeyCode code, bool down) {
    CGEventRef ev = CGEventCreateKeyboardEvent(NULL, code, down);
    CGEventSetFlags(ev, current_flags);
    post(ev);
    usleep_ms(15);
}

static void key(int code, const char *modlist) {
    const struct mod *used[4];
    int n = 0, i;
    if (modlist != NULL) {
        char buf[64];
        strncpy(buf, modlist, sizeof buf - 1);
        buf[sizeof buf - 1] = '\0';
        char *tok = strtok(buf, ",");
        while (tok != NULL && n < 4) {
            const struct mod *m;
            for (m = mods; m->name; m++) {
                if (strcmp(m->name, tok) == 0) {
                    used[n++] = m;
                    break;
                }
            }
            if (m->name == NULL) {
                die("unknown modifier");
            }
            tok = strtok(NULL, ",");
        }
    }
    for (i = 0; i < n; i++) {
        current_flags |= used[i]->flag;
        key_event(used[i]->code, true);
    }
    key_event((CGKeyCode) code, true);
    key_event((CGKeyCode) code, false);
    for (i = n - 1; i >= 0; i--) {
        current_flags &= ~used[i]->flag;
        key_event(used[i]->code, false);
    }
}

static void type_text(const char *s) {
    for (; *s; s++) {
        char one[2] = { *s, '\0' };
        const char *p;
        if (*s == '\n') {
            key(36, NULL);
        } else if (*s >= 'A' && *s <= 'Z') {
            one[0] = (char) (*s - 'A' + 'a');
            key(key_code(one), "shift");
        } else if ((p = strchr(shifted_from, *s)) != NULL) {
            one[0] = shifted_to[p - shifted_from];
            key(key_code(one), "shift");
        } else {
            int c = key_code(one);
            if (c < 0) {
                die("cannot type that character");
            }
            key(c, NULL);
        }
        usleep_ms(20);
    }
}

int main(int argc, char **argv) {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    if (argc < 2) {
        die("usage: see source");
    }
    const char *cmd = argv[1];
    if (strcmp(cmd, "windows") == 0) {
        for (NSDictionary *w in window_list(argc > 2 ? argv[2] : NULL)) {
            print_window(w);
        }
    } else if (strcmp(cmd, "waitwin") == 0 || strcmp(cmd, "waitgone") == 0) {
        if (argc < 3) die("need OWNER");
        bool want = strcmp(cmd, "waitwin") == 0;
        double limit = argc > 3 ? atof(argv[3]) : 20.0, waited = 0;
        for (;;) {
            NSAutoreleasePool *p = [[NSAutoreleasePool alloc] init];
            NSArray *ws = window_list(argv[2]);
            if (([ws count] > 0) == want) {
                for (NSDictionary *w in ws) print_window(w);
                [p release];
                break;
            }
            [p release];
            if (waited >= limit) die(want ? "timed out waiting for window" : "timed out waiting for windows to go");
            usleep_ms(100);
            waited += 0.1;
        }
    } else if (strcmp(cmd, "shot") == 0) {
        if (argc < 4) die("shot OUT OWNER|ID|x,y,w,h|screen");
        shot(argv[2], argv[3]);
    } else if (strcmp(cmd, "move") == 0 || strcmp(cmd, "down") == 0 || strcmp(cmd, "up") == 0) {
        if (argc < 4) die("need X Y");
        mouse(cmd, atof(argv[2]), atof(argv[3]), argc > 4 ? argv[4] : NULL, 1);
    } else if (strcmp(cmd, "click") == 0) {
        if (argc < 4) die("need X Y");
        double x = atof(argv[2]), y = atof(argv[3]);
        const char *btn = argc > 4 ? argv[4] : NULL;
        int count = argc > 5 ? atoi(argv[5]) : 1, i;
        mouse("move", x, y, btn, 1);
        usleep_ms(40);
        for (i = 1; i <= count; i++) {
            mouse("down", x, y, btn, i);
            usleep_ms(30);
            mouse("up", x, y, btn, i);
            usleep_ms(40);
        }
    } else if (strcmp(cmd, "drag") == 0) {
        if (argc < 6) die("need X1 Y1 X2 Y2");
        double x1 = atof(argv[2]), y1 = atof(argv[3]), x2 = atof(argv[4]), y2 = atof(argv[5]);
        int steps = argc > 6 ? atoi(argv[6]) : 20, i;
        const char *btn = argc > 7 ? argv[7] : NULL;
        mouse("move", x1, y1, btn, 1);
        usleep_ms(40);
        mouse("down", x1, y1, btn, 1);
        usleep_ms(40);
        for (i = 1; i <= steps; i++) {
            mouse("drag", x1 + (x2 - x1) * i / steps, y1 + (y2 - y1) * i / steps, btn, 1);
            usleep_ms(15);
        }
        mouse("up", x2, y2, btn, 1);
    } else if (strcmp(cmd, "scroll") == 0) {
        if (argc < 3) die("need DY");
        int dy = atoi(argv[2]), dx = argc > 3 ? atoi(argv[3]) : 0;
        post(CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitLine, 2, dy, dx));
    } else if (strcmp(cmd, "key") == 0) {
        if (argc < 3) die("need key");
        int c = key_code(argv[2]);
        if (c < 0) die("unknown key");
        key(c, argc > 3 ? argv[3] : NULL);
    } else if (strcmp(cmd, "type") == 0) {
        if (argc < 3) die("need text");
        type_text(argv[2]);
    } else if (strcmp(cmd, "cursor") == 0) {
        CGEventRef ev = CGEventCreate(NULL);
        CGPoint p = CGEventGetLocation(ev);
        CFRelease(ev);
        printf("%d %d\n", (int) p.x, (int) p.y);
    } else if (strcmp(cmd, "gamma") == 0) {
        CGDirectDisplayID d = CGMainDisplayID();
        CGGammaValue r[1024], g[1024], b[1024];
        uint32_t n = 0;
        uint32_t cap = CGDisplayGammaTableCapacity(d);
        if (CGGetDisplayTransferByTable(d, 1024, r, g, b, &n) != kCGErrorSuccess || n == 0) {
            die("CGGetDisplayTransferByTable failed");
        }
        printf("{\"capacity\": %u, \"count\": %u, \"r\": [%.3f, %.3f, %.3f], "
               "\"g\": [%.3f, %.3f, %.3f], \"b\": [%.3f, %.3f, %.3f]}\n",
               cap, n, r[0], r[n / 2], r[n - 1], g[0], g[n / 2], g[n - 1],
               b[0], b[n / 2], b[n - 1]);
    } else if (strcmp(cmd, "frontmost") == 0) {
        NSDictionary *a = [[NSWorkspace sharedWorkspace] activeApplication];
        printf("{\"name\": \"%s\", \"pid\": %d}\n",
               [[a objectForKey: @"NSApplicationName"] UTF8String],
               [[a objectForKey: @"NSApplicationProcessIdentifier"] intValue]);
    } else if (strcmp(cmd, "activate") == 0) {
        if (argc < 3) die("need PID");
        Class cls = NSClassFromString(@"NSRunningApplication");
        if (cls == Nil) die("NSRunningApplication needs 10.6");
        id app = [cls runningApplicationWithProcessIdentifier: atoi(argv[2])];
        if (app == nil) die("no such app");
        [app activateWithOptions: 2];
    } else {
        die("unknown command");
    }
    [pool release];
    return 0;
}
