#!/usr/bin/env python3
"""Flat-ground checks for the avatar-driven cart model.

The simulation uses the same tunables as CartConfig and the same physical idea
as CharacterCoupling: two forward hand forces at the left/right handle attachments.
Their average is pushing/braking; their difference is differential steering
torque. No steering input is written to yaw and there are no upgrade forces.

Run: python3 tools/sim_check.py
"""
import math
import pathlib
import re
import sys

CONFIG_PATH = pathlib.Path(__file__).resolve().parent.parent / "src/shared/CartConfig.luau"


def _section(src, marker):
    start = src.index(marker)
    return src[start:src.index("\n}\n", start)]


def _numbers(section):
    return {k: float(v) for k, v in re.findall(r"(\w+)\s*=\s*(-?[\d.]+)", section)}


def _need(table, keys, section):
    missing = [k for k in keys if k not in table]
    if missing:
        raise SystemExit(f"sim_check: {section} missing keys: {missing}")
    return table


_src = CONFIG_PATH.read_text()
P = _need(_numbers(_section(_src, "CartConfig.Physics = {")), [
    "MaxSpeed", "PushSpeedFalloff", "Accel", "Brake", "CoastDrag", "RollingFriction",
    "GripLat", "GripLatDrift", "Downforce", "SteerRate", "SteerForce", "SteerDamping",
    "SteerFullSpeed", "SteerAuthFloor", "DriftSteerMul", "DriftEnterSlip", "DriftExitSlip",
    "DriftMinSpeed", "ReverseMaxSpeed", "AirSpeedForHang",
], "Physics")
COUPLING = _need(_numbers(_section(_src, "CartConfig.Coupling = {")), [
    "HandMaxForce", "HandMaxTorque", "ReactionMaxForce", "GripBreakDistance",
], "Coupling")
AUTHORITY = _need(_numbers(_section(_src, "CartConfig.Authority = {")), ["SpeedTolerance"], "Authority")
RIG_SRC = _section(_src, "CartConfig.Rig = {")
RIG = _numbers(RIG_SRC)


def _vector(key):
    match = re.search(rf"{key}\s*=\s*Vector3\.new\(([^)]*)\)", RIG_SRC)
    if not match:
        raise SystemExit(f"sim_check: missing rig vector {key}")
    return tuple(float(v.strip()) for v in match.group(1).split(","))


SCALE = RIG["Scale"]
CHASSIS_SIZE = _vector("ChassisSize")
# CartRig divides density by S^3, so mass is independent of uniform scale.
MASS = math.prod(CHASSIS_SIZE) * RIG["Density"]
WIDTH = CHASSIS_SIZE[0] * SCALE
LENGTH = CHASSIS_SIZE[2] * SCALE
INERTIA = MASS * (WIDTH * WIDTH + LENGTH * LENGTH) / 12.0
HANDLE_X = (RIG["BasketWidth"] * 0.5 - 0.3) * SCALE
DT = 1 / 60


def clamp(value, low, high):
    return max(low, min(high, value))


def limit_hand_pair(left_force, right_force):
    """Return capped left/right forces and their signed sum.

    This is the scalar, collinear form of CharacterCoupling's VectorForce cap.
    Scaling both sides together is important when the reaction budget is lower
    than two independent handle caps.
    """
    hand_cap = COUPLING["HandMaxForce"]
    if abs(left_force) > hand_cap:
        left_force = math.copysign(hand_cap, left_force)
    if abs(right_force) > hand_cap:
        right_force = math.copysign(hand_cap, right_force)
    reaction = left_force + right_force
    reaction_cap = COUPLING["ReactionMaxForce"]
    if abs(reaction) > reaction_cap:
        scale = reaction_cap / abs(reaction)
        left_force *= scale
        right_force *= scale
        reaction *= scale
    return left_force, right_force, reaction


