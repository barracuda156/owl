/* This file is part of Owl.
 *
 * Copyright © 2019-2021 Sergey Bugaev <bugaevc@gmail.com>
 *
 * Owl is free software: you can redistribute it and/or modify it
 * under the terms of the GNU General Public License as published
 * by the Free Software Foundation, either version 3 of the License,
 * or (at your option) any later version.
 *
 * Owl is distributed in the hope that it will be useful, but WITHOUT
 * ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
 * FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License
 * for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with Owl.  If not, see <http://www.gnu.org/licenses/>.
 */

#import "OwlSurface.h"
#import "OwlWindowWrapper.h"
#import <Cocoa/Cocoa.h>
#import <wayland-server.h>

@class OwlXdgSurface;

@interface OwlXdgToplevel : NSObject<OwlSurfaceRole, NSWindowDelegate> {
    struct wl_resource *_resource;
    OwlSurface *_surface;
    OwlXdgSurface *_xdgSurface;
    BOOL _configured;
    BOOL _activated, _fullscreen, _resizing, _maximized, _suspended;
    BOOL _destroying;
    OwlWindowWrapper *_window;
    // set_min_size / set_max_size are double-buffered (applied in
    // -update, at commit); a width or height of 0 means "no limit
    // on that axis" per spec.
    NSSize _minSize, _maxSize;
    // set_parent: unretained (cleared by a destroy listener on the
    // parent's resource, the same non-owning-pointer idiom used for
    // foreign resources elsewhere -- see OwlShmBuffer/
    // OwlZwpRelativePointerManagerV1). The NSWindow-level
    // addChildWindow is separate and re-applied at every -map.
    OwlXdgToplevel *_parent;
    struct wl_listener _parentDestroyListener;
    // The serial of the last configure that asked for a size, while
    // the client has not acked it yet: commits made before the ack
    // still carry the old size and must not resize the window.
    uint32_t _sizedConfigureSerial;
    BOOL _awaitingSizedAck;
    // Native title bar or not; decided at first map, then changed
    // only by an explicit decoration protocol request.
    BOOL _decorationDecided, _serverSideDecoration;
}

- (id) initWithResource: (struct wl_resource *) resource
                surface: (OwlSurface *) surface
             xdgSurface: (OwlXdgSurface *) xdgSurface;

- (void) sendConfigureWithSize: (NSSize) size;

- (OwlWindowWrapper *) windowWrapper;
- (OwlSurface *) surface;

// Both called from the static set_parent handler (before any
// ObjC method in this file is textually defined) as well as from
// -map; declared here so every call site sees the selector
// regardless of definition order.
- (void) attachToParent;
- (void) detachFromParent;

@end
