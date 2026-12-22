package com.mealio.app;

import android.content.res.AssetManager;

import java.io.IOException;
import java.util.Arrays;

import static java.lang.Math.*;

/**
 * Continuous port of the Tarelino web rig's authentication gestures.
 * All state is local to the GL thread. Poses are blended in control space,
 * before solving the arms, to preserve joint orientation and hand contact.
 */
public final class MiloMotion {
    private static final double TAU = 2 * PI;
    private static final int BODY = 0, HEAD = 1, BOW = 2, EYE = 3, LID = 5, BROW = 7,
            SMILE = 9, PAW = 10, ARMS = 12, STEPS = 11, COIN = 36, RIBBONS = 37,
            HEART = 38, TOOL = 39, POT = 40, APPLE = 41, JOINTS = 42;

    // Animated channels. No allocations in the render loop.
    private static final int BREATH = 0, SWAY = 1, NOD = 2, BLINK = 3, WINK = 4,
            WAVE = 5, SWING = 6, COVER = 7, JOY = 8, LIFT = 9, LOOK_X = 10, LOOK_Y = 11,
            PUZZLED = 12, LOVE = 13, BEAT = 14, CLAP = 15, CONTACT = 16, OFFER = 17,
            FLIGHT = 18, DIP = 19, FIVE = 20, REACH = 21, INSPECT = 22, FIND = 23,
            RING = 24, SHAKE = 25, PENDULUM = 26, CHANNELS = 27;

    private final double[] p = new double[CHANNELS], from = new double[CHANNELS];
    private final double[] local = new double[12];
    private final float[] joints = new float[JOINTS * 12 + 4];
    private String scene, action;
    private double time, age, transition, targetX, targetY, gazeX, gazeY;
    private double shyTap = 1;
    private boolean sampled;

    public MiloMotion(AssetManager assets, String pose) throws IOException {
        scene = pose;
        action = intro(pose);
        if ("shy".equals(action)) age = .6;
        if ("wink".equals(action)) age = .27;
        if ("wave".equals(action)) action = "hello";
    }

    private static String intro(String pose) {
        switch (pose) {
            case "welcome": return "apple";
            case "wave": return "wave";
            case "retry": return "wink";
            case "shy": return "shy";
            case "mail": return "chime";
            case "code": return "inspect";
            case "success": return "celebrate";
            default: return "idle";
        }
    }

    public void pose(String pose) {
        if (scene.equals(pose)) return;
        boolean uncover = "shy".equals(scene);
        scene = pose;
        shyTap = 1;
        start(intro(pose), uncover ? .49 : "shy".equals(scene) ? .27 : .33);
    }

    public void act(String action) {
        if ("shy".equals(scene)) {
            if (shyTap >= .48) shyTap = 0;
            return;
        }
        start(action, "retry".equals(action) ? .16 : .33);
    }

    private void start(String next, double duration) {
        System.arraycopy(p, 0, from, 0, CHANNELS);
        action = next;
        age = 0;
        transition = sampled ? duration : 0;
    }

    public void look(float x, float y) {
        targetX = max(-1, min(1, x));
        targetY = max(-1, min(1, y));
    }

    /** Reused buffer: 42 row-major 3x4 joint transforms, then crown, settle, tool, polish. */
    public float[] sample(float dtSeconds) {
        double dt = min(.06, max(0, dtSeconds));
        time += dt;
        age += dt;
        shyTap += dt;
        double rate = targetX == 0 && targetY == 0 ? 5.8 : 10;
        double follow = 1 - exp(-dt * rate);
        gazeX += (targetX - gazeX) * follow;
        gazeY += (targetY - gazeY) * follow;

        motion(age);
        if (age < transition) {
            double weight = ease(0, transition, age);
            for (int i = 0; i < CHANNELS; i++) p[i] = mix(from[i], p[i], weight);
            // The bell and magnifier share a joint. Stow the old tool first.
            if (from[RING] > 0 && "inspect".equals(action)
                    || from[INSPECT] > 0 && "chime".equals(action)) {
                int oldTool = "inspect".equals(action) ? RING : INSPECT;
                int newTool = oldTool == RING ? INSPECT : RING;
                p[oldTool] *= 1 - ease(0, .55, weight);
                p[newTool] *= ease(.55, 1, weight);
            }
        }
        skeleton();
        sampled = true;
        return joints;
    }

