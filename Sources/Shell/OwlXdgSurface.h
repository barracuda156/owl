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
#import <Cocoa/Cocoa.h>
#import <wayland-server.h>

@interface OwlXdgSurface : NSObject {
    struct wl_resource *_resource;
    OwlSurface *_surface;
    BOOL _ackedAny;
    uint32_t _lastAckedSerial;
}

- (id) initWithResource: (struct wl_resource *) resource
                surface: (OwlSurface *) surface;

// Returns the serial of the xdg_surface.configure it sent.
- (uint32_t) sendConfigure;

// Whether the client has acked the configure with this serial (or
// a later one).
- (BOOL) hasAckedSerial: (uint32_t) serial;

- (OwlSurface *) surface;

@end
