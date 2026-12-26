import 'package:PiliPlus/http/proxy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('proxy settings retain ports, including the HTTP default port', () {
    expect(parseHttpProxy(' Proxy.Home ', ' 7897 ')?.host, 'proxy.home');
    expect(parseHttpProxy('127.0.0.1', '80')?.port, 80);
    expect(parseHttpProxy('::1', '65535')?.host, '::1');
  });
  test('invalid imported proxy settings cannot inject a second directive', () {
    for (final host in [
      '',
      '.foo',
      'a..b',
      'a:1; DIRECT',
      'host\nother',
      'user@host',
      'http://foo',
      '999.300.1.1',
      'host/path',
    ]) {
      expect(parseHttpProxy(host, '7897'), isNull, reason: host);
    }
    for (final port in ['0', '65536', '-3', '1;DIRECT', '', '0x10']) {
      expect(parseHttpProxy('localhost', port), isNull, reason: port);
    }
  });
}