    private static double mix(double a, double b, double t) {
        return a + (b - a) * t;
    }

    private static double clamp(double t) {
        return max(0, min(1, t));
    }

    private static double ease(double a, double b, double x) {
        double t = clamp((x - a) / (b - a));
        return t * t * t * (10 + t * (6 * t - 15));
    }

    private static double pulse(double t, double a, double b, double c, double d) {
        return ease(a, b, t) * (1 - ease(c, d, t));
    }

    private static double wobble(double t) {
        return sin((t - .52) * TAU / .56) * pulse(t, .35, .72, 1.58, 2.07);
    }

    private void motion(double t) {
        Arrays.fill(p, 0);
        double cycle = time * TAU / 3.62;
        p[BREATH] = sin(cycle);
        p[SWAY] = sin(cycle * .67);
        p[NOD] = sin(cycle + .32);
        double tick = (time + 1.28) % 7.91;
        p[BLINK] = pulse(tick, 2.52, 2.63, 2.655, 2.81)
                + pulse(tick, 6.42, 6.51, 6.543, 6.67);

        // Gaze authored for a prop takes precedence until the gesture resolves.
        double follow = 1;
        switch (action) {
            case "hello":
            case "wave":
                boolean hello = "hello".equals(action);
                double wave = t + (hello ? .57 : 0);
                p[WAVE] = (hello ? 1 : ease(0, .61, wave)) * (1 - ease(1.87, 2.49, wave));
                p[SWING] = -cos((wave - .57) * TAU / .652);
                p[BLINK] *= 1 - p[WAVE];
                break;
            case "wink":
                p[WINK] = pulse(t, .02, .22, .46, .74);
                p[BLINK] *= 1 - pulse(t, 0, .1, .76, 1);
                break;
            case "cheer":
                p[JOY] = pulse(t, .02, .51, .85, 1.42);
                p[LIFT] = -.17 * pulse(t, 0, .125, .125, .24)
                        + pulse(t, .13, .5, .5, .88) + .45 * pulse(t, .71, .97, .97, 1.35);
                p[BLINK] = max(p[BLINK], pulse(t, .18, .36, .78, 1.03));
                break;
            case "apple":
                p[OFFER] = pulse(t, .02, .56, 1.97, 2.52);
                double u = clamp((t - .80) / .61);
                p[FLIGHT] = 4 * u * (1 - u);
                p[DIP] = .15 * pulse(t, .47, .68, .68, .81) - .14 * pulse(t, .71, .83, .83, 1.09)
                        - .1 * pulse(t, 1.23, 1.4, 1.4, 1.49) + .23 * pulse(t, 1.4, 1.51, 1.51, 1.78);
                double watch = pulse(t, .07, .45, 1.39, 1.85);
                p[LOOK_X] = -.95 * watch;
                p[LOOK_Y] = .81 * watch - 1.04 * p[FLIGHT];
                p[SWAY] += 1.36 * watch;
                p[NOD] += 1.12 * watch - 3.3 * p[FLIGHT] + 4 * p[DIP];
                p[LIFT] = .41 * p[FLIGHT] - 1.4 * p[DIP];
                p[BLINK] *= 1 - p[OFFER];
                p[WINK] = pulse(t, 1.61, 1.77, 1.88, 2.16);
                follow = ease(1.95, 2.52, t);
                break;
            case "cherish":
                p[LOVE] = pulse(t, .01, .46, 1.35, 1.91);
                p[BEAT] = pulse(t, .41, .62, .64, .85) + .76 * pulse(t, .78, 1.03, 1.04, 1.29);
                p[LIFT] = .25 * p[BEAT];
                p[NOD] += 2.8 * p[LOVE] - 1.6 * p[BEAT];
                p[SWAY] += 2.4 * p[LOVE];
                p[BLINK] = max(p[BLINK] * ease(1.45, 1.83, t), pulse(t, .49, .69, 1.12, 1.32));
                follow = ease(1.65, 2.1, t);
                break;
            case "chime":
                p[RING] = pulse(t, .01, .55, 1.99, 2.61);
                p[SHAKE] = wobble(t);
                p[PENDULUM] = .35 * wobble(t - .115);
                p[NOD] += .78 * p[SHAKE];
                p[SWAY] += 2.1 * p[RING] - 1.1 * p[SHAKE];
                p[LIFT] = .29 * p[RING] - .28 * pulse(t, 0, .15, .19, .34);
                p[LOOK_X] = -.7 * pulse(t, .12, .44, .95, 1.4);
                p[BLINK] *= 1 - p[RING];
                p[WINK] = pulse(t, 1.51, 1.68, 1.77, 2.02);
                follow = ease(1.87, 2.52, t);
                break;
            case "inspect":
                double seek = pulse(t, .26, .78, 1.92, 2.56);
                p[INSPECT] = pulse(t, .03, .69, 2.07, 2.82);
                p[FIND] = seek * cos((t - .75) * TAU / 1.64);
                p[LOOK_X] = -.38 * p[FIND];
                p[LOOK_Y] = .24 * seek;
                p[NOD] += .94 * seek;
                p[SWAY] -= 2.16 * p[FIND];
                p[LIFT] = .23 * seek - .19 * pulse(t, .17, .38, .4, .61);
                p[WINK] = pulse(t, 1.49, 1.69, 1.95, 2.22);
                p[BLINK] *= 1 - p[INSPECT];
                follow = ease(2.28, 2.87, t);
                break;
            case "five":
                p[FIVE] = pulse(t, .02, .57, 1.47, 2.19);
                p[REACH] = pulse(t, .48, .81, .86, 1.16) + .37 * pulse(t, 1.08, 1.26, 1.27, 1.49);
                p[LIFT] = -.4 * pulse(t, .01, .2, .21, .47) + .62 * p[REACH];
                p[SWAY] += 1.75 * p[FIVE] - 2.14 * p[REACH];
                p[LOOK_X] = -.78 * pulse(t, .02, .23, .29, .61);
                p[NOD] += 1.88 * p[REACH];
                p[BLINK] = max(p[BLINK] * (1 - p[FIVE]), pulse(t, .62, .79, .91, 1.14));
                follow = ease(1.65, 2.1, t);
                break;
            case "clap":
                p[CLAP] = pulse(t, .01, .38, 1.41, 1.91);
                for (int i = 0; i < 3; i++) {
                    double beat = .49 + i * .37;
                    p[CONTACT] += pulse(t, beat - .165, beat, beat + .032, beat + .21);
                    p[LIFT] += .51 * pulse(t, beat - .10, beat + .074, beat + .09, beat + .235);
                }
                p[NOD] += 2.3 * p[CONTACT] - 1.1 * p[CLAP];
                p[BLINK] = max(p[BLINK] * ease(1.45, 1.85, t), pulse(t, .44, .60, .97, 1.16));
                p[WINK] = pulse(t, 1.32, 1.5, 1.57, 1.81);
                follow = ease(1.65, 2.1, t);
                break;
            case "celebrate":
                double a = pulse(t, .16, .52, .52, .93);
                double b = pulse(t, .93, 1.25, 1.25, 1.6);
                p[LIFT] = -.28 * pulse(t, 0, .15, .15, .32) + 1.08 * a + .69 * b;
                p[JOY] = pulse(t, .13, .54, 1.56, 2.1);
                p[SWAY] += p[JOY] * sin((t - .54) * TAU / 1.26) * 1.8;
                p[BLINK] = max(p[BLINK] * ease(1.72, 2.1, t),
                        max(pulse(t, .21, .46, .74, .98), pulse(t, .99, 1.19, 1.42, 1.65)));
                p[NOD] += 1.3 * (a - b);
                break;
            case "retry":
                p[PUZZLED] = pulse(t, .02, .28, .59, 1.08);
                p[BLINK] = max(p[BLINK], pulse(t, .42, .51, .53, .68));
                break;
            case "shy":
                p[COVER] = ease(0, .51, t);
                p[BLINK] = max(p[BLINK], ease(.06, .3, t));
                double nod = pulse(shyTap, 0, .15, .18, .48);
                p[NOD] += 2.2 * nod;
                p[LIFT] -= .26 * nod;
                follow = 0;
                break;
        }
        // Brief, asymmetric glances between gestures. A touch overrides them.
        double idle = t % 12.4;
        double right = pulse(idle, 3.8, 4.25, 4.84, 5.48);
        double left = pulse(idle, 8.15, 8.56, 9.02, 9.55);
        double free = 1 - clamp(3 * (abs(gazeX) + abs(gazeY)));
        p[LOOK_X] = mix(p[LOOK_X], gazeX + free * (.46 * right - .39 * left), follow);
        p[LOOK_Y] = mix(p[LOOK_Y], gazeY + free * (.27 * right - .21 * left), follow);
    }

