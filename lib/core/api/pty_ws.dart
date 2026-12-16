import 'opencode_client.dart';
import 'endpoints.dart';

/// The WebSocket URL that streams a PTY session's I/O.
///
/// v2 authorizes the socket with a single-use ticket (valid ~60s) fetched over
/// the already-authenticated REST client, since a WebSocket handshake can't
/// carry the client's Basic auth header. Fetch a fresh URL for every connect —
/// including reconnects.
///
/// A [persistent] terminal accepts one controller at a time, so the socket
/// takes control over from any other client attached to it.
Future<Uri> ptyWebSocketUri({
  required OpencodeClient client,
  required String ptyId,
  String? directory,
  int cursor = 0,
  bool persistent = false,
}) async {
  final ticket = await client.getPtyConnectToken(
    ptyId,
    directory: directory,
    persistent: persistent,
  );
  final base = Uri.parse(client.dio.options.baseUrl);
  return base.replace(
    scheme: base.scheme == 'https' ? 'wss' : 'ws',
    path: persistent
        ? Endpoints.persistentPtyConnect(ptyId)
        : Endpoints.ptyConnect(ptyId),
    queryParameters: {
      'cursor': '$cursor',
      'ticket': ticket,
      if (persistent) 'takeover': 'true',
      if (!persistent) ...OpencodeClient.location(directory),
    },
  );
}
