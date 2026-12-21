import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';

/// Batch 314 (#27 VR / #31 gyro parallax): pure layout
/// and motion math plus the native gyroscope channel.
///
/// No sensors plugin is vendored, so rotation rates come
/// from a small EventChannel implemented in MainActivity
/// (SensorManager TYPE_GYROSCOPE) and AppDelegate
/// (CMMotionManager). On platforms without the channel
/// (desktop, tests) the stream simply never emits and
/// every consumer keeps its neutral pose — VR still
/// renders split-screen, parallax just stays still.

/// One eye's placement inside the VR surface.
class VrEyeLayout {
  const VrEyeLayout({
    required this.leftEye,
    required this.rightEye,
    required this.eyeScale,
  });

  /// Rect each eye's picture occupies (already shrunk by
  /// [VrLayout.screenScale] and shifted by the IPD offset).
  final Rect leftEye;
  final Rect rightEye;

  /// Uniform scale applied to the picture inside an eye.
  final double eyeScale;
}

abstract final class VrLayout {
  /// Resolution cap for VR rendering: each eye is laid
  /// out at most this wide (logical px) so the texture
  /// work stays bounded on high-density phones.
  static const double maxEyeWidth = 960;

  /// Computes the split-screen eye rects.
  ///
  /// [ipd] is a -1..1 user offset (0 = centred in each
  /// half); [screenScale] 0.5..1 shrinks the picture
  /// inside its half for headsets with a narrower field.
  static VrEyeLayout compute(
    Size size, {
    double ipd = 0,
    double screenScale = 0.9,
  }) {
    final halfWidth = size.width / 2;
    final scale = screenScale.clamp(0.5, 1.0);
    final eyeWidth = math.min(halfWidth * scale, maxEyeWidth);
    final eyeHeight = size.height * scale;
    final ipdShift = ipd.clamp(-1.0, 1.0) * halfWidth * 0.12;
    final top = (size.height - eyeHeight) / 2;
    Rect eye(double halfLeft, double shift) => Rect.fromLTWH(
      halfLeft + (halfWidth - eyeWidth) / 2 + shift,
      top,
      eyeWidth,
      eyeHeight,
    );
    return VrEyeLayout(
      leftEye: eye(0, -ipdShift),
      rightEye: eye(halfWidth, ipdShift),
      eyeScale: scale,
    );
  }

  /// Barrel-distortion approximation factor for an eye:
  /// a slight outward scale + perspective tilt. A true
  /// lens shader is out of scope; this only counteracts
  /// the pincushion feel of cheap cardboard lenses.
  static ({double scale, double perspective}) barrel(bool enabled) =>
      enabled ? (scale: 1.06, perspective: 0.0006) : (scale: 1, perspective: 0);
}

/// Integrates gyroscope rotation rates (rad/s) into a
/// clamped 2D parallax offset. Pure and unit-testable;
/// the widget feeds it channel events.
class GyroParallax {
  GyroParallax({this.sensitivity = 1});

  double sensitivity;

  /// Current head offset in radians (yaw, pitch),
  /// relative to the last [recenter].
  Offset _offset = Offset.zero;
  Offset get offset => _offset;

  /// Max look-around angle before clamping (radians).
  static const double maxAngle = 0.6;

  /// Feeds one rotation-rate sample. [dtSeconds] is the
  /// time since the previous sample; samples with a
  /// non-positive or absurd dt are ignored so a stalled
  /// sensor cannot teleport the picture.
  void addSample({
    required double yawRate,
    required double pitchRate,
    required double dtSeconds,
  }) {
    if (dtSeconds <= 0 || dtSeconds > 0.5) return;
    _offset = Offset(
      (_offset.dx + yawRate * dtSeconds * sensitivity).clamp(
        -maxAngle,
        maxAngle,
      ),
      (_offset.dy + pitchRate * dtSeconds * sensitivity).clamp(
        -maxAngle,
        maxAngle,
      ),
    );
  }

  void recenter() => _offset = Offset.zero;

  /// Pixel translation for a surface of [size]: the
  /// picture moves opposite the head turn (looking left
  /// reveals the right side), scaled by [strength] px
  /// per radian. VR uses a larger strength than the
  /// flat parallax mode.
  Offset translationFor(Size size, {double strength = 60}) {
    return Offset(-_offset.dx * strength, _offset.dy * strength);
  }

  /// Extra scale so translating never exposes an edge:
  /// grows with the current offset magnitude.
  double get edgeSafeScale => 1 + _offset.distance * 0.12;
}

/// Native gyroscope event stream. Events are maps with
/// `yaw` / `pitch` rotation rates (rad/s) and `t`
/// (milliseconds, monotonic-ish). Missing channel =
/// empty stream.
abstract final class GyroSensor {
  static const _channel = EventChannel('com.anikumo.app/gyro');

  static Stream<({double yaw, double pitch, int tMs})> get stream {
    return _channel
        .receiveBroadcastStream()
        .map((event) {
          final map = (event as Map).cast<Object?, Object?>();
          double numOf(Object? v) => v is num ? v.toDouble() : 0;
          return (
            yaw: numOf(map['yaw']),
            pitch: numOf(map['pitch']),
            tMs: (map['t'] as num?)?.toInt() ?? 0,
          );
        })
        .handleError((Object _) {});
  }
}
