#!/usr/bin/env python3
"""
sim_check.py — 1:1 reimplementation of the CartDrive force model in Python.

This is not a substitute for testing in Studio; it exists to catch the class of
bug you cannot see in a script editor: inverted signs, grip that adds energy,
a drift state that never leaves, top speed that never arrives.

Run:  python3 tools/sim_check.py
"""
import math

# ── CartConfig.Physics ───────────────────────────────────────────────────────
P = dict(
    MaxSpeed=96.0, Accel=145.0, Brake=132.0, CoastDrag=1.5, RollingFriction=4.0,
    GripLat=17.0, GripLatDrift=6.0, Downforce=22.0,
    SteerRate=1.75, SteerFullSpeed=34.0, SteerAuthFloor=0.45, DriftSteerMul=1.35,
    DriftEnterSlip=0.30, DriftExitSlip=0.12, DriftMinSpeed=24.0,
    ReverseMaxSpeed=26.0,
)

# ── CartConfig.Upgrades ──────────────────────────────────────────────────────
AFTERBURNER = dict(Accel=95.0, MaxSpeedBonus=26.0, HeatRate=34.0, CoolRate=24.0,
                   OverheatCooldown=1.8)
THRUSTER = dict(LateralAccel=62.0, MinSlip=0.12, MinSpeed=26.0)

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

    def step(self, throttle, steer, drift_key, boost=False):
        fwd, right = self.right_up()
        vx, vz = self.vel
        fwd_speed = vx * fwd[0] + vz * fwd[1]
        lat_speed = vx * right[0] + vz * right[1]
        speed = math.hypot(vx, vz)

        speed_auth = max(P["SteerAuthFloor"], min(speed / P["SteerFullSpeed"], 1.0))
        steer_rate = P["SteerRate"] * speed_auth * (P["DriftSteerMul"] if self.drifting else 1.0)
        if abs(steer) > 0.02:
            self.yaw -= steer * steer_rate * DT

        slip = math.asin(max(-1.0, min(1.0, lat_speed / speed))) if speed > 4 else 0.0
        a = abs(slip)
        if not self.drifting and a > P["DriftEnterSlip"] and speed > P["DriftMinSpeed"]:
            self.drifting = True
        elif self.drifting and (a < P["DriftExitSlip"] or speed < P["DriftMinSpeed"] * 0.55):
            self.drifting = False
        if drift_key and speed > P["DriftMinSpeed"]:
            self.drifting = True

        # ── afterburner ──────────────────────────────────────────────────
        boost_acc = 0.0
        cap = P["MaxSpeed"]
        if self.afterburner:
            if self.locked > 0:
                self.locked = max(0.0, self.locked - DT)
                self.firing = False
            else:
                self.firing = bool(boost)
                if self.firing:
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

        drag = -fwd_speed * P["CoastDrag"]
        if throttle < 0.05:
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
        throttle, steer, drift, boost = script(t)
        cart.step(throttle, steer, drift, boost)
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

# authority ceiling must sit above what the sim can actually reach, or honest
# players get flagged for driving well
CEILING = P["MaxSpeed"] + AFTERBURNER["MaxSpeedBonus"] + 45.0
if CEILING <= f.peak:
    print(f"  FAIL authority ceiling {CEILING:.0f} is below the legal peak {f.peak:.1f}"); ok = False
else:
    print(f"  pass  authority ceiling {CEILING:.0f} clears the legal peak {f.peak:.1f} by {CEILING - f.peak:.1f}")

print("\nRESULT:", "all good" if ok else "NEEDS FIXING")
