#!/usr/bin/env python3
"""
coupling_check.py — does the pusher actually stay on the cart?

The cart is driven by the exact same force model as sim_check.py (imported, not
copy-pasted). The character is a point mass held by an AlignPosition towards a
grip that moves with the cart. Roblox solves that attachment as a critically
damped spring with natural frequency = Responsiveness:

    a = R^2 * (target - pos) + 2R * (v_target - v)

integrated at the physics rate (240 Hz) and sampled at 60 Hz, which is what the
engine does. Output: how far behind the handle the character trails in each
scenario, and how much force the constraint needs versus the MaxForce budget.

Run:  python3 tools/coupling_check.py
"""
import contextlib
import io
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
with contextlib.redirect_stdout(io.StringIO()):  # sim_check prints its own report
    from sim_check import Cart, P  # noqa: E402

# ── CartConfig.Coupling ──────────────────────────────────────────────────────
CHAR_MASS = 14.0          # default R15 avatar (15 parts, density 0.7)
PHYS_DT = 1 / 240
SAMPLE = 4                # 240/4 = 60 Hz


def run(resp, max_force, hang_resp, scenario, seconds=9.0):
    """Drive the cart through `scenario` and track the follower's lag."""
    cart = Cart()
    t = 0.0
    # start the follower exactly on the grip
    pos = [cart.pos[0], cart.pos[1]]
    vel = [0.0, 0.0]
    target = [cart.pos[0], cart.pos[1]]
    tvel = [0.0, 0.0]
    prev_target = list(target)

    lag_max = 0.0
    lag_max_speed = 0.0
    lag_push = 0.0
    lag_hang = 0.0
    force_max = 0.0
    samples = []

    steps = int(seconds / PHYS_DT)
    for i in range(steps):
        if i % SAMPLE == 0:
            throttle, steer, drift, boost, brake = scenario(t)
            t += 1 / 60
            prev_target = list(target)

            # ── cart ────────────────────────────────────────────────────────
            cart.step(throttle, steer, drift, boost=boost)
            if brake:
                cart.vel = [v * 0.94 for v in cart.vel]
            target = [cart.pos[0] - 0.0, cart.pos[1]]
            tvel = [
                (target[0] - prev_target[0]) * 60.0,
                (target[1] - prev_target[1]) * 60.0,
            ]

        speed = math.hypot(cart.vel[0], cart.vel[1])
        r = hang_resp if speed > 34.0 else resp

        ex, ez = target[0] - pos[0], target[1] - pos[1]
        evx, evz = tvel[0] - vel[0], tvel[1] - vel[1]
        ax = r * r * ex + 2 * r * evx
        az = r * r * ez + 2 * r * evz

        # force budget
        a_mag = math.hypot(ax, az)
        f = a_mag * CHAR_MASS
        force_max = max(force_max, f)
        a_cap = max_force / CHAR_MASS
        if a_mag > a_cap:
            k = a_cap / a_mag
            ax, az = ax * k, az * k

        vel[0] += ax * PHYS_DT
        vel[1] += az * PHYS_DT
        pos[0] += vel[0] * PHYS_DT
        pos[1] += vel[1] * PHYS_DT

        lag = math.hypot(ex, ez)
        if lag > lag_max:
            lag_max = lag
            lag_max_speed = speed
        if speed > 34.0:
            lag_hang = max(lag_hang, lag)
        else:
            lag_push = max(lag_push, lag)
        if i % (SAMPLE * 6) == 0:
            samples.append((t, speed, lag, cart.slip))
    return dict(lag_max=lag_max, lag_at_speed=lag_max_speed, force_max=force_max,
                lag_push=lag_push, lag_hang=lag_hang,
                samples=samples, top=max(samples, key=lambda s: s[1])[1])


def drive_straight(t):
    return (1.0, 0.0, False, t > 4.0, False)


def drive_corner(t):
    return (1.0, 1.0 if t > 2.0 else 0.0, False, t > 5.0, False)


def drive_drift(t):
    return (1.0, -1.0 if t > 2.0 else 0.0, t > 2.0, t > 4.5, False)


def drive_brake(t):
    return (0.0, 0.0, False, False, t > 2.5)


SCENARIOS = [
    ("full throttle -> afterburner", drive_straight),
    ("hard right corner at speed", drive_corner),
    ("drift + thrusters", drive_drift),
    ("brake from top speed", drive_brake),
]

if __name__ == "__main__":
    print("Follow-spring sweep (character mass %.0f, push MaxForce 260k)\n" % CHAR_MASS)
    print("  R    | worst lag | at speed | peak force")
    print("  -----+-----------+----------+-----------")
    for R in (20, 26, 34, 42, 48, 60, 80):
        worst, worst_v, fmax = 0.0, 0.0, 0.0
        for name, sc in SCENARIOS:
            res = run(R, 260000, max(12.0, R * 0.4), sc)
            if res["lag_max"] > worst:
                worst, worst_v = res["lag_max"], res["lag_at_speed"]
            fmax = max(fmax, res["force_max"])
        print("  %-4d | %7.2f   | %6.1f   | %8.0f" % (R, worst, worst_v, fmax))

    print()
    R = 48.0
    HANG = 11.0
    print("Chosen: push Responsiveness %.0f, hang %.0f\n" % (R, HANG))
    print("  %-30s %6s %8s %9s %9s %9s" % ("scenario", "top", "push lag", "hang lag", "peak F", "budget"))
    print("  " + "-" * 68)
    ok = True
    for name, sc in SCENARIOS:
        res = run(R, 260000, HANG, sc)
        print("  %-30s %6.1f %8.2f %9.2f %9.0f %8.0f%%" %
              (name, res["top"], res["lag_push"], res["lag_hang"],
               res["force_max"], 100 * res["force_max"] / 260000))
        if res["lag_max"] > 6.0:
            ok = False
    print()
    print("  watchdog releases at 14.0 studs -> margin %.1fx" %
          (14.0 / max(0.01, max(run(R, 260000, HANG, sc)["lag_max"] for _, sc in SCENARIOS))))
    print("  verdict:", "the body stays on the handle" if ok else "TOO SOFT — raise Responsiveness")
