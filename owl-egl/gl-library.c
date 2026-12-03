/* This file is part of Owl.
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

/* libGL.1.dylib of owl-egl: the OpenGL library that goes with this EGL.
 *
 * A context made by owl-egl is a CGL context, so its GL is Apple's.
 * Clients that take GL entry points from eglGetProcAddress get that.
 * Clients that take them from "the" libGL do not: in a MacPorts prefix
 * libGL.1.dylib is Mesa's, which knows nothing of a CGL context
 * ("glGetString called without a rendering context"). libepoxy, and
 * with it GTK, resolves every OpenGL 1.0 to 1.2 function that way, and
 * so does anything linked with -lGL.
 *
 * This library has Mesa's leaf name and sits next to our libEGL, so
 * the DYLD_LIBRARY_PATH that selects owl-egl selects it too. It
 * re-exports Apple's OpenGL framework, except for the entry points
 * that the framebuffer-zero remapping (egl-fbzero.c) has to see, which
 * go to the same wrappers eglGetProcAddress hands out. Of GLX it has
 * only what libepoxy asks this library for when the context is not
 * a GLX one.
 *
 * There must never be a libGL.dylib (no ".1") in this directory: that
 * is the leaf name of Apple's own libGL inside the framework.
 */

#include <stddef.h>

#include <EGL/egl.h>
#include <OpenGL/gl.h>

typedef void (*bind_framebuffer_function)(GLenum, GLuint);
typedef void (*get_integerv_function)(GLenum, GLint *);

void glBindFramebuffer(GLenum target, GLuint framebuffer) {
    static bind_framebuffer_function function;

    if (function == NULL) {
        function = (bind_framebuffer_function)
            eglGetProcAddress("glBindFramebuffer");
    }
    function(target, framebuffer);
}

void glBindFramebufferEXT(GLenum target, GLuint framebuffer) {
    static bind_framebuffer_function function;

    if (function == NULL) {
        function = (bind_framebuffer_function)
            eglGetProcAddress("glBindFramebufferEXT");
    }
    function(target, framebuffer);
}

void glGetIntegerv(GLenum pname, GLint *params) {
    static get_integerv_function function;

    if (function == NULL) {
        function = (get_integerv_function)
            eglGetProcAddress("glGetIntegerv");
    }
    function(pname, params);
}

/* libepoxy, which opens this library as its GLX library too, asks it
 * whether a GLX context is current before it looks at EGL, and aborts
 * if the symbol is missing. There never is one. */
void *glXGetCurrentContext(void) {
    return NULL;
}