    // Studio coordinates are +Z up and -Y toward the viewer. Build Rz Ry Rx.
    private void frame(double x, double y, double z, double rx, double ry, double rz) {
        double u = cos(rx), v = sin(rx), c = cos(ry), s = sin(ry), a = cos(rz), b = sin(rz);
        local[0] = a * c; local[1] = a * s * v - b * u; local[2] = a * s * u + b * v; local[3] = x;
        local[4] = b * c; local[5] = b * s * v + a * u; local[6] = b * s * u - a * v; local[7] = y;
        local[8] = -s; local[9] = c * v; local[10] = c * u; local[11] = z;
    }

    private void scale(double x, double y, double z) {
        for (int i = 0; i < 12; i += 4) {
            local[i] *= x;
            local[i + 1] *= y;
            local[i + 2] *= z;
        }
    }

    private void attach(int id, int parent) {
        for (int i = 0; i < 12; i += 4) {
            int src = 12 * parent + i, dst = 12 * id + i;
            double a = joints[src], b = joints[src + 1], c = joints[src + 2];
            for (int k = 0; k < 4; k++) {
                joints[dst + k] = (float) (a * local[k] + b * local[k + 4]
                        + c * local[k + 8] + (k == 3 ? joints[src + 3] : 0));
            }
        }
    }

