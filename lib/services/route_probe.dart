import 'dart:async';
import 'dart:convert';
import 'dart:io';

const _exitHost = 'cp.cloudflare.com';

// Single fixed HTTPS request. The loopback pair adapts WebSocket frames to
// SecureSocket without exposing a listening proxy or accepting arbitrary URLs.
Future<void> _checkExit(WebSocket ws, List<int> uuid) async {
  final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  Socket? local;
  Socket? bridge;
  SecureSocket? tls;
  try {
    final incoming = server.first;
    local = await Socket.connect(
      server.address,
      server.port,
      timeout: const Duration(seconds: 2),
    );
    final peer = bridge = await incoming.timeout(const Duration(seconds: 2));
    await server.close();
    if (peer.remotePort != local.port) {
      throw const SocketException('unexpected peer');
    }
    final host = ascii.encode(_exitHost);
    ws.add(<int>[0, ...uuid, 0, 1, 1, 187, 2, host.length, ...host]);
    peer.listen(ws.add, onError: (_) => peer.destroy(), cancelOnError: true);
    var skip = 2;
    ws.listen(
      (chunk) {
        if (chunk is! List<int>) {
          peer.destroy();
          return;
        }
        var offset = 0;
        while (skip > 0 && offset < chunk.length) {
          final b = chunk[offset++];
          if (skip == 2 && b != 0 || skip == 1 && b != 0) {
            peer.destroy();
            return;
          }
          skip--;
        }
        if (offset < chunk.length) peer.add(chunk.sublist(offset));
      },
      onDone: peer.destroy,
      onError: (_) => peer.destroy(),
      cancelOnError: true,
    );
    tls = await SecureSocket.secure(
      local,
      host: _exitHost,
    ).timeout(const Duration(seconds: 6));
    tls.write(
      'GET /generate_204 HTTP/1.1\r\nHost: $_exitHost\r\nConnection: close\r\n\r\n',
    );
    await tls.flush();
    final status = await tls
        .cast<List<int>>()
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first
        .timeout(const Duration(seconds: 5));
    if (!RegExp(r'^HTTP/1\.[01] 204(?: |$)').hasMatch(status)) {
      throw const FormatException();
    }
  } finally {
    await server.close();
    tls?.destroy();
    if (tls == null) local?.destroy();
    bridge?.destroy();
  }
}

Future<Map<String, dynamic>> probeRoute(Map<String, dynamic> route) async {
  final clock = Stopwatch()..start();
  var stage = '配置';
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  Socket? socket;
  SecureSocket? secure;
  WebSocket? ws;
  try {
    if (route['protocol'] != 'vless-ws') {
      stage = '不支持';
    } else {
      final id = (route['uuid'] as String).replaceAll('-', '');
      if (!RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(id)) {
        throw const FormatException();
      }
      final bytes = List.generate(
        16,
        (i) => int.parse(id.substring(2 * i, 2 * i + 2), radix: 16),
      );
      final host = route['host'] as String;
      final port = route['port'] as int;
      final uri = Uri(
        scheme: 'wss',
        host: host,
        port: port,
        path: route['path'] as String,
      );
      stage = 'DNS';
      final ips = await InternetAddress.lookup(
        route['address'] as String,
      ).timeout(const Duration(seconds: 4));
      final target = ips.firstWhere(
        (ip) => ip.type == InternetAddressType.IPv4,
        orElse: () => ips.first,
      );
      stage = 'TCP';
      socket = await Socket.connect(
        target,
        port,
        timeout: const Duration(seconds: 5),
      );
      stage = 'TLS';
      final conn = secure = await SecureSocket.secure(
        socket,
        host: host,
      ).timeout(const Duration(seconds: 5));
      stage = 'WebSocket';
      var used = false;
      client.connectionFactory = (url, _, _) async {
        if (used || url.host != host || url.port != port) {
          throw const FormatException();
        }
        used = true;
        return ConnectionTask.fromSocket(
          Future<Socket>.value(conn),
          conn.destroy,
        );
      };
      ws = await WebSocket.connect(
        uri.toString(),
        customClient: client,
        compression: CompressionOptions.compressionOff,
      ).timeout(const Duration(seconds: 5));
      stage = '代理出口';
      await _checkExit(ws, bytes);
      stage = '204';
    }
  } catch (_) {
    // Only bounded stage names are sent to Network Center, never errors or credentials.
  } finally {
    if (ws != null) unawaited(ws.close().catchError((_) {}));
    client.close(force: true);
    secure?.destroy();
    if (secure == null) socket?.destroy();
  }
  return {
    'id': route['id'],
    'stage': stage,
    'ms': clock.elapsedMilliseconds.clamp(0, 120000),
  };
}
