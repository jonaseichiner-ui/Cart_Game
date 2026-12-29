#!/usr/bin/env python3
"""
sim_check.py — flat-ground reimplementation of the CartDrive force model.

All tunables are PARSED out of src/shared/CartConfig.luau (Physics, Upgrades,
Coupling, Authority), so tuning the game changes the test — there are no
hand-copied numbers to drift. Slopes, airtime, the loop and the
AlignOrientation yaw lag are Studio-only behaviour this 2D model does not
claim to cover; it covers thrust/brake/reverse, grip/drift, scoring inputs
and the upgrade heat model.

Exits non-zero if any assertion fails (CI relies on this).

Run:  python3 tools/sim_check.py
"""
import math
import pathlib
import re
import sys

# ── CartConfig, parsed (never hand-copied) ───────────────────────────────────
CONFIG_PATH = pathlib.Path(__file__).resolve().parent.parent / "src/shared/CartConfig.luau"


def _section(src, marker):
    start = src.index(marker)
    return src[start:src.index("\n}\n", start)]


def _numbers(section):
    return {k: float(v) for k, v in re.findall(r"(\w+)\s*=\s*(-?[\d.]+)", section)}


def _need(table, keys, section):
    missing = [k for k in keys if k not in table]
    if missing:
        raise SystemExit(f"sim_check: {section} missing keys in CartConfig.luau: {missing}")
    return table


_src = CONFIG_PATH.read_text()
P = _need(_numbers(_section(_src, "CartConfig.Physics = {")),
          ["MaxSpeed", "Accel", "Brake", "CoastDrag", "RollingFriction", "GripLat",
           "GripLatDrift", "GripLatAir", "Downforce", "SteerRate", "SteerFullSpeed",
           "SteerAuthFloor", "DriftSteerMul", "DriftEnterSlip", "DriftExitSlip",
           "DriftMinSpeed", "ReverseMaxSpeed", "AirSpeedForHang"], "Physics")
AFTERBURNER = _need(_numbers(_section(_src, "Afterburner = {")),
                    ["Accel", "MaxSpeedBonus", "HeatRate", "CoolRate", "OverheatCooldown"],
                    "Upgrades.Afterburner")
THRUSTER = _need(_numbers(_section(_src, "DriftThruster = {")),
                 ["LateralAccel", "MinSlip", "MinSpeed"], "Upgrades.DriftThruster")
COUPLING = _need(_numbers(_section(_src, "CartConfig.Coupling = {")),
                 ["PushResponsiveness", "HangResponsiveness", "PushMaxForce", "HangMaxForce"],
                 "Coupling")
AUTHORITY = _need(_numbers(_section(_src, "CartConfig.Authority = {")),
                  ["SpeedTolerance"], "Authority")

DT = 1 / 60


