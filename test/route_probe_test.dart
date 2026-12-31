import 'package:flutter_test/flutter_test.dart';
import 'package:cfprefect/services/route_probe.dart';

void main() {
  test('Unimplemented protocols must not appear healthy', () async {
    for (final protocol in ['hysteria2', 'vless-reality']) {
      final result = await probeRoute({'id': 'route', 'protocol': protocol});
      expect(result['stage'], '不支持');
    }
  });
  test('Invalid credentials are not echoed', () async {
    final result = await probeRoute({
      'id': 'route',
      'protocol': 'vless-ws',
      'uuid': 'invalid-secret',
    });
    expect(result['stage'], '配置');
    expect(result.keys, unorderedEquals(['id', 'stage', 'ms']));
    expect(result.toString(), isNot(contains('invalid-secret')));
  });
}
