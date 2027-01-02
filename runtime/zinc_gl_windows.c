/* opengl32 exports OpenGL 1.1. Load later entry points used by the Zinc
 * compatibility renderer only after the caller has made a context current.
 * Function addresses can differ between pixel formats and display drivers. */
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <GL/gl.h>
#include <GL/glext.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>

static PROC resolve_gl(HGLRC context, const char *name) {
    PROC proc = context ? wglGetProcAddress(name) : NULL;
    if ((uintptr_t)proc <= 3 || (intptr_t)proc == -1) {
        fprintf(stderr, "Zinc: OpenGL %s unavailable (%s).\n", name,
                context ? "check GPU driver and context version" : "no current WGL context");
        exit(EXIT_FAILURE);
    }
    return proc;
}

#define LOAD_GL(name, type)                                         \
    static _Thread_local HGLRC previous;                            \
    static _Thread_local PFNGL##type##PROC call;                    \
    HGLRC current = wglGetCurrentContext();                         \
    if (!call || current != previous) {                             \
        call = (PFNGL##type##PROC)resolve_gl(current, #name);        \
        previous = current;                                         \
    }

/* Zinc's extern declarations use int for operations with no return value. */
#define ZINC_GL_ACTION(name, type, params, args)                         \
    int APIENTRY name params { LOAD_GL(name, type) call args; return 0; }
#define ZINC_GL_QUERY(name, type, params, args)                          \
    int APIENTRY name params { LOAD_GL(name, type) return (int)call args; }

ZINC_GL_ACTION(glActiveTexture, ACTIVETEXTURE, (GLenum unit), (unit))
ZINC_GL_ACTION(glBlendEquation, BLENDEQUATION, (GLenum mode), (mode))
ZINC_GL_ACTION(glMultiTexCoord2d, MULTITEXCOORD2D, (GLenum unit, double s, double t), (unit, s, t))
ZINC_GL_ACTION(glMultiTexCoord3d, MULTITEXCOORD3D, (GLenum unit, double s, double t, double r), (unit, s, t, r))
ZINC_GL_ACTION(glTexImage3D, TEXIMAGE3D,
          (GLenum target, int level, int internal, int w, int h, int d, int border,
           GLenum format, GLenum type, const void *pixels),
          (target, level, internal, w, h, d, border, format, type, pixels))
ZINC_GL_ACTION(glTexSubImage3D, TEXSUBIMAGE3D,
          (GLenum target, int level, int x, int y, int z, int w, int h, int d,
           GLenum format, GLenum type, const void *pixels),
          (target, level, x, y, z, w, h, d, format, type, pixels))
ZINC_GL_ACTION(glGenerateMipmap, GENERATEMIPMAP, (GLenum target), (target))
ZINC_GL_ACTION(glGenFramebuffers, GENFRAMEBUFFERS, (int count, GLuint *ids), (count, ids))
ZINC_GL_ACTION(glBindFramebuffer, BINDFRAMEBUFFER, (GLenum target, GLuint id), (target, id))
ZINC_GL_ACTION(glFramebufferTexture2D, FRAMEBUFFERTEXTURE2D,
          (GLenum target, GLenum point, GLenum texture, GLuint id, int level),
          (target, point, texture, id, level))
ZINC_GL_QUERY(glCheckFramebufferStatus, CHECKFRAMEBUFFERSTATUS, (GLenum target), (target))
ZINC_GL_ACTION(glGenRenderbuffers, GENRENDERBUFFERS, (int count, GLuint *ids), (count, ids))
ZINC_GL_ACTION(glBindRenderbuffer, BINDRENDERBUFFER, (GLenum target, GLuint id), (target, id))
ZINC_GL_ACTION(glRenderbufferStorage, RENDERBUFFERSTORAGE,
          (GLenum target, GLenum format, int w, int h), (target, format, w, h))
ZINC_GL_ACTION(glFramebufferRenderbuffer, FRAMEBUFFERRENDERBUFFER,
          (GLenum target, GLenum point, GLenum buffer, GLuint id), (target, point, buffer, id))

ZINC_GL_QUERY(glCreateProgram, CREATEPROGRAM, (void), ())
ZINC_GL_QUERY(glCreateShader, CREATESHADER, (GLenum kind), (kind))
ZINC_GL_ACTION(glShaderSource, SHADERSOURCE,
          (GLuint id, int count, const GLchar *const *text, const int *lengths),
          (id, count, text, lengths))
ZINC_GL_ACTION(glCompileShader, COMPILESHADER, (GLuint id), (id))
ZINC_GL_ACTION(glAttachShader, ATTACHSHADER, (GLuint program, GLuint shader), (program, shader))
ZINC_GL_ACTION(glLinkProgram, LINKPROGRAM, (GLuint program), (program))
ZINC_GL_ACTION(glUseProgram, USEPROGRAM, (GLuint program), (program))
ZINC_GL_ACTION(glDeleteShader, DELETESHADER, (GLuint id), (id))
ZINC_GL_ACTION(glDeleteProgram, DELETEPROGRAM, (GLuint id), (id))
ZINC_GL_ACTION(glGetShaderiv, GETSHADERIV, (GLuint id, GLenum key, int *value), (id, key, value))
ZINC_GL_ACTION(glGetProgramiv, GETPROGRAMIV, (GLuint id, GLenum key, int *value), (id, key, value))
ZINC_GL_QUERY(glGetUniformLocation, GETUNIFORMLOCATION, (GLuint program, const GLchar *key), (program, key))
ZINC_GL_ACTION(glUniform1i, UNIFORM1I, (int location, int x), (location, x))
ZINC_GL_ACTION(glUniform2i, UNIFORM2I, (int location, int x, int y), (location, x, y))
