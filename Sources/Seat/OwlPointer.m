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

#import "OwlPointer.h"
#import <wayland-server.h>
#import "OwlServer.h"
#import "OwlSurface.h"
#import "OwlBuffer.h"
#import "OwlZwpRelativePointerManagerV1.h"


@implementation OwlPointer

static NSMutableArray *pointers;
static unsigned long cursor_stamp;

+ (void) initialize {
    if (pointers == nil) {
        pointers = [[NSMutableArray alloc] initWithCapacity: 1];
    }
}

+ (OwlPointer *) pointerForClient: (struct wl_client *) client {
    for (OwlPointer *pointer in pointers) {
        struct wl_resource *resource = pointer->_resource;
        if (client == wl_resource_get_client(resource)) {
            return pointer;
        }
    }
    return nil;
}

+ (void) notifyCursorSurfaceCommit: (struct wl_resource *) surfaceResource {
    /* Check if any pointer is using this surface as cursor */
    NSUInteger i, count = [pointers count];
    for (i = 0; i < count; i++) {
        OwlPointer *pointer = [pointers objectAtIndex: i];
        if (pointer->_cursorSurface == surfaceResource) {
            [pointer updateCursorFromSurface];
            [pointer applyCursor];
        }
    }
}

static void cursor_surface_destroy_notify(struct wl_listener *listener, void *data) {
    /* Get the OwlPointer from the listener using container_of pattern */
    OwlPointer *self = nil;
    for (OwlPointer *pointer in pointers) {
        if (&pointer->_cursorSurfaceDestroyListener == listener) {
            self = pointer;
            break;
        }
    }
    if (self == nil) {
        return;
    }

    /* Clear the cursor surface since it's being destroyed */
    self->_cursorSurface = NULL;
    wl_list_remove(&self->_cursorSurfaceDestroyListener.link);
    wl_list_init(&self->_cursorSurfaceDestroyListener.link);
}

- (void) updateCursorFromSurface {
    [_cursor release];
    _cursor = nil;

    if (_cursorSurface == NULL) {
        /* Hide cursor - use invisible cursor */
        NSImage *emptyImage = [[NSImage alloc] initWithSize: NSMakeSize(1, 1)];
        _cursor = [[NSCursor alloc] initWithImage: emptyImage
                                          hotSpot: NSZeroPoint];
        [emptyImage release];
        return;
    }

    /* Get the cursor surface */
    OwlSurface *surface = wl_resource_get_user_data(_cursorSurface);
    if (surface == nil) {
        _cursor = [[NSCursor arrowCursor] retain];
        return;
    }

    /* Get cursor image from the surface */
    NSImage *cursorImage = [surface createCursorImage];
    if (cursorImage == nil) {
        /* No buffer yet, use default arrow */
        _cursor = [[NSCursor arrowCursor] retain];
        return;
    }

    /* Create cursor with hotspot */
    NSPoint hotspot = NSMakePoint(_hotspotX, _hotspotY);
    _cursor = [[NSCursor alloc] initWithImage: cursorImage hotSpot: hotspot];
    [cursorImage release];
}

// A client may hold several wl_pointers (e.g. a toolkit and
// libdecor on one connection); every one of them gets every event.
- (NSArray *) clientPointers {
    struct wl_client *client = wl_resource_get_client(_resource);
    NSMutableArray *result = [NSMutableArray arrayWithCapacity: 1];
    for (OwlPointer *pointer in pointers) {
        if (wl_resource_get_client(pointer->_resource) == client) {
            [result addObject: pointer];
        }
    }
    return result;
}

- (void) applyCursor {
    // The cursor is per-seat: whichever of the client's pointers set
    // it last wins.
    OwlPointer *owner = self;
    for (OwlPointer *pointer in [self clientPointers]) {
        if (pointer->_cursorStamp > owner->_cursorStamp) {
            owner = pointer;
        }
    }
    if (owner->_cursor != nil) {
        [owner->_cursor set];
    } else {
        [[NSCursor arrowCursor] set];
    }
}

