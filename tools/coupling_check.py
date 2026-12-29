#!/usr/bin/env python3
"""Check the force-limited two-hand coupling under driving scenarios.

This is a small 2D physics check, not a Roblox Studio playtest. The cart uses
sim_check.Cart (the same parsed tunables); the avatar is a point mass pulled by
two capped hand springs. The equal/opposite push reaction is applied to the
avatar with the same paired cap as CharacterCoupling. The test checks contact
lag and force budgets, not visual animation quality.

Run: python3 tools/coupling_check.py
"""
import contextlib
import io
import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
with contextlib.redirect_stdout(io.StringIO()):
    from sim_check import Cart, P, COUPLING, SCALE, RIG  # noqa: E402

CHAR_MASS = 14.0
PHYS_DT = 1 / 240
SAMPLE = 4
HANG_SPEED = P["AirSpeedForHang"]
HANDLE_Z = (RIG["BasketLength"] * 0.5 - 0.1) * SCALE
TARGET_BACK = HANDLE_Z + 0.35
HAND_RESP = COUPLING["HandResponsiveness"]
HAND_FORCE = COUPLING["HandMaxForce"]
REACTION_FORCE = COUPLING["ReactionMaxForce"]
BREAK_DISTANCE = COUPLING["GripBreakDistance"]
REATTACH_DISTANCE = COUPLING["GripReattachDistance"]


def clamp(value, low, high):
    return max(low, min(high, value))


def run(scenario, seconds=8.0):
    cart = Cart()
    fwd, _right = cart.axes()
    target = [cart.pos[0] - fwd[0] * TARGET_BACK, cart.pos[1] - fwd[1] * TARGET_BACK]
    pos = list(target)
    vel = [0.0, 0.0]
    prev_target = list(target)
    tvel = [0.0, 0.0]
    t = 0.0
    max_lag = 0.0
    max_hand_force = 0.0
    max_reaction = 0.0
    max_speed = 0.0
    releases = 0
    engaged = True
    samples = []

    for i in range(int(seconds / PHYS_DT)):
        if i % SAMPLE == 0:
            throttle, steer, drift, *rest = scenario(t)
            brake = rest[0] if rest else 0.0
            t += 1 / 60
            prev_target = list(target)
            cart.step(throttle, steer, drift, brake=brake)
            fwd, _right = cart.axes()
            target = [cart.pos[0] - fwd[0] * TARGET_BACK,
                      cart.pos[1] - fwd[1] * TARGET_BACK]
            tvel = [(target[0] - prev_target[0]) * 60.0,
                    (target[1] - prev_target[1]) * 60.0]

        speed = math.hypot(cart.vel[0], cart.vel[1])
        max_speed = max(max_speed, speed)
        ex, ez = target[0] - pos[0], target[1] - pos[1]
        lag = math.hypot(ex, ez)
        if engaged and lag > BREAK_DISTANCE:
            engaged = False
            releases += 1
        elif not engaged and lag < REATTACH_DISTANCE:
            engaged = True

        spring_x = spring_z = 0.0
        if engaged:
            # Two hands share the same target in this reduced 2D check. Each
            # spring has its own force cap, matching the two runtime constraints.
            r = HAND_RESP
            ax = r * r * ex + 2 * r * (tvel[0] - vel[0])
            az = r * r * ez + 2 * r * (tvel[1] - vel[1])
            for axis in (0, 1):
                a = (ax, az)[axis]
                cap = HAND_FORCE / CHAR_MASS
                if abs(a) > cap:
                    a = math.copysign(cap, a)
                if axis == 0:
                    spring_x = a * CHAR_MASS
                else:
                    spring_z = a * CHAR_MASS
            max_hand_force = max(max_hand_force, abs(spring_x), abs(spring_z))

        # Equal/opposite reaction to the capped cart hand forces, capped as a
        # pair just like CharacterCoupling's PlayerReaction VectorForce.
        fwd, _right = cart.axes()
        reaction_mag = min(abs(cart.last_left_force + cart.last_right_force), REACTION_FORCE)
        reaction_x = -fwd[0] * reaction_mag
        reaction_z = -fwd[1] * reaction_mag
        max_reaction = max(max_reaction, reaction_mag)
        ax = (spring_x + reaction_x) / CHAR_MASS
        az = (spring_z + reaction_z) / CHAR_MASS
        vel[0] += ax * PHYS_DT
        vel[1] += az * PHYS_DT
        pos[0] += vel[0] * PHYS_DT
        pos[1] += vel[1] * PHYS_DT

        lag = math.hypot(target[0] - pos[0], target[1] - pos[1])
        max_lag = max(max_lag, lag)
        if i % (SAMPLE * 12) == 0:
            samples.append((t, speed, lag, engaged))

    return {
        "max_lag": max_lag,
        "max_hand_force": max_hand_force,
        "max_reaction": max_reaction,
        "max_speed": max_speed,
        "releases": releases,
        "engaged": engaged,
        "samples": samples,
    }


def straight(t):
    return (1, 0, False)


def corner(t):
    return (1, 1 if t > 2 else 0, False)


def drift(t):
    return (1, -1 if t > 2 else 0, t > 2)


def brake(t):
    return (1 if t < 2.5 else 0, 0, False, t >= 2.5)


SCENARIOS = [
    ("full push", straight),
    ("hard right corner", corner),
    ("drift", drift),
    ("brake from speed", brake),
]


if __name__ == "__main__":
    print("Two-hand coupling check (avatar mass %.0f, hand cap %.0fk)\n" %
          (CHAR_MASS, HAND_FORCE / 1000))
    print("  scenario                 top speed   max lag   hand force   reaction   releases")
    ok = True
    for name, scenario_fn in SCENARIOS:
        result = run(scenario_fn)
        print("  %-24s %8.1f   %7.2f   %9.0f   %8.0f   %8d" %
              (name, result["max_speed"], result["max_lag"], result["max_hand_force"],
               result["max_reaction"], result["releases"]))
        if result["max_lag"] > BREAK_DISTANCE or result["releases"] > 0:
            ok = False
        if result["max_hand_force"] > HAND_FORCE + 1e-6:
            ok = False
        if result["max_reaction"] > REACTION_FORCE + 1e-6:
            ok = False
    print("\n  grip break/reattach distances: %.1f / %.1f studs" %
          (BREAK_DISTANCE, REATTACH_DISTANCE))
    print("  verdict:", "the hands stay on the handle" if ok else "CONTACT LOST")
    sys.exit(0 if ok else 1)