    private void prop(int id, double amount) {
        double size = max(.0001, amount);
        scale(size, size, size);
        if (amount < .001) {
            local[3] = local[7] = 0;
            local[11] = -4;
        }
        attach(id, BODY);
    }

    private void skeleton() {
        double sway = p[SWAY], breath = p[BREATH], wave = p[WAVE], lift = p[LIFT], cover = p[COVER];
        double wink = p[WINK], joy = p[JOY], puzzled = p[PUZZLED], x = p[LOOK_X], y = p[LOOK_Y];
        frame(.018 * sway, 0, .029 * breath + .155 * lift, 0, .008 * sway, 0);
        for (int i = 0; i < 12; i++) joints[i] = (float) local[i];
        frame(.048 * wave + .012 * sway, 0, .775 + .02 * breath - .077 * cover + .067 * lift - .028 * wink,
                .015 + .025 * p[NOD] + .085 * cover - .079 * lift + .085 * y,
                -.072 - .10 * wave + .028 * breath + .082 * cover + .112 * joy - .107 * wink
                        + .016 * wave * p[SWING] - .023 * x + .185 * puzzled,
                -.054 + .117 * wave + .046 * cover + .029 * sway + .124 * x);
        attach(HEAD, BODY);
        frame(.796, -.74, -.591, 0, lift * .321 + .05 * breath - .114 * wave - .037 * p[SWING] * wave, 0);
        attach(BOW, BODY);
        frame(0, -1.056, -.414, 0, 0, 0);
        local[10] = 1 - .29 * cover + .104 * joy + .026 * breath - .59 * puzzled;
        attach(SMILE, HEAD);

        // These three studio props are unused in authentication.
        frame(0, 0, -4, 0, 0, 0);
        prop(COIN, 0);
        attach(RIBBONS, BODY);
        frame(0, 0, -4, .11, 0, 0);
        prop(POT, 0);
        frame(0, -1.47, -1.81 + .88 * p[LOVE] + .06 * p[BEAT], 0, .09 * sway, 0);
        prop(HEART, p[LOVE] * (1 + .17 * p[BEAT]));

        for (int i = 0; i < 2; i++) {
            int s = 2 * i - 1;
            double close = max(p[BLINK], i == 1 ? wink : 0);
            double gaze = (1 - close) * (1 - cover);
            frame(s * .633, -.978, .128, .185 * y * gaze, 0, s * .236 + .232 * x * gaze);
            local[10] = max(.002, 1 - close);
            if (i == 0) {
                double lens = 1 + .32 * ease(.89, 1, p[INSPECT]);
                scale(lens, 1, lens);
            }
            attach(EYE + i, HEAD);
            frame(s * .633, -.978, .128, 0, 0, s * .236);
            double lash = max(.001, ease(.67, .995, close));
            scale(lash, lash, lash);
            attach(LID + i, HEAD);
            frame(s * .646, -.87, .482 + .016 * breath + .022 * wave - .038 * close
                    + .02 * joy + (.085 + .045 * s) * puzzled,
                    0, s * (.059 * wink + .13 * puzzled), s * .28);
            attach(BROW + i, HEAD);
            arm(i, s);
        }
        joints[JOINTS * 12 + 2] = p[RING] > p[INSPECT] ? (float) (2 + p[PENDULUM])
                : p[INSPECT] > 0 ? 1 : 0;
    }