// Used by wp_cursor_shape_device_v1.set_shape to switch to a named
// system cursor. Detaches any cursor surface exactly as the
// surface_resource == NULL branch of pointer_set_cursor does, then
// takes ownership of the given cursor.
- (void) setNamedCursor: (NSCursor *) cursor {
    if (_cursorSurface != NULL) {
        wl_list_remove(&_cursorSurfaceDestroyListener.link);
        wl_list_init(&_cursorSurfaceDestroyListener.link);
        _cursorSurface = NULL;
    }

    [_cursor release];
    _cursor = [cursor retain];
    _cursorStamp = ++cursor_stamp;

    [self applyCursor];
}

static void pointer_set_cursor(
    struct wl_client *client,
    struct wl_resource *resource,
    uint32_t serial,
    struct wl_resource *surface_resource,
    int32_t hotspot_x,
    int32_t hotspot_y
) {
    OwlPointer *self = wl_resource_get_user_data(resource);

    /* Remove listener from old cursor surface if any */
    if (self->_cursorSurface != NULL) {
        wl_list_remove(&self->_cursorSurfaceDestroyListener.link);
        wl_list_init(&self->_cursorSurfaceDestroyListener.link);
    }

    self->_cursorSurface = surface_resource;
    self->_hotspotX = hotspot_x;
    self->_hotspotY = hotspot_y;
    self->_cursorStamp = ++cursor_stamp;

    if (surface_resource == NULL) {
        /* Client wants to hide cursor */
        [self->_cursor release];
        self->_cursor = nil;

        /* Create invisible cursor */
        NSImage *emptyImage = [[NSImage alloc] initWithSize: NSMakeSize(1, 1)];
        self->_cursor = [[NSCursor alloc] initWithImage: emptyImage
                                                hotSpot: NSZeroPoint];
        [emptyImage release];
    } else {
        /* Add destroy listener to new cursor surface */
        wl_resource_add_destroy_listener(
            surface_resource,
            &self->_cursorSurfaceDestroyListener
        );
        /* Cursor will be updated when surface commits */
        [self updateCursorFromSurface];
    }

    [self applyCursor];
}

static void pointer_release_handler(
    struct wl_client *client,
    struct wl_resource *resource
) {
    wl_resource_destroy(resource);
}

static const struct wl_pointer_interface pointer_impl = {
    .set_cursor = pointer_set_cursor,
    .release = pointer_release_handler
};

static void pointer_destroy(struct wl_resource *resource) {
    OwlPointer *self = wl_resource_get_user_data(resource);
    [pointers removeObjectIdenticalTo: self];
    [self release];
}

- (void) dealloc {
    /* Remove destroy listener if still active */
    if (_cursorSurface != NULL) {
        wl_list_remove(&_cursorSurfaceDestroyListener.link);
    }
    [_cursor release];
    [super dealloc];
}

- (id) initWithResource: (struct wl_resource *) resource {
    _resource = resource;
    _cursorSurface = NULL;
    wl_list_init(&_cursorSurfaceDestroyListener.link);
    _cursorSurfaceDestroyListener.notify = cursor_surface_destroy_notify;
    [pointers addObject: self];
    wl_resource_set_implementation(
        resource,
        &pointer_impl,
        [self retain],
        pointer_destroy
    );
    return self;
}

- (struct wl_resource *) resource {
    return _resource;
}

// Since version 5 of wl_pointer, clients group the incoming
// events by frames, and expect a frame event to terminate each
// group; without it, they may defer processing indefinitely.
- (void) sendFrame {
    if (wl_resource_get_version(_resource) >= 5) {
        wl_pointer_send_frame(_resource);
    }
}

- (void) sendEnterSurface: (OwlSurface *) surface atPoint: (NSPoint) point {
    if ([surface resource] == NULL) {
        // The surface object outlived its resource (a misbehaving
        // client destroyed the wl_surface while its role was still
        // alive); there is nothing to reference in the event.
        return;
    }
    uint32_t serial = [[OwlServer sharedServer] nextSerial];
    for (OwlPointer *pointer in [self clientPointers]) {
        wl_pointer_send_enter(
            pointer->_resource,
            serial,
            [surface resource],
            wl_fixed_from_double(point.x),
            wl_fixed_from_double(point.y)
        );
        [pointer sendFrame];
    }

    /* Apply current cursor when entering a surface */
    [self applyCursor];
}

