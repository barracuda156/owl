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

#import "OwlOrgKdeKwinServerDecorationManager.h"
#import "server-decoration.h"
#import <wayland-server.h>


#import "OwlSurface.h"


// The per-surface decoration object. Its mode lands on the
// OwlSurface, which may not have a role yet (GTK creates this
// before the xdg_toplevel), so the toplevel reads it from there.
@interface OwlOrgKdeKwinServerDecoration : NSObject {
@public
    struct wl_resource *_resource;
    struct wl_resource *_surfaceResource;
    struct wl_listener _surfaceDestroyListener;
}
@end

@implementation OwlOrgKdeKwinServerDecoration

static NSMutableArray *decorations;

+ (void) initialize {
    if (decorations == nil) {
        decorations = [[NSMutableArray alloc] initWithCapacity: 1];
    }
}

static void surface_destroy_notify(struct wl_listener *listener, void *data) {
    for (OwlOrgKdeKwinServerDecoration *decoration in decorations) {
        if (&decoration->_surfaceDestroyListener == listener) {
            decoration->_surfaceResource = NULL;
            wl_list_remove(&listener->link);
            wl_list_init(&listener->link);
            return;
        }
    }
}

- (void) applyMode: (uint32_t) mode {
    if (_surfaceResource != NULL) {
        OwlSurface *surface = wl_resource_get_user_data(_surfaceResource);
        [surface setDecorationMode:
            mode == ORG_KDE_KWIN_SERVER_DECORATION_MODE_SERVER
                ? OwlDecorationModeServer
                : OwlDecorationModeClient];
    }
    org_kde_kwin_server_decoration_send_mode(_resource, mode);
}

static void decoration_destroy(struct wl_resource *resource) {
    OwlOrgKdeKwinServerDecoration *self = wl_resource_get_user_data(resource);
    if (self->_surfaceResource != NULL) {
        wl_list_remove(&self->_surfaceDestroyListener.link);
    }
    [decorations removeObjectIdenticalTo: self];
    [self release];
}

static void decoration_release_handler(
    struct wl_client *client,
    struct wl_resource *resource
) {
    wl_resource_destroy(resource);
}

static void decoration_request_mode_handler(
    struct wl_client *client,
    struct wl_resource *resource,
    uint32_t mode
) {
    OwlOrgKdeKwinServerDecoration *self = wl_resource_get_user_data(resource);
    if (mode > ORG_KDE_KWIN_SERVER_DECORATION_MODE_SERVER) {
        mode = ORG_KDE_KWIN_SERVER_DECORATION_MODE_SERVER;
    }
    [self applyMode: mode];
}

static const struct org_kde_kwin_server_decoration_interface decoration_impl = {
    .release = decoration_release_handler,
    .request_mode = decoration_request_mode_handler
};

- (id) initWithResource: (struct wl_resource *) resource
        surfaceResource: (struct wl_resource *) surfaceResource
{
    _resource = resource;
    _surfaceResource = surfaceResource;
    _surfaceDestroyListener.notify = surface_destroy_notify;
    wl_resource_add_destroy_listener(surfaceResource, &_surfaceDestroyListener);
    [decorations addObject: self];
    wl_resource_set_implementation(
        resource,
        &decoration_impl,
        [self retain],
        decoration_destroy
    );
    // Until the client asks otherwise, the mode is our default.
    [self applyMode: ORG_KDE_KWIN_SERVER_DECORATION_MODE_SERVER];
    return self;
}

@end


@implementation OwlOrgKdeKwinServerDecorationManager

static NSMutableArray *managers;

+ (void) initialize {
    if (managers == nil) {
        managers = [[NSMutableArray alloc] initWithCapacity: 1];
    }
}

+ (BOOL) clientHasManager: (struct wl_client *) client {
    for (OwlOrgKdeKwinServerDecorationManager *manager in managers) {
        if (wl_resource_get_client(manager->_resource) == client) {
            return YES;
        }
    }
    return NO;
}

static void decoration_manager_create_handler(
    struct wl_client *client,
    struct wl_resource *resource,
    uint32_t id,
    struct wl_resource *surface_resource
) {
    struct wl_resource *decoration_resource = wl_resource_create(
        client,
        &org_kde_kwin_server_decoration_interface,
        wl_resource_get_version(resource),
        id
    );
    [[[OwlOrgKdeKwinServerDecoration alloc]
        initWithResource: decoration_resource
         surfaceResource: surface_resource] release];
}

static const struct org_kde_kwin_server_decoration_manager_interface
decoration_manager_impl = {
    .create = decoration_manager_create_handler
};

static void decoration_manager_destroy(struct wl_resource *resource) {
    OwlOrgKdeKwinServerDecorationManager *self =
        wl_resource_get_user_data(resource);
    [managers removeObjectIdenticalTo: self];
    [self release];
}

- (id) initWithResource: (struct wl_resource *) resource {
    _resource = resource;
    [managers addObject: self];
    wl_resource_set_implementation(
        resource,
        &decoration_manager_impl,
        [self retain],
        decoration_manager_destroy
    );

    // This is what makes GTK 3 pick server-side decorations: it
    // checks the default mode announced at bind time.
    org_kde_kwin_server_decoration_manager_send_default_mode(
        resource,
        ORG_KDE_KWIN_SERVER_DECORATION_MANAGER_MODE_SERVER
    );

    return self;
}

static void decoration_manager_bind(
    struct wl_client *client,
    void *data,
    uint32_t version,
    uint32_t id
) {
    struct wl_resource *resource = wl_resource_create(
        client,
        &org_kde_kwin_server_decoration_manager_interface,
        version,
        id
    );
    OwlOrgKdeKwinServerDecorationManager *manager =
        [OwlOrgKdeKwinServerDecorationManager alloc];
    [[manager initWithResource: resource] release];
}

+ (void) addGlobalToDisplay: (struct wl_display *) display {
    wl_global_create(
        display,
        &org_kde_kwin_server_decoration_manager_interface,
        1,
        NULL,
        decoration_manager_bind
    );
}

@end
