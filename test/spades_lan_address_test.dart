import 'package:flutter_test/flutter_test.dart';
import 'package:idle_plaza/src/spades/net/net.dart';

void main() {
  test('Wi-Fi address wins over mobile data, whatever the order', () {
    expect(
      pickLanAddress([('rmnet_data1', '10.45.2.9'), ('wlan0', '192.168.1.23')]),
      '192.168.1.23',
    );
    expect(
      pickLanAddress([('ccmni1', '100.88.4.2'), ('wlan0', '10.0.0.7')]),
      '10.0.0.7',
    );
  });
  test('skips loopback and link-local; null when nothing usable', () {
    expect(
      pickLanAddress([('lo', '127.0.0.1'), ('wlan0', '169.254.3.3')]),
      isNull,
    );
    expect(pickLanAddress([]), isNull);
  });
  test('falls back to a mobile-only address rather than nothing', () {
    expect(pickLanAddress([('rmnet0', '10.1.1.1')]), '10.1.1.1');
  });
  test('hotspot and ethernet names count as LAN', () {
    expect(
      pickLanAddress([('rmnet0', '10.1.1.1'), ('ap0', '192.168.43.1')]),
      '192.168.43.1',
    );
  });
}
