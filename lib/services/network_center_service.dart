import 'dart:convert';
import 'route_probe.dart';
import 'package:http/http.dart' as http;

class DeviceEndpoint {
  final String relayMode;
  final String serverName;

  const DeviceEndpoint({required this.relayMode, required this.serverName});
}

class NetworkCenterService {
  final String baseUrl;
  final String deviceToken;

  NetworkCenterService({required this.baseUrl, required this.deviceToken});

  Future<DeviceEndpoint> fetchDeviceEndpoint() async {
    final uri = Uri.parse(
      '${baseUrl.replaceFirst(RegExp(r'\/$'), '')}/api/public/devices/$deviceToken',
    );
    final response = await http.get(uri).timeout(const Duration(seconds: 15));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('读取设备配置失败：HTTP ${response.statusCode}');
    }
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final payload = body['data'] as Map<String, dynamic>? ?? body;
    return DeviceEndpoint(
      relayMode: (payload['relay_mode'] as String? ?? '').trim(),
      serverName: (payload['server_name'] as String? ?? '').trim(),
    );
  }

  Future<int> uploadCandidates({required List<dynamic> candidates}) async {
    final uri = Uri.parse(
      '${baseUrl.replaceFirst(RegExp(r'\/$'), '')}/api/public/devices/$deviceToken/candidates',
    );
    final response = await http
        .post(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'candidates': candidates
                .map((item) => {'ip': item.ip, 'latency_ms': item.latency})
                .toList(),
          }),
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Network Center 更新失败：HTTP ${response.statusCode}');
    }
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final payload = data['data'] as Map<String, dynamic>? ?? data;
    return (payload['count'] as num?)?.toInt() ?? 0;
  }

  Future<List<String>> checkRoutes() async {
    final uri = Uri.parse(
      '${baseUrl.replaceFirst(RegExp(r'/+$'), '')}/api/public/devices/$deviceToken/probes',
    );
    if (uri.scheme != 'https' &&
        !['localhost', '127.0.0.1'].contains(uri.host)) {
      throw const FormatException('需要 HTTPS');
    }
    final response = await http.get(uri).timeout(const Duration(seconds: 15));
    if (response.statusCode != 200) {
      throw Exception('HTTP ${response.statusCode}');
    }
    final list = (jsonDecode(utf8.decode(response.bodyBytes))['data'] as List)
        .cast<Map<String, dynamic>>();
    if (list.isEmpty) return ['该设备暂无可检测入口'];
    final details = <String>[];
    for (var i = 0; i < list.length; i += 4) {
      final batch = list.skip(i).take(4).toList();
      final reports = await Future.wait(batch.map(probeRoute));
      for (var j = 0; j < batch.length; j++) {
        final r = batch[j], result = reports[j];
        final stage = result['stage'];
        final label = stage == '204'
            ? '可用 ${result['ms']} ms'
            : stage == '不支持'
            ? '暂不支持 ${r['protocol']}'
            : '$stage 失败';
        final ip = r['address'] == r['host'] ? '' : ' · ${r['address']}';
        details.add("${r['profile']} · ${r['host']}$ip\n$label");
      }
      try {
        final post = await http
            .post(
              uri,
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode(reports),
            )
            .timeout(const Duration(seconds: 15));
        if (post.statusCode != 200) throw const FormatException();
      } catch (_) {
        details.add('本批结果未能上报，请重新检测');
      }
    }
    return details;
  }
}
