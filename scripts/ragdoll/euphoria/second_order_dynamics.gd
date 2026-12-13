# Unconditionally stable Second-Order Dynamics solver (t3ssel8r parameterization: f, zeta, r).
# Uses semi-implicit Euler with automatic T_crit substepping so arbitrary frame spikes never diverge.
class_name SecondOrderDynamics
extends RefCounted

const PRESET_ALERT := Vector3(3.5, 0.75, 0.5)
const PRESET_STUNNED := Vector3(1.8, 0.55, -0.5)
const PRESET_EXHAUSTED := Vector3(1.1, 1.15, 0.0)
const PRESET_ARM_SWING := Vector3(2.4, 0.45, 0.8)
const MAX_SUBSTEPS := 16


class Scalar extends RefCounted:
	var xp := 0.0
	var y := 0.0
	var yd := 0.0
	var k1 := 0.0
	var k2 := 0.0
	var k3 := 0.0
	var t_crit := 0.01

	func _init(f := 2.5, z := 0.75, r := 0.0, x0 := 0.0) -> void:
		set_params(f, z, r)
		reset(x0)

	func set_params(f: float, z: float, r: float) -> void:
		var ff := maxf(f, 0.05)
		var zz := maxf(z, 0.01)
		k1 = zz / (PI * ff)
		k2 = 1.0 / ((TAU * ff) * (TAU * ff))
		k3 = r * zz / (TAU * ff)
		t_crit = maxf(0.8 * (sqrt(4.0 * k2 + k1 * k1) - k1), 1e-4)

	func reset(x0 := 0.0) -> void:
		xp = x0
		y = x0
		yd = 0.0

	func step(dt: float, x: float, xd := NAN) -> float:
		if dt <= 1e-6:
			return y
		var cdt := minf(dt, 0.1)
		var vel := (x - xp) / cdt if is_nan(xd) else xd
		xp = x
		var iters := clampi(ceili(cdt / t_crit), 1, MAX_SUBSTEPS)
		var sdt := cdt / float(iters)
		for _i in iters:
			y += sdt * yd
			var acc := (x + k3 * vel - y - k1 * yd) / k2
			yd += sdt * acc
		return y


class Vec3 extends RefCounted:
	var xp := Vector3.ZERO
	var y := Vector3.ZERO
	var yd := Vector3.ZERO
	var k1 := 0.0
	var k2 := 0.0
	var k3 := 0.0
	var t_crit := 0.01

	func _init(f := 2.5, z := 0.75, r := 0.0, x0 := Vector3.ZERO) -> void:
		set_params(f, z, r)
		reset(x0)

	func set_params(f: float, z: float, r: float) -> void:
		var ff := maxf(f, 0.05)
		var zz := maxf(z, 0.01)
		k1 = zz / (PI * ff)
		k2 = 1.0 / ((TAU * ff) * (TAU * ff))
		k3 = r * zz / (TAU * ff)
		t_crit = maxf(0.8 * (sqrt(4.0 * k2 + k1 * k1) - k1), 1e-4)

	func reset(x0 := Vector3.ZERO) -> void:
		xp = x0
		y = x0
		yd = Vector3.ZERO

	func step(dt: float, x: Vector3, xd := Vector3.INF) -> Vector3:
		if dt <= 1e-6:
			return y
		var cdt := minf(dt, 0.1)
		var vel := xd if xd.is_finite() else (x - xp) / cdt
		xp = x
		var iters := clampi(ceili(cdt / t_crit), 1, MAX_SUBSTEPS)
		var sdt := cdt / float(iters)
		for _i in iters:
			y += sdt * yd
			var acc := (x + k3 * vel - y - k1 * yd) / k2
			yd += sdt * acc
		return y


class Quat extends RefCounted:
	var xp := Quaternion.IDENTITY
	var y := Quaternion.IDENTITY
	var yd := Vector3.ZERO
	var k1 := 0.0
	var k2 := 0.0
	var k3 := 0.0
	var t_crit := 0.01

	func _init(f := 2.5, z := 0.75, r := 0.0, x0 := Quaternion.IDENTITY) -> void:
		set_params(f, z, r)
		reset(x0)

	func set_params(f: float, z: float, r: float) -> void:
		var ff := maxf(f, 0.05)
		var zz := maxf(z, 0.01)
		k1 = zz / (PI * ff)
		k2 = 1.0 / ((TAU * ff) * (TAU * ff))
		k3 = r * zz / (TAU * ff)
		t_crit = maxf(0.8 * (sqrt(4.0 * k2 + k1 * k1) - k1), 1e-4)

	func reset(x0 := Quaternion.IDENTITY) -> void:
		xp = x0.normalized()
		y = xp
		yd = Vector3.ZERO

	func step(dt: float, x: Quaternion, xd := Vector3.INF) -> Quaternion:
		if dt <= 1e-6:
			return y
		var cdt := minf(dt, 0.1)
		var xn := x.normalized()
		var vel := xd if xd.is_finite() else _axis_angle(xn * xp.inverse()) / cdt
		xp = xn
		var iters := clampi(ceili(cdt / t_crit), 1, MAX_SUBSTEPS)
		var sdt := cdt / float(iters)
		for _i in iters:
			var ang := yd * sdt
			if ang.length_squared() > 1e-12:
				y = (Quaternion(ang.normalized(), ang.length()) * y).normalized()
			var err := _axis_angle(xn * y.inverse())
			var acc := (err + vel * k3 - yd * k1) / k2
			yd = (yd + acc * sdt).limit_length(12.0)
		return y

	static func _axis_angle(r: Quaternion) -> Vector3:
		if r.w < 0.0:
			r = -r
		var v := Vector3(r.x, r.y, r.z)
		var s := v.length()
		if s < 1e-7:
			return v * 2.0
		return v / s * (2.0 * atan2(s, r.w))
