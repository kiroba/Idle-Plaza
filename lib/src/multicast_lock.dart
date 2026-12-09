import 'package:flutter/services.dart';

/// Holds Android's Wi-Fi multicast lock so LAN table broadcasts are not
/// dropped. Safe to call anywhere: it does nothing (and never throws) off
/// Android or under tests.
class MulticastLock {
  static const _ch = MethodChannel('idle_plaza/multicast');
  static int _users = 0;

  static Future<void> acquire() async {
    _users++;
    try {
      await _ch.invokeMethod('acquire');
    } catch (_) {}
  }

  static Future<void> release() async {
    if (_users > 0) _users--;
    if (_users > 0) return;
    try {
      await _ch.invokeMethod('release');
    } catch (_) {}
  }
}