    private final Vec wrist = new Vec(), elbow = new Vec(), shoulder = new Vec();

    private void arm(int i, int s) {
        double wave = i == 0 ? p[WAVE] : 0, swing = p[SWING], cover = p[COVER], joy = p[JOY];
        double love = p[LOVE], beat = p[BEAT], clap = p[CLAP], contact = p[CONTACT];
        double arc = wave * (1 - wave) + joy * (1 - joy) + cover * (1 - cover);
        wrist.set(s * 1.04, -.624, -2.262);
        wrist.bend(s * 1.923 + swing * .11, -1.373, .254 + .04 * swing, wave);
        wrist.bend(s * 1.712, -1.401, .314 + .118 * p[LIFT], joy);
        wrist.bend(s * .683, -1.475, .677 + .012 * p[NOD], cover);
        wrist.x += s * .487 * arc;
        wrist.y -= .587 * arc;
        elbow.set(s * 1.102, -.307, -1.51);
        elbow.bend(s * 1.556 + .032 * swing, -.545, -.792, wave);
        elbow.bend(s * 1.46, -.49, -.715, joy);
        elbow.bend(s * 1.091, -1.064, -.6, cover);
        elbow.x += s * .38 * arc;
        wrist.bend(s * (.62 + .07 * beat), -1.55, -1.19 + .075 * beat, love);
        wrist.bend(s * (.94 - .708 * contact), -1.45, -1.04 + .04 * contact, clap);
        elbow.bend(s * 1.12, -.83, -1.48, love + clap);

        double study = i == 0 ? p[INSPECT] : 0, ring = i == 0 ? p[RING] : 0;
        double show = i == 0 ? p[OFFER] : 0, palm = i == 0 ? p[FIVE] : 0;
        if (i == 0) {
            double find = p[FIND], shake = p[SHAKE], flight = p[FLIGHT], dip = p[DIP], reach = p[REACH];
            wrist.bend(-1.12 - .058 * find, -1.704, -.356 + .025 * find + .02 * p[BREATH], study);
            wrist.x -= 1.52 * study * (1 - study);
            elbow.bend(-1.446, -.93, -1.314, study);
            wrist.bend(-1.71 + .085 * shake, -1.62, .36 + .125 * shake, ring);
            wrist.x -= 1.42 * ring * (1 - ring);
            elbow.bend(-1.63, -.85, -.85, ring);
            boolean bell = ring > study;
            frame(wrist.x, wrist.y + (bell ? -.145 : .067), wrist.z, -.08,
                    bell ? .08 + .21 * shake : study > 0 ? .423 + .018 * find : -.41, 0);
            prop(TOOL, max(ring, study));

            wrist.bend(-1.40 - .15 * flight, -1.415, -1.16 - dip, show);
            elbow.bend(-1.44, -.68, -1.62 - dip * .4, show);
            frame(wrist.x + .098 - .28 * flight, wrist.y - .12,
                    wrist.z + .618 - .82 * (1 - show) + dip * flight + 1.12 * flight,
                    .07, -.14 + .62 * flight + .13 * p[NOD], 0);
            prop(APPLE, ease(0, .27, show));

            wrist.bend(-1.79 + .42 * reach, -1.24 - 1.01 * reach, .118 + .17 * reach, palm);
            elbow.bend(-1.56, -.63 - .59 * reach, -.74 + .12 * reach, palm);
        }

        double raise = clamp(wave + joy + cover + love + clap + show + palm + study + ring);
        frame(wrist.x, wrist.y, wrist.z, .275 - .186 * cover + .11 * arc + 1.04 * show - .45 * palm,
                s * 2.48 * (1 - raise) + (-.197 + swing * .405) * wave - s * .235 * cover
                        + s * .228 * joy - s * .36 * love + s * .04 * clap + .30 * show
                        - .23 * palm + .38 * study + (.08 + .21 * p[SHAKE]) * ring,
                (s * PI - s * .27) * cover - s * (1.72 * love + 1.57 * clap
                        + .04 * palm + 1.64 * (study + ring)));
        attach(PAW + i, BODY);
        shoulder.set(s * .745, -.102, -1.078);
        sleeve(ARMS + i * (STEPS + 1));
    }

