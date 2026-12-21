package com.mealio.app;

import static android.opengl.EGL14.*;
import static android.opengl.GLES30.*;

import android.content.res.AssetManager;
import android.graphics.SurfaceTexture;
import android.opengl.EGLConfig;
import android.opengl.EGLContext;
import android.opengl.EGLDisplay;
import android.opengl.EGLSurface;
import android.view.Surface;

import java.io.DataInputStream;
import java.io.IOException;
import java.nio.Buffer;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;

/** One static mesh, one joint palette and one draw per frame. Confined to an EGL thread. */
final class MiloRenderer {
    private static final int ES3_BIT = 0x0040; // EGL_OPENGL_ES3_BIT_KHR
    private static final int JOINT_FLOATS = 42 * 12;
    private static final int STRIDE = 11 * Float.BYTES;

    private EGLDisplay display = EGL_NO_DISPLAY;
    private EGLContext context = EGL_NO_CONTEXT;
    private EGLSurface window = EGL_NO_SURFACE;
    private Surface surface;
    private int program, joints, regalia, goldSweep, indexCount;

    void initialize(AssetManager assets, SurfaceTexture target, int width, int height)
            throws IOException {
        surface = new Surface(target);
        EGLDisplay candidate = eglGetDisplay(EGL_DEFAULT_DISPLAY);
        int[] version = new int[2];
        require(!EGL_NO_DISPLAY.equals(candidate)
                && eglInitialize(candidate, version, 0, version, 1));
        display = candidate;
        // Some GPUs only offer multisampling for opaque or off-screen surfaces.
        require(connect(4) || connect(0));
        glViewport(0, 0, width, height);

        program = glCreateProgram();
        attach(assets, GL_VERTEX_SHADER, "studio.vert");
        attach(assets, GL_FRAGMENT_SHADER, "studio.frag");
        glLinkProgram(program);
        int[] status = new int[1];
        glGetProgramiv(program, GL_LINK_STATUS, status, 0);
        require(status[0] == GL_TRUE);
        glUseProgram(program);
        joints = uniform("joints[0]");
        regalia = uniform("regalia");
        goldSweep = uniform("goldSweep");
        glUniform1i(uniform("finish"), 0);

        int[] buffers = new int[2];
        glGenBuffers(2, buffers, 0);
        upload(assets, "mesh.raw", GL_ARRAY_BUFFER, buffers[0], STRIDE);
        indexCount = upload(assets, "triangles.raw", GL_ELEMENT_ARRAY_BUFFER,
                buffers[1], Short.BYTES);
        attribute("position", 3, 0);
        attribute("normal", 3, 12);
        attribute("color", 4, 24);
        attribute("bone", 1, 40);

        int[] texture = new int[1];
        glGenTextures(1, texture, 0);
        glBindTexture(GL_TEXTURE_2D, texture[0]);
        byte[] grain = read(assets, "noise.raw");
        require(grain.length == 128 * 128);
        glTexImage2D(GL_TEXTURE_2D, 0, GL_R8, 128, 128, 0, GL_RED,
                GL_UNSIGNED_BYTE, direct(grain));
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_LINEAR_MIPMAP_LINEAR);
        glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_LINEAR);
        glGenerateMipmap(GL_TEXTURE_2D);
        glEnable(GL_DEPTH_TEST);
        glEnable(GL_CULL_FACE);
        glClearColor(0, 0, 0, 0);
        require(glGetError() == GL_NO_ERROR);
    }

    private boolean connect(int samples) {
        int[] spec = {
                EGL_RENDERABLE_TYPE, ES3_BIT, EGL_SURFACE_TYPE, EGL_WINDOW_BIT,
                EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8,
                EGL_DEPTH_SIZE, 16, EGL_SAMPLE_BUFFERS, samples == 0 ? 0 : 1,
                EGL_SAMPLES, samples, EGL_NONE
        };
        EGLConfig[] chosen = new EGLConfig[1];
        int[] count = new int[1];
        if (!eglChooseConfig(display, spec, 0, chosen, 0, 1, count, 0) || count[0] == 0) {
            return false;
        }
        context = eglCreateContext(display, chosen[0], EGL_NO_CONTEXT,
                new int[]{EGL_CONTEXT_CLIENT_VERSION, 3, EGL_NONE}, 0);
        if (EGL_NO_CONTEXT.equals(context)) return false;
        window = eglCreateWindowSurface(display, chosen[0], surface, new int[]{EGL_NONE}, 0);
        if (!EGL_NO_SURFACE.equals(window) && eglMakeCurrent(display, window, window, context)) {
            return true;
        }
        disconnect();
        return false;
    }

    private void attach(AssetManager assets, int type, String file) throws IOException {
        int shader = glCreateShader(type);
        glShaderSource(shader, new String(read(assets, file), StandardCharsets.UTF_8));
        glCompileShader(shader);
        int[] status = new int[1];
        glGetShaderiv(shader, GL_COMPILE_STATUS, status, 0);
        require(status[0] == GL_TRUE);
        glAttachShader(program, shader);
        glDeleteShader(shader);
    }

    private int uniform(String name) {
        int location = glGetUniformLocation(program, name);
        require(location >= 0);
        return location;
    }

    private void attribute(String name, int size, int offset) {
        int location = glGetAttribLocation(program, name);
        require(location >= 0);
        glEnableVertexAttribArray(location);
        glVertexAttribPointer(location, size, GL_FLOAT, false, STRIDE, offset);
    }

    private static byte[] read(AssetManager assets, String file) throws IOException {
        try (DataInputStream stream = new DataInputStream(assets.open("milo/" + file))) {
            // Android's AssetInputStream.available() gives the remaining bytes of this asset.
            byte[] data = new byte[stream.available()];
            stream.readFully(data);
            return data;
        }
    }

    private static ByteBuffer direct(byte[] data) {
        ByteBuffer bytes = ByteBuffer.allocateDirect(data.length).order(ByteOrder.nativeOrder());
        bytes.put(data);
        // Use the Buffer signature on API 24/25, before ByteBuffer's covariant override.
        ((Buffer) bytes).rewind();
        return bytes;
    }

    private static int upload(AssetManager assets, String file, int target, int name, int stride)
            throws IOException {
        byte[] data = read(assets, file);
        require(data.length > 0 && data.length % stride == 0);
        glBindBuffer(target, name);
        glBufferData(target, data.length, direct(data), GL_STATIC_DRAW);
        return data.length / stride;
    }

    void draw(float[] frame) {
        glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);
        glUniform4fv(joints, JOINT_FLOATS / 4, frame, 0);
        glUniform3f(regalia, frame[JOINT_FLOATS], frame[JOINT_FLOATS + 1], frame[JOINT_FLOATS + 2]);
        glUniform1f(goldSweep, frame[JOINT_FLOATS + 3]);
        glDrawElements(GL_TRIANGLES, indexCount, GL_UNSIGNED_SHORT, 0);
        require(glGetError() == GL_NO_ERROR && eglSwapBuffers(display, window));
    }

    private static void require(boolean valid) {
        if (!valid) throw new IllegalStateException("Milo renderer unavailable");
    }

    private void disconnect() {
        // The unshared context owns every GL object, including partially loaded assets.
        // Destroying it also works on the context-loss path where GL calls are invalid.
        eglMakeCurrent(display, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
        if (!EGL_NO_SURFACE.equals(window)) eglDestroySurface(display, window);
        if (!EGL_NO_CONTEXT.equals(context)) eglDestroyContext(display, context);
        window = EGL_NO_SURFACE;
        context = EGL_NO_CONTEXT;
    }

    void release() {
        if (!EGL_NO_DISPLAY.equals(display)) {
            disconnect();
            eglTerminate(display);
        }
        eglReleaseThread();
        if (surface != null) surface.release();
    }
}