- (void) sendMotionAtPoint: (NSPoint) point {
    uint32_t time = [OwlServer timestamp];
    for (OwlPointer *pointer in [self clientPointers]) {
        wl_pointer_send_motion(
            pointer->_resource,
            time,
            wl_fixed_from_double(point.x),
            wl_fixed_from_double(point.y)
        );
        [pointer sendFrame];
    }
}

// Like -sendMotionAtPoint:, but with the Cocoa event's relative
// deltas, so that any zwp_relative_pointer_v1 of this client gets
// its relative_motion within the same pointer frame.
- (void) sendMotionAtPoint: (NSPoint) point
                    deltaX: (CGFloat) deltaX
                    deltaY: (CGFloat) deltaY
{
    [OwlZwpRelativePointerManagerV1
        sendRelativeMotionForClient: wl_resource_get_client(_resource)
                             deltaX: deltaX
                             deltaY: deltaY];
    [self sendMotionAtPoint: point];
}

// Relative motion with no absolute component: the locked-pointer
// case, where the spec forbids wl_pointer.motion but relative
// motion must keep flowing.
- (void) sendRelativeMotionDeltaX: (CGFloat) deltaX
                           deltaY: (CGFloat) deltaY
{
    if (deltaX == 0.0 && deltaY == 0.0) {
        return;
    }
    [OwlZwpRelativePointerManagerV1
        sendRelativeMotionForClient: wl_resource_get_client(_resource)
                             deltaX: deltaX
                             deltaY: deltaY];
    for (OwlPointer *pointer in [self clientPointers]) {
        [pointer sendFrame];
    }
}

- (void) sendLeaveSurface: (OwlSurface *) surface {
    if ([surface resource] == NULL) {
        // See -sendEnterSurface:atPoint:.
        return;
    }
    uint32_t serial = [[OwlServer sharedServer] nextSerial];
    for (OwlPointer *pointer in [self clientPointers]) {
        wl_pointer_send_leave(pointer->_resource, serial, [surface resource]);
        [pointer sendFrame];
    }
}

- (void) sendAxis: (enum wl_pointer_axis) axis
            value: (CGFloat) value
             time: (uint32_t) time
{
    // The axis value is expressed in surface-local coordinate
    // units; Cocoa gives us wheel deltas in lines. Scale by
    // roughly a line height so that scrolling feels right, and
    // let version 5+ clients know the exact detent count.
    if (wl_resource_get_version(_resource) >= 5) {
        int32_t discrete = (int32_t) (value > 0 ? value + 0.5 : value - 0.5);
        if (discrete != 0) {
            wl_pointer_send_axis_discrete(_resource, axis, discrete);
        }
    }
    wl_pointer_send_axis(
        _resource,
        time,
        axis,
        wl_fixed_from_double(value * 10.0)
    );
}

- (void) sendScrollByX: (CGFloat) deltaX byY: (CGFloat) deltaY {
    if (deltaX == 0.0 && deltaY == 0.0) {
        return;
    }

    uint32_t time = [OwlServer timestamp];
    for (OwlPointer *pointer in [self clientPointers]) {
        if (deltaX != 0.0) {
            [pointer sendAxis: WL_POINTER_AXIS_HORIZONTAL_SCROLL
                        value: deltaX
                         time: time];
        }
        if (deltaY != 0.0) {
            [pointer sendAxis: WL_POINTER_AXIS_VERTICAL_SCROLL
                        value: -deltaY
                         time: time];
        }
        [pointer sendFrame];
    }
}

- (void) sendButton: (uint32_t) button isPressed: (BOOL) isPressed {
    enum wl_pointer_button_state state = isPressed
        ? WL_POINTER_BUTTON_STATE_PRESSED
        : WL_POINTER_BUTTON_STATE_RELEASED;

    uint32_t serial = [[OwlServer sharedServer] nextSerial];
    uint32_t time = [OwlServer timestamp];
    for (OwlPointer *pointer in [self clientPointers]) {
        wl_pointer_send_button(pointer->_resource, serial, time, button, state);
        [pointer sendFrame];
    }
}

@end