class Cart:
    def __init__(self):
        self.pos = [0.0, 0.0]
        self.vel = [0.0, 0.0]
        self.yaw = 0.0
        self.omega = 0.0
        self.drifting = False
        self.speed = self.fwd = self.lat = self.slip = 0.0
        self.peak = 0.0
        self.max_hand_force = 0.0
        self.max_reaction_force = 0.0
        self.last_steer_effort = 0.0
        self.last_push = 0.0
        self.last_left_force = 0.0
        self.last_right_force = 0.0

    def axes(self):
        # Matches CartDrive's flat forward/right basis at yaw zero.
        fwd = (-math.sin(self.yaw), -math.cos(self.yaw))
        right = (math.cos(self.yaw), -math.sin(self.yaw))
        return fwd, right

    def step(self, throttle, steer, drift_key=False, brake=0.0, grounded=True):
        fwd, right = self.axes()
        vx, vz = self.vel
        fwd_speed = vx * fwd[0] + vz * fwd[1]
        lat_speed = vx * right[0] + vz * right[1]
        speed = math.hypot(vx, vz)

        slip = math.asin(clamp(lat_speed / speed, -1, 1)) if speed > 4 else 0.0
        abs_slip = abs(slip)
        if grounded:
            if not self.drifting and abs_slip > P["DriftEnterSlip"] and speed > P["DriftMinSpeed"]:
                self.drifting = True
            elif self.drifting and (abs_slip < P["DriftExitSlip"] or speed < P["DriftMinSpeed"] * 0.55):
                self.drifting = False
            if drift_key and speed > P["DriftMinSpeed"]:
                self.drifting = True
        else:
            self.drifting = False

        push = 0.0
        if grounded:
            if throttle > 0 and fwd_speed < P["MaxSpeed"]:
                falloff = clamp((P["MaxSpeed"] - fwd_speed) / P["PushSpeedFalloff"], 0, 1)
                push += P["Accel"] * throttle * falloff
            if brake > 0:
                if fwd_speed > 1:
                    push -= P["Brake"] * brake
                elif fwd_speed > -P["ReverseMaxSpeed"]:
                    push -= P["Accel"] * 0.55 * brake
            if self.drifting:
                push *= 1 - P["DriftThrottleCut"]

        speed_auth = max(P["SteerAuthFloor"], min(speed / P["SteerFullSpeed"], 1.0))
        dir_sign = -1 if fwd_speed < -2 else 1
        drift_mul = P["DriftSteerMul"] if self.drifting else 1.0
        steering_input = steer * P["SteerRate"] * speed_auth * drift_mul * dir_sign
        # Positive input is right; positive yaw is left in this coordinate
        # convention. Damping opposes the measured omega through the hands.
        steer_effort = steering_input + self.omega * P["SteerDamping"]
        steer_effort = clamp(steer_effort, -P["SteerRate"] * 2, P["SteerRate"] * 2)
        differential = steer_effort * P["SteerForce"]
        left_acc = push + differential if grounded else differential
        right_acc = push - differential if grounded else -differential
        if not grounded:
            left_acc = differential
            right_acc = -differential
        left_force = left_acc * MASS
        right_force = right_acc * MASS
        # Match CharacterCoupling: cap each handle, then scale the pair if the
        # combined avatar reaction would exceed its own budget.
        left_force, right_force, reaction = limit_hand_pair(left_force, right_force)
        self.last_push = (left_force + right_force) / (2 * MASS)
        self.last_left_force = left_force
        self.last_right_force = right_force
        self.max_hand_force = max(self.max_hand_force, abs(left_force), abs(right_force))
        self.max_reaction_force = max(self.max_reaction_force, abs(reaction))
        # r x F around Y for the two handle offsets. With left force greater
        # than right, omega becomes negative (a right turn).
        torque_y = HANDLE_X * (right_force - left_force)
        self.omega += torque_y / INERTIA * DT
        self.yaw += self.omega * DT

        drag = -fwd_speed * P["CoastDrag"]
        if throttle < 0.05 and brake < 0.05:
            drag *= 1.7
        if abs(fwd_speed) > 0.5:
            drag -= (1 if fwd_speed > 0 else -1) * P["RollingFriction"]
        grip = P["GripLatDrift"] if self.drifting else P["GripLat"]
        if not grounded:
            grip = 0.15
        lat_acc = -lat_speed * grip
        average_push = (left_force + right_force) / (2 * MASS)
        fwd, right = self.axes()  # use the new frame like the physics loop
        ax = fwd[0] * (average_push + drag) + right[0] * lat_acc
        az = fwd[1] * (average_push + drag) + right[1] * lat_acc
        self.vel[0] += ax * DT
        self.vel[1] += az * DT
        self.pos[0] += self.vel[0] * DT
        self.pos[1] += self.vel[1] * DT

        self.speed, self.fwd, self.lat, self.slip = speed, fwd_speed, lat_speed, slip
        self.last_steer_effort = steer_effort
        self.peak = max(self.peak, speed)

    def report(self):
        return (f"spd {self.speed:6.1f}  yaw {math.degrees(self.yaw):7.1f}  "
                f"omega {self.omega:6.2f}  slip {math.degrees(self.slip):6.1f}  "
                f"drift {str(self.drifting):5}")


