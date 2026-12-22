package com.mealio.app;

import android.content.res.AssetManager;
import android.graphics.SurfaceTexture;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.Looper;
import android.view.Choreographer;

import java.io.IOException;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.atomic.AtomicInteger;

import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.view.TextureRegistry;

/** Flutter owns the texture consumer. Each producer has an independent EGL thread. */
final class MiloChannel implements MethodChannel.MethodCallHandler {
    private final Handler main = new Handler(Looper.getMainLooper());
    private final Map<Long, Session> sessions = new HashMap<>();
    private final TextureRegistry textures;
    private final AssetManager assets;
    private final MethodChannel channel;
    private boolean resumed;

    MiloChannel(FlutterEngine engine, AssetManager assets) {
        textures = engine.getRenderer();
        this.assets = assets;
        channel = new MethodChannel(engine.getDartExecutor(), "tarelino/milo");
        channel.setMethodCallHandler(this);
    }

    @Override public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        if ("create".equals(call.method)) {
            int width = number(call, "width").intValue();
            int height = number(call, "height").intValue();
            if (width < 1 || height < 1 || width > 1600 || height > 1600 || sessions.size() >= 4) {
                unavailable(result);
                return;
            }
            Session session;
            try {
                session = new Session(textures.createSurfaceTexture(), result);
            } catch (RuntimeException e) {
                unavailable(result);
                return;
            }
            sessions.put(session.id, session);
            try {
                session.start(width, height, call.argument("pose"));
            } catch (RuntimeException e) {
                session.fail();
            }
            return;
        }

        Object id = call.argument("id");
        if (!(id instanceof Number)) {
            result.error("invalid", "Missing texture id", null);
            return;
        }
        Session session = sessions.get(((Number) id).longValue());
        // A route may send a final visibility or gesture update after disposal.
        if (session != null) {
            switch (call.method) {
                case "dispose":
                    session.dispose();
                    break;
                case "visible":
                    session.visible = Boolean.TRUE.equals(call.argument("visible"));
                    session.updatePlayback();
                    break;
                case "pose":
                    String pose = call.argument("pose");
                    session.run(() -> session.motion.pose(pose));
                    break;
                case "act":
                    String action = call.argument("action");
                    session.run(() -> session.motion.act(action));
                    break;
                case "look":
                    float x = number(call, "x").floatValue();
                    float y = number(call, "y").floatValue();
                    session.run(() -> session.motion.look(x, y));
                    break;
                default:
                    result.notImplemented();
                    return;
            }
        }
        result.success(null);
    }

    private static Number number(MethodCall call, String key) {
        Object value = call.argument(key);
        return value instanceof Number ? (Number) value : 0;
    }

    private static void unavailable(MethodChannel.Result result) {
        result.error("unavailable", "Milo texture unavailable", null);
    }

    void setResumed(boolean resumed) {
        this.resumed = resumed;
        for (Session session : sessions.values()) session.updatePlayback();
    }

    void close() {
        channel.setMethodCallHandler(null);
        for (Session session : new ArrayList<>(sessions.values())) session.dispose();
    }

    private final class Session implements Choreographer.FrameCallback {
        private final TextureRegistry.SurfaceTextureEntry entry;
        private final long id;
        private final Runnable timeout = this::fail;
        private MethodChannel.Result pending;
        private boolean visible = true;
        private Handler worker;
        private volatile boolean closed;
        // Flutter acknowledges consumption on the raster thread. Bound GPU work
        // if a route is covered before its Dart visibility callback runs.
        // The listener is optional in TextureRegistry. A negative count bypasses
        // backpressure until the first callback or after a missed callback.
        private final AtomicInteger outstanding = new AtomicInteger(-1);

        // Only accessed by the producer thread.
        private final MiloRenderer renderer = new MiloRenderer();
        private MiloMotion motion;
        private Choreographer clock;
        private boolean playing;
        private long previousFrame;

        Session(TextureRegistry.SurfaceTextureEntry entry, MethodChannel.Result pending) {
            this.entry = entry;
            this.id = entry.id();
            this.pending = pending;
        }

        void start(int width, int height, String pose) {
            SurfaceTexture texture = entry.surfaceTexture();
            texture.setDefaultBufferSize(width, height);
            entry.setOnFrameConsumedListener(() -> outstanding.set(0));
            HandlerThread thread = new HandlerThread("Milo-" + id);
            thread.start();
            worker = new Handler(thread.getLooper());
            main.postDelayed(timeout, 4000);
            worker.post(() -> {
                if (closed) return;
                try {
                    clock = Choreographer.getInstance();
                    motion = new MiloMotion(assets, pose);
                    renderer.initialize(assets, texture, width, height);
                    renderer.draw(motion.sample(0f));
                    main.post(this::ready);
                } catch (IOException | RuntimeException e) {
                    main.post(this::fail);
                }
            });
        }

        private void ready() {
            if (closed) return;
            main.removeCallbacks(timeout);
            pending.success(id);
            pending = null;
            updatePlayback();
        }

        private void fail() {
            if (closed) return;
            boolean reported = pending == null;
            dispose();
            if (reported) channel.invokeMethod("lost", id);
        }

        void run(Runnable command) {
            worker.post(() -> {
                if (closed) return;
                try {
                    command.run();
                } catch (RuntimeException e) {
                    main.post(this::fail);
                }
            });
        }

        void updatePlayback() {
            if (pending != null) return;
            boolean play = resumed && visible;
            run(() -> {
                if (playing == play) return;
                playing = play;
                previousFrame = System.nanoTime();
                if (play) clock.postFrameCallback(this);
                else clock.removeFrameCallback(this);
            });
        }

        @Override public void doFrame(long now) {
            if (!playing || closed) return;
            long elapsed = now - previousFrame;
            try {
                // Use display vsync at 60/90 Hz, every second tick at 120 Hz.
                // Discard suspended time instead of jumping to the end of an action.
                if (elapsed >= 150_000_000L) outstanding.compareAndSet(2, -1);
                int queued = outstanding.get();
                if (elapsed >= 10_500_000L && queued < 2) {
                    float dt = Math.min(.06f, elapsed * 1e-9f);
                    previousFrame = now;
                    if (queued >= 0) outstanding.compareAndSet(queued, queued + 1);
                    renderer.draw(motion.sample(dt));
                }
                if (!closed) clock.postFrameCallback(this);
            } catch (RuntimeException e) {
                main.post(this::fail);
            }
        }

        void dispose() {
            if (closed) return;
            closed = true;
            sessions.remove(id);
            main.removeCallbacks(timeout);
            // Abandon the consumer before tearing down the producer. Never wait for
            // eglSwapBuffers on the Android UI thread, even if Flutter stopped sampling.
            entry.release();
            if (worker != null) {
                worker.post(() -> {
                    try {
                        if (clock != null) clock.removeFrameCallback(this);
                        renderer.release();
                    } finally {
                        Looper.myLooper().quitSafely();
                    }
                });
            }
            if (pending != null) {
                unavailable(pending);
                pending = null;
            }
        }
    }
}