    private final Vec a = new Vec(), c = new Vec(), left = new Vec(), right = new Vec();
    private final Vec point = new Vec(), axis = new Vec(), side = new Vec(), normal = new Vec();

    // Two straight segments and a quadratic elbow. Transport the previous
    // ring's side vector along the curve to keep the sleeve untwisted.
    private void sleeve(int first) {
        a.between(shoulder, elbow, .22);
        c.between(elbow, wrist, .49);
        side.set(0, 1, 0);
        for (int j = 0; j <= STEPS; j++) {
            double t = (double) j / STEPS;
            if (t < .115) {
                point.between(shoulder, a, t / .115);
                axis.sub(a, shoulder);
            } else if (t > .84) {
                point.between(c, wrist, (t - .84) / .16);
                axis.sub(wrist, c);
            } else {
                double u = (t - .115) / .725;
                left.between(a, elbow, u);
                right.between(elbow, c, u);
                point.between(left, right, u);
                axis.sub(right, left);
            }
            axis.unit();
            normal.cross(side, axis);
            normal.unit();
            side.cross(axis, normal);
            local[0] = normal.x; local[1] = side.x; local[2] = axis.x; local[3] = point.x;
            local[4] = normal.y; local[5] = side.y; local[6] = axis.y; local[7] = point.y;
            local[8] = normal.z; local[9] = side.z; local[10] = axis.z; local[11] = point.z;
            attach(first + j, BODY);
        }
    }

    private static final class Vec {
        double x, y, z;

        void set(double x, double y, double z) {
            this.x = x;
            this.y = y;
            this.z = z;
        }

        void bend(double x, double y, double z, double t) {
            set(mix(this.x, x, t), mix(this.y, y, t), mix(this.z, z, t));
        }

        void between(Vec a, Vec b, double t) {
            set(mix(a.x, b.x, t), mix(a.y, b.y, t), mix(a.z, b.z, t));
        }

        void sub(Vec a, Vec b) {
            set(a.x - b.x, a.y - b.y, a.z - b.z);
        }

        void cross(Vec a, Vec b) {
            set(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x);
        }

        void unit() {
            double length = sqrt(x * x + y * y + z * z);
            if (length > 0) set(x / length, y / length, z / length);
        }
    }
}