def scenario(name, script, seconds=6.0, grounded=True):
    cart = Cart()
    t = 0.0
    while t < seconds:
        throttle, steer, drift, *rest = script(t)
        brake = rest[0] if rest else 0.0
        cart.step(throttle, steer, drift, brake=brake, grounded=grounded)
        t += DT
    print(f"  {name}: {cart.report()}")
    return cart


# Straight push, cornering, drift, coasting, braking/reverse, and airborne effort.
a = scenario("A full push", lambda t: (1, 0, False), 8)
b = scenario("B push then right", lambda t: (1, 0, False) if t < 2 else (1, 1, False), 6)
c = scenario("C push then drift-right", lambda t: (1, 0, False) if t < 2 else (1, 1, True), 6)
d = scenario("D coast", lambda t: (1, 0, False) if t < 3 else (0, 0, False), 10)
g = scenario("G brake to reverse", lambda t: (1, 0, False) if t < 2 else (0, 0, False, 1), 8)
h_fwd = scenario("H1 forward right", lambda t: (1, 0, False) if t < 2 else (1, 1, False), 5)
h_rev = scenario("H2 reverse right", lambda t: (0, 1 if t >= 2 else 0, False, 1), 7)
air = scenario("I airborne differential effort", lambda t: (1, 1, False), 2, grounded=False)

print("\n=== checks ===")
ok = True


def check(condition, message):
    global ok
    if condition:
        print("  pass ", message)
    else:
        print("  FAIL ", message)
        ok = False


check(90 <= a.speed <= 99, f"push reaches the established top-speed band ({a.speed:.1f} studs/s)")
check(b.yaw < 0, f"right hand input turns right through differential force (yaw {math.degrees(b.yaw):.1f})")
check(abs(b.slip) > 0.005, f"cornering produces measurable slip ({math.degrees(abs(b.slip)):.2f} deg)")
check(c.drifting and abs(c.slip) >= abs(b.slip), "drift grip increases slip relative to normal grip")
check(d.speed < 3, f"coasting stops the cart ({d.speed:.2f} studs/s)")
check(g.fwd < -5, f"brake held at rest enters reverse ({g.fwd:.1f} studs/s)")
check(h_fwd.yaw < math.radians(-10), "forward steering keeps the expected sign")
check(h_rev.yaw > math.radians(5), "reverse steering reverses the sign")
check(abs(air.yaw) > 0.001, "airborne differential hand effort still produces torque")
check(a.max_hand_force <= COUPLING["HandMaxForce"] + 1e-6,
      f"hand force stays within budget ({a.max_hand_force:.0f} <= {COUPLING['HandMaxForce']:.0f})")
check(a.max_reaction_force <= COUPLING["ReactionMaxForce"] + 1e-6,
      "avatar reaction force stays within budget")
capped_left, capped_right, capped_reaction = limit_hand_pair(40000, 40000)
check(capped_left == capped_right and abs(capped_reaction) <= COUPLING["ReactionMaxForce"] + 1e-6,
      "paired reaction cap preserves equal/opposite hand forces")
check(abs(a.omega) < 0.01, "straight driving does not inject yaw")

CEILING = P["MaxSpeed"] + AUTHORITY["SpeedTolerance"]
check(CEILING > a.peak, f"authority ceiling clears the simulated legal peak ({CEILING:.0f} > {a.peak:.1f})")

print("\nRESULT:", "all good" if ok else "NEEDS FIXING")
if __name__ == "__main__":
    sys.exit(0 if ok else 1)