class Cart:
    def __init__(self, afterburner=False, thrusters=False):
        self.pos = [0.0, 0.0]
        self.vel = [0.0, 0.0]
        self.yaw = 0.0
        self.drifting = False
        self.speed = self.fwd = self.lat = self.slip = 0.0
        # v0.4 upgrades
        self.afterburner = afterburner
        self.thrusters = thrusters
        self.heat = 0.0
        self.locked = 0.0
        self.firing = False
        self.thrusting = False
        self.peak = 0.0

    def right_up(self):
        # up = +Y, fwd = Ry(yaw) * (0,0,-1)
        fwd = (-math.sin(self.yaw), -math.cos(self.yaw))
        right = (math.cos(self.yaw), -math.sin(self.yaw))  # fwd x up
        return fwd, right

    def step(self, throttle, steer, drift_key, boost=False, brake=0.0):
        fwd, right = self.right_up()
        vx, vz = self.vel
        fwd_speed = vx * fwd[0] + vz * fwd[1]
        lat_speed = vx * right[0] + vz * right[1]
        speed = math.hypot(vx, vz)

        speed_auth = max(P["SteerAuthFloor"], min(speed / P["SteerFullSpeed"], 1.0))
        steer_rate = P["SteerRate"] * speed_auth * (P["DriftSteerMul"] if self.drifting else 1.0)
        # Steering reverses in reverse gear (mirrors CartDrive's dirSign).
        # This sim is flat-ground only: grounded is always true here.
        dir_sign = -1 if fwd_speed < -2 else 1
        if abs(steer) > 0.02:
            self.yaw -= steer * steer_rate * DT * dir_sign

        slip = math.asin(max(-1.0, min(1.0, lat_speed / speed))) if speed > 4 else 0.0
        a = abs(slip)
        if not self.drifting and a > P["DriftEnterSlip"] and speed > P["DriftMinSpeed"]:
            self.drifting = True
        elif self.drifting and (a < P["DriftExitSlip"] or speed < P["DriftMinSpeed"] * 0.55):
            self.drifting = False
        if drift_key and speed > P["DriftMinSpeed"]:
            self.drifting = True

        # ── afterburner ──────────────────────────────────────────────────
        # Mirrors CartUpgrades.step: firing needs boost + throttle (the sim is
        # always grounded), and heat keeps cooling during the lockout.
        boost_acc = 0.0
        cap = P["MaxSpeed"]
        if self.afterburner:
            self.firing = False
            if self.locked > 0:
                self.locked = max(0.0, self.locked - DT)
                self.heat = max(0.0, self.heat - AFTERBURNER["CoolRate"] * DT)
            elif boost and throttle > 0.05:
                self.firing = True
                self.heat += AFTERBURNER["HeatRate"] * DT
                if self.heat >= 100:
                    self.heat = 100
                    self.locked = AFTERBURNER["OverheatCooldown"]
                    self.firing = False
            else:
                self.heat = max(0.0, self.heat - AFTERBURNER["CoolRate"] * DT)
            if self.firing and fwd_speed < P["MaxSpeed"] + AFTERBURNER["MaxSpeedBonus"]:
                boost_acc = AFTERBURNER["Accel"]
                cap = P["MaxSpeed"] + AFTERBURNER["MaxSpeedBonus"]

        thrust = 0.0
        if throttle > 0 and fwd_speed < cap:
            thrust = P["Accel"] * throttle + boost_acc
        if brake > 0:
            if fwd_speed > 1:
                thrust -= P["Brake"] * brake
            elif fwd_speed > -P["ReverseMaxSpeed"]:
                thrust -= P["Accel"] * 0.55 * brake

        drag = -fwd_speed * P["CoastDrag"]
        if throttle < 0.05 and brake < 0.05:
            drag *= 1.7
        if abs(fwd_speed) > 0.5:
            drag -= (1 if fwd_speed > 0 else -1) * P["RollingFriction"]

        grip = P["GripLatDrift"] if self.drifting else P["GripLat"]
        lat_acc = -lat_speed * grip

        # ── drift thrusters ─────────────────────────────────────────────
        self.thrusting = False
        extra = 0.0
        if self.thrusters and self.drifting and abs(slip) > THRUSTER["MinSlip"] \
                and speed > THRUSTER["MinSpeed"]:
            # push the way the cart is already sliding -> the slide deepens
            extra = (1 if slip >= 0 else -1) * THRUSTER["LateralAccel"]
            self.thrusting = True

        fwd, right = self.right_up()  # yaw moved, use the new frame like the real loop
        ax = fwd[0] * (thrust + drag) + right[0] * (lat_acc + extra)
        az = fwd[1] * (thrust + drag) + right[1] * (lat_acc + extra)
        self.vel[0] += ax * DT
        self.vel[1] += az * DT
        self.pos[0] += self.vel[0] * DT
        self.pos[1] += self.vel[1] * DT

        self.speed, self.fwd, self.lat, self.slip = speed, fwd_speed, lat_speed, slip
        self.peak = max(self.peak, speed)

    def report(self):
        return (f"spd {self.speed:6.1f}  fwd {self.fwd:6.1f}  lat {self.lat:6.1f}  "
                f"slip {math.degrees(self.slip):6.1f}deg  drift {str(self.drifting):5}  "
                f"yaw {math.degrees(self.yaw):7.1f}  pos ({self.pos[0]:7.1f},{self.pos[1]:7.1f})")


def scenario(name, script, seconds=6.0, **kw):
    print(f"\n=== {name} ===")
    cart = Cart(**kw)
    t = 0.0
    next_print = 0.0
    while t < seconds:
        vals = script(t)
        throttle, steer, drift, boost = vals[:4]
        brake = vals[4] if len(vals) > 4 else 0.0
        cart.step(throttle, steer, drift, boost, brake=brake)
        if t >= next_print:
            print(f"  t={t:4.1f}  {cart.report()}")
            next_print += seconds / 6
        t += DT
    return cart


# A) flat-out straight line — does it actually reach MaxSpeed?
a = scenario("A. full throttle, no steering (target ~93-96)", lambda t: (1.0, 0.0, False, False))

# B) accelerate then steer right — does it turn right, and lose speed sanely?
b = scenario("B. 2s throttle, then steer right 4s",
             lambda t: (1.0, 0.0, False, False) if t < 2 else (1.0, 1.0, False, False))

# C) same but with the drift key — more slip, more rotation
c = scenario("C. 2s throttle, then drift + steer right",
             lambda t: (1.0, 0.0, False, False) if t < 2 else (1.0, 1.0, True, False))

# D) coast to a stop
d = scenario("D. 3s throttle then coast", lambda t: (1.0, 0.0, False, False) if t < 3 else (0.0, 0.0, False, False), 10)

# E) the drift thruster — same drift, but the pods fire into the slide
e = scenario("E. drift + thrusters fitted (slide should deepen)",
             lambda t: (1.0, 0.0, False, False) if t < 2 else (1.0, 1.0, True, False),
             **dict(thrusters=True))

# F) afterburner: how fast does it actually go, and does it lock out?
f = scenario("F. afterburner held from 2s (heat -> lockout)",
             lambda t: (1.0, 0.0, False, t >= 2.0), 9, **dict(afterburner=True))

# G) brake from speed settles into reverse (CartDrive brake/reverse branch)
g = scenario("G. throttle 2s, then brake held (should reverse)",
             lambda t: (1.0, 0.0, False, False) if t < 2 else (0.0, 0.0, False, False, 1.0), 7)

# H) steering while reversing turns the nose the opposite way (dirSign)
h_fwd = scenario("H1. forward + steer right (yaw should go negative)",
                 lambda t: (1.0, 0.0, False, False) if t < 2 else (1.0, 1.0, False, False), 4)
h_rev = scenario("H2. reverse + steer right (yaw should go positive)",
                 lambda t: (0.0, 1.0 if t >= 2 else 0.0, False, False, 1.0), 5)

# ── assertions ───────────────────────────────────────────────────────────────
print("\n=== checks ===")
ok = True
if not (85 <= a.speed <= 99):
    print(f"  FAIL top speed {a.speed:.1f} is not near MaxSpeed 96"); ok = False
else:
    print(f"  pass  top speed {a.speed:.1f} lands on MaxSpeed")

if b.yaw >= 0:
    print("  FAIL steering right did not decrease yaw (cart would turn left)"); ok = False
else:
    print(f"  pass  steering right yaw {math.degrees(b.yaw):.0f} deg (negative = right turn)")

if not (abs(math.degrees(b.slip)) > 0.5):
    print("  FAIL no slip while cornering - grip is too high to ever drift"); ok = False
else:
    print(f"  pass  cornering slip {abs(math.degrees(b.slip)):.1f} deg")

if not c.drifting or abs(c.slip) <= abs(b.slip):
    print("  FAIL drift key does not increase slip"); ok = False
else:
    print(f"  pass  drift slip {math.degrees(abs(c.slip)):.1f} deg vs grip {math.degrees(abs(b.slip)):.1f} deg")

if d.speed > 3:
    print(f"  FAIL cart does not coast to a stop ({d.speed:.1f})"); ok = False
else:
    print(f"  pass  coasts to rest ({d.speed:.2f} studs/s)")

# ── v0.4 upgrade checks ──────────────────────────────────────────────────────
if not e.thrusting:
    print("  FAIL drift thrusters never fired in scenario E"); ok = False
else:
    print(f"  pass  drift thrusters fired (slip {math.degrees(abs(e.slip)):.1f} deg vs padless drift {math.degrees(abs(c.slip)):.1f} deg)")

if abs(e.slip) <= abs(c.slip):
    print("  FAIL thrusters do not deepen the slide - the sign is wrong"); ok = False
else:
    print(f"  pass  thrusters deepen the slide by {math.degrees(abs(e.slip) - abs(c.slip)):.1f} deg")

if abs(e.slip) > math.radians(60):
    print(f"  FAIL slide {math.degrees(abs(e.slip)):.0f} deg is past recoverable - tuned too hard"); ok = False
else:
    print("  pass  slide stays recoverable")

if f.peak <= a.speed + 8:
    print(f"  FAIL afterburner only adds {f.peak - a.speed:.1f} studs/s"); ok = False
else:
    print(f"  pass  afterburner peak {f.peak:.1f} studs/s (base {a.speed:.1f}, +{f.peak - a.speed:.1f})")

if f.locked <= 0:
    print("  FAIL holding boost never overheats - no lockout"); ok = False
else:
    print(f"  pass  overheats and locks out ({f.heat:.0f} heat, {f.locked:.1f}s left)")

if not (0 <= f.heat <= 100):
    print(f"  FAIL heat out of range: {f.heat:.1f}"); ok = False
else:
    print("  pass  heat stays in 0-100")

if not (g.fwd < -5):
    print(f"  FAIL brake never reverses the cart (fwd {g.fwd:.1f})"); ok = False
else:
    print(f"  pass  brake settles into reverse (fwd {g.fwd:.1f})")

if not (h_fwd.yaw < math.radians(-20)):
    print(f"  FAIL forward steer-right yaw {math.degrees(h_fwd.yaw):.0f} deg is not rightward"); ok = False
else:
    print(f"  pass  forward steer-right yaw {math.degrees(h_fwd.yaw):.0f} deg")

if not (h_rev.yaw > math.radians(10)):
    print(f"  FAIL reverse steer-right yaw {math.degrees(h_rev.yaw):.0f} deg did not reverse sign"); ok = False
else:
    print(f"  pass  reverse steer-right yaw {math.degrees(h_rev.yaw):.0f} deg (sign flipped)")

# authority ceiling must sit above what the sim can actually reach, or honest
# players get flagged for driving well
CEILING = P["MaxSpeed"] + AFTERBURNER["MaxSpeedBonus"] + AUTHORITY["SpeedTolerance"]
if CEILING <= f.peak:
    print(f"  FAIL authority ceiling {CEILING:.0f} is below the legal peak {f.peak:.1f}"); ok = False
else:
    print(f"  pass  authority ceiling {CEILING:.0f} clears the legal peak {f.peak:.1f} by {CEILING - f.peak:.1f}")

print("\nRESULT:", "all good" if ok else "NEEDS FIXING")

if __name__ == "__main__":
    sys.exit(0 if ok else 1)
