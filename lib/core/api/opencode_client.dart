import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../models/attachment.dart';
import '../models/file_node.dart';
import '../models/form.dart';
import '../models/message.dart';
import '../models/permission.dart';
import '../models/project.dart';
import '../models/provider.dart';
import '../models/server_connection.dart';
import '../models/session.dart';
import '../models/terminal.dart';
import '../models/vcs.dart';
import '../../shared/chunked_async.dart';
import 'endpoints.dart';
import '../models/job.dart';

class OpencodeApiException implements Exception {
  OpencodeApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => 'OpencodeApiException($statusCode): $message';
}

/// Thrown by [OpencodeClient.info] when the server answers but is not an
/// opencode v2 server. A v1 server serves its web UI for every `/api/*` path,
/// so the probe gets HTML back instead of JSON.
class UnsupportedServerException extends OpencodeApiException {
  UnsupportedServerException(super.message);
}

class ServerInfo {
  const ServerInfo({required this.version});

  final String version;

  int? get major => int.tryParse(version.split('.').first);

  factory ServerInfo.fromJson(Map<String, dynamic> json) =>
      ServerInfo(version: (json['version'] ?? '').toString());
}

/// One page of a session transcript, oldest first.
class MessagePage {
  const MessagePage({required this.messages, this.olderCursor});

  final List<MessageWithParts> messages;

  /// Pass back as `cursor` to fetch the page before this one; null at the start
  /// of the conversation.
  final String? olderCursor;
}

const minimumServerMajor = 2;

class OpencodeClient {
  OpencodeClient({required this.connection, this.password, Dio? dio})
    : _dio = dio ?? Dio() {
    _dio.options
      ..baseUrl = connection.baseUrl
      ..connectTimeout = const Duration(seconds: 15)
      ..receiveTimeout = const Duration(seconds: 60)
      ..sendTimeout = const Duration(seconds: 30)
      ..headers = _buildHeaders();
  }

  final ServerConnection connection;
  final String? password;
  final Dio _dio;

  Dio get dio => _dio;

  Map<String, dynamic> _buildHeaders() {
    final headers = <String, dynamic>{};
    if (password != null && password!.isNotEmpty) {
      final user = connection.username?.isNotEmpty == true
          ? connection.username!
          : 'opencode';
      final token = base64Encode(utf8.encode('$user:$password'));
      headers['Authorization'] = 'Basic $token';
    }
    return headers;
  }

  /// The `location[directory]` query parameter v2 uses to scope a request to a
  /// project directory.
  static Map<String, dynamic> location(String? directory) => {
    if (directory != null && directory.isNotEmpty)
      'location[directory]': directory,
  };

  Never _rethrow(DioException e) {
    final status = e.response?.statusCode;
    final data = e.response?.data;
    String? message;
    if (data is Map) {
      final raw = data['message'];
      if (raw is String && raw.isNotEmpty) {
        message = raw;
      } else if (data['_tag'] is String) {
        message = data['_tag'] as String;
      }
    }
    message ??= switch (status) {
      400 => 'Bad request',
      401 => 'Unauthorized',
      403 => 'Forbidden',
      404 => 'Not found',
      409 => 'Conflict',
      429 => 'Rate limit exceeded',
      402 => 'Quota exceeded',
      500 => 'Server error',
      _ => 'Request failed',
    };
    throw OpencodeApiException(message, statusCode: status);
  }

  /// Unwraps the `{ data: ... }` envelope every v2 response uses.
  static dynamic _data(dynamic body) => body is Map ? body['data'] : null;

  static List<Map<String, dynamic>> _dataList(dynamic body) {
    final data = body is List ? body : _data(body);
    if (data is! List) return const [];
    return data.whereType<Map<String, dynamic>>().toList();
  }

  static Map<String, dynamic>? _dataMap(dynamic body) {
    final data = _data(body);
    return data is Map<String, dynamic> ? data : null;
  }

  Future<ServerInfo> info() async {
    try {
      final res = await _dio.get<dynamic>(Endpoints.info);
      final data = res.data;
      if (data is! Map<String, dynamic> || data['version'] == null) {
        throw UnsupportedServerException(
          'This server runs an older opencode. Spark needs opencode v2 or '
          'newer — run "opencode upgrade" on the server.',
        );
      }
      final info = ServerInfo.fromJson(data);
      final major = info.major;
      if (major != null && major < minimumServerMajor) {
        throw UnsupportedServerException(
          'This server runs opencode ${info.version}. Spark needs opencode v2 '
          'or newer — run "opencode upgrade" on the server.',
        );
      }
      return info;
    } on DioException catch (e) {
      switch (e.response?.statusCode) {
        case 404:
          throw UnsupportedServerException(
            'This server runs an older opencode. Spark needs opencode v2 or '
            'newer — run "opencode upgrade" on the server.',
          );
        case 401:
          throw OpencodeApiException(
            'Wrong or missing password. opencode v2 always requires one: '
            '"opencode serve" prints it at startup, or set '
            'OPENCODE_SERVER_PASSWORD before starting the server.',
            statusCode: 401,
          );
      }
      _rethrow(e);
    }
  }

  Future<bool> health() async {
    await info();
    return true;
  }

  /// Unarchived sessions, newest first, following the server's cursor until
  /// [maxTotal] — a bare list spans every project, so one page is rarely all.
  Future<List<Session>> listSessions({
    String? directory,
    String? projectId,
    bool archived = false,
    int pageSize = 200,
    int maxTotal = 1000,
  }) async {
    try {
      final out = <Session>[];
      String? cursor;
      do {
        final res = await _dio.get<dynamic>(
          Endpoints.session,
          queryParameters: cursor != null
              ? {'cursor': cursor, 'limit': '$pageSize'}
              : {
                  'limit': '$pageSize',
                  'order': 'desc',
                  'archived': '$archived',
                  'project': ?projectId,
                  if (projectId == null) 'directory': ?directory,
                },
        );
        final page = _dataList(res.data).map(Session.fromJson).toList();
        out.addAll(page);
        final body = res.data;
        final next = body is Map && body['cursor'] is Map
            ? (body['cursor'] as Map)['next']
            : null;
        cursor = page.length < pageSize || next is! String ? null : next;
      } while (cursor != null && out.length < maxTotal);
      return out;
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<Session> createSession({
    String? title,
    String? parentID,
    String? directory,
    String? agent,
    List<Map<String, String>>? permissions,
  }) async {
    try {
      final res = await _dio.post<dynamic>(
        Endpoints.session,
        data: {
          if (title != null) 'title': title,
          if (parentID != null) 'parentID': parentID,
          if (directory != null) 'location': {'directory': directory},
          'agent': ?agent,
          'permissions': ?permissions,
        },
      );
      return Session.fromJson(_dataMap(res.data) ?? const {});
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<List<Session>> listChildSessions(String parentId) async {
    try {
      final res = await _dio.get<dynamic>(
        Endpoints.session,
        queryParameters: {'parentID': parentId, 'limit': '200', 'order': 'asc'},
      );
      return _dataList(res.data).map(Session.fromJson).toList();
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<List<BackgroundJob>> listJobs(String sessionId) async {
    try {
      final res = await _dio.get<dynamic>(
        Endpoints.job,
        queryParameters: {'sessionID': sessionId, 'descendants': 'true'},
      );
      return _dataList(res.data).map(BackgroundJob.fromJson).toList();
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<void> cancelJob(String id) async {
    try {
      await _dio.post<dynamic>(Endpoints.jobCancel(id));
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<void> reloadLocation(String? directory) async {
    try {
      await _dio.post<dynamic>(
        Endpoints.locationReload,
        queryParameters: location(directory),
      );
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<void> deleteSession(String id) async {
    try {
      await _dio.delete<dynamic>(Endpoints.sessionById(id));
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<void> renameSession(String id, String title) async {
    try {
      await _dio.patch<dynamic>(
        Endpoints.sessionById(id),
        data: {'title': title},
      );
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<void> setSessionArchived(String id, bool archived) async {
    try {
      await _dio.patch<dynamic>(
        Endpoints.sessionById(id),
        data: {'archived': archived},
      );
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<void> compactSession(String id) async {
    try {
      await _dio.post<dynamic>(
        Endpoints.sessionCompact(id),
        data: const <String, dynamic>{},
      );
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  /// Ids of the sessions whose agent loop is running right now.
  Future<Set<String>> activeSessions() async {
    try {
      final res = await _dio.get<dynamic>(Endpoints.sessionActive);
      final data = _data(res.data);
      if (data is! Map) return const {};
      return data.keys.map((k) => k.toString()).toSet();
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  /// The newest [limit] transcript items, or the [limit] items before
  /// [cursor]. Always returned oldest first.
  Future<MessagePage> listMessages(
    String sessionId, {
    int? limit,
    String? cursor,
  }) async {
    try {
      final res = await _dio.get<dynamic>(
        Endpoints.messages(sessionId),
        queryParameters: {
          if (limit != null) 'limit': '$limit',
          if (cursor != null) 'cursor': cursor else 'order': 'desc',
        },
      );
      final body = res.data;
      final raw = _dataList(body).reversed.toList();
      final messages = await chunkedMap(
        raw,
        (m) => MessageWithParts.fromV2(m, sessionId: sessionId),
      );
      String? older;
      final exhausted = limit != null && raw.length < limit;
      if (!exhausted && body is Map && body['cursor'] is Map) {
        older = (body['cursor'] as Map)['next'] as String?;
      }
      return MessagePage(messages: messages, olderCursor: older);
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  /// Ids of a session's user messages — the oldest [limit] or, with
  /// [newestFirst], the newest.
  Future<List<String>> userMessageIds(
    String sessionId, {
    bool newestFirst = false,
    int limit = 1,
  }) async {
    try {
      final res = await _dio.get<dynamic>(
        Endpoints.messages(sessionId),
        queryParameters: {
          'type': 'user',
          'order': newestFirst ? 'desc' : 'asc',
          'limit': '$limit',
        },
      );
      return [
        for (final m in _dataList(res.data))
          if (m['id'] is String) m['id'] as String,
      ];
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<String?> firstUserText(String sessionId) async {
    try {
      final res = await _dio.get<dynamic>(
        Endpoints.messages(sessionId),
        queryParameters: {'type': 'user', 'order': 'asc', 'limit': '1'},
      );
      for (final m in _dataList(res.data)) {
        final text = m['text'];
        if (text is String && text.trim().isNotEmpty) return text;
      }
      return null;
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<void> setSessionModel(String sessionId, ModelSelection model) async {
    try {
      await _dio.post<dynamic>(
        Endpoints.sessionModel(sessionId),
        data: {'model': model.toJson()},
      );
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<void> setSessionAgent(String sessionId, String agent) async {
    try {
      await _dio.post<dynamic>(
        Endpoints.sessionAgent(sessionId),
        data: {'agent': agent},
      );
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  /// Sets ([text] non-null) or clears a standing instruction for a session —
  /// text the model sees on every turn without it appearing in the transcript.
  Future<void> setSessionInstruction(
    String sessionId,
    String key,
    String? text,
  ) async {
    try {
      final path = Endpoints.sessionInstruction(sessionId, key);
      if (text == null) {
        await _dio.delete<dynamic>(path);
      } else {
        await _dio.put<dynamic>(path, data: {'value': text});
      }
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  /// Sends a prompt. With [id], resending the same message is safe: the
  /// server returns the original instead of starting another turn.
  Future<void> prompt({
    required String sessionId,
    required String text,
    List<Attachment> attachments = const [],
    String? id,
  }) async {
    try {
      await _dio.post<dynamic>(
        Endpoints.prompt(sessionId),
        data: {
          'id': ?id,
          'text': text,
          if (attachments.isNotEmpty)
            'files': [for (final a in attachments) promptFile(a)],
        },
      );
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<bool> interrupt(String sessionId) async {
    try {
      final res = await _dio.post<dynamic>(Endpoints.interrupt(sessionId));
      final data = res.data;
      return data is Map && data['interrupted'] == true;
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  /// One-shot text generation outside any session.
  Future<String?> generateText(String prompt, {ModelSelection? model}) async {
    try {
      final res = await _dio.post<dynamic>(
        Endpoints.generateText,
        data: {'prompt': prompt, if (model != null) 'model': model.toJson()},
        options: Options(receiveTimeout: const Duration(minutes: 3)),
      );
      return _dataMap(res.data)?['text'] as String?;
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<void> respondPermission({
    required String sessionId,
    required String permissionId,
    required String reply,
  }) async {
    try {
      await _dio.post<dynamic>(
        Endpoints.permissionReply(sessionId, permissionId),
        data: {'decision': reply},
      );
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<List<PermissionRequest>> listPermissions({String? directory}) async {
    try {
      final res = await _dio.get<dynamic>(
        Endpoints.permissionRequests,
        queryParameters: location(directory),
      );
      return _dataList(res.data)
          .map(PermissionRequest.fromJson)
          .map((p) => directory == null ? p : p.copyWith(directory: directory))
          .toList();
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<List<FormRequest>> listForms({String? directory}) async {
    try {
      final res = await _dio.get<dynamic>(
        Endpoints.form,
        queryParameters: location(directory),
      );
      return _dataList(
        res.data,
      ).map((f) => FormRequest.fromJson(f, directory: directory)).toList();
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<void> replyForm({
    required String sessionId,
    required String formId,
    required Map<String, Object> answer,
  }) async {
    try {
      await _dio.post<dynamic>(
        Endpoints.formReply(sessionId, formId),
        data: {'answer': answer},
      );
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<void> cancelForm({
    required String sessionId,
    required String formId,
  }) async {
    try {
      await _dio.delete<dynamic>(Endpoints.formById(sessionId, formId));
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  /// Providers with their enabled chat models.
  Future<List<ProviderInfo>> listProviders() async {
    try {
      final results = await Future.wait([
        _dio.get<dynamic>(Endpoints.provider),
        _dio.get<dynamic>(Endpoints.model, queryParameters: {'types': 'chat'}),
      ]);
      final names = {
        for (final p in _dataList(results[0].data))
          (p['id'] ?? '').toString(): (p['name'] ?? p['id'] ?? '').toString(),
      };
      final byProvider = <String, List<ModelInfo>>{};
      for (final m in _dataList(results[1].data)) {
        if (m['enabled'] == false) continue;
        final providerId = (m['providerID'] ?? '').toString();
        if (providerId.isEmpty) continue;
        byProvider.putIfAbsent(providerId, () => []).add(ModelInfo.fromV2(m));
      }
      return [
        for (final entry in byProvider.entries)
          ProviderInfo(
            id: entry.key,
            name: names[entry.key] ?? entry.key,
            models: entry.value,
          ),
      ];
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<ModelSelection?> defaultModel({String? directory}) async {
    try {
      final res = await _dio.get<dynamic>(
        Endpoints.modelDefault,
        queryParameters: location(directory),
      );
      final data = _dataMap(res.data);
      if (data == null) return null;
      final providerId = data['providerID'] as String?;
      final modelId = (data['id'] ?? data['modelID']) as String?;
      if (providerId == null || modelId == null) return null;
      return ModelSelection(providerID: providerId, modelID: modelId);
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<List<Agent>> listAgents({String? directory}) async {
    try {
      final res = await _dio.get<dynamic>(
        Endpoints.agent,
        queryParameters: location(directory),
      );
      return _dataList(res.data).map(Agent.fromJson).toList();
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  /// Entries directly under [path]. Paths in and out are relative to
  /// [directory] (or the server's default location when it is null).
  Future<List<FileNode>> listFiles(String path, {String? directory}) async {
    try {
      final res = await _dio.get<dynamic>(
        Endpoints.fsList,
        queryParameters: {
          if (path.isNotEmpty) 'path': path,
          ...location(directory),
        },
      );
      return _dataList(res.data).map(FileNode.fromJson).toList();
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<List<FileNode>> findFiles(
    String query, {
    String? directory,
    int limit = 20,
  }) async {
    try {
      final res = await _dio.get<dynamic>(
        Endpoints.fsFind,
        queryParameters: {
          'query': query,
          'limit': '$limit',
          ...location(directory),
        },
      );
      return _dataList(res.data).map(FileNode.fromJson).toList();
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<FileContent> readFile(String path, {String? directory}) async {
    try {
      final res = await _dio.get<List<int>>(
        Endpoints.fsRead(path),
        queryParameters: location(directory),
        options: Options(responseType: ResponseType.bytes),
      );
      return FileContent.fromBytes(
        Uint8List.fromList(res.data ?? const []),
        mimeType: res.headers.value(Headers.contentTypeHeader),
      );
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  /// Creates or replaces a file, creating missing parent directories.
  Future<void> writeFile(
    String path,
    List<int> bytes, {
    String? directory,
  }) async {
    try {
      await _dio.post<dynamic>(
        Endpoints.fsWrite,
        queryParameters: {'path': path, ...location(directory)},
        data: Stream.fromIterable([bytes]),
        options: Options(
          contentType: 'application/octet-stream',
          headers: {Headers.contentLengthHeader: bytes.length},
        ),
      );
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<List<Project>> listProjects() async {
    try {
      final res = await _dio.get<dynamic>(Endpoints.project);
      return _dataList(res.data).map(Project.fromJson).toList();
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<Project> updateProject(String id, {String? name}) async {
    try {
      final res = await _dio.patch<dynamic>(
        Endpoints.projectById(id),
        data: {'name': ?name},
      );
      final data = res.data;
      return Project.fromJson(data is Map<String, dynamic> ? data : const {});
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  /// The project at the server's default location.
  Future<Project?> currentProject() async {
    try {
      final res = await _dio.get<dynamic>(Endpoints.location);
      final data = res.data;
      if (data is! Map<String, dynamic>) return null;
      final project = data['project'];
      final directory = data['directory'] as String?;
      if (project is Map<String, dynamic>) {
        return Project.fromJson({
          ...project,
          'canonical':
              project['canonical'] ?? project['directory'] ?? directory,
        });
      }
      if (directory == null) return null;
      return Project(id: '__location__', worktree: directory);
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<VcsInfo?> getVcsInfo({String? directory}) async {
    try {
      final res = await _dio.get<dynamic>(
        Endpoints.vcs,
        queryParameters: location(directory),
      );
      final data = _dataMap(res.data);
      if (data == null) return null;
      return VcsInfo.fromJson(data);
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<void> initGitProject({String? directory}) async {
    try {
      await _dio.post<dynamic>(
        Endpoints.vcsInit,
        queryParameters: location(directory),
      );
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<Session?> getSession(String id) async {
    try {
      final res = await _dio.get<dynamic>(Endpoints.sessionById(id));
      final data = _dataMap(res.data);
      if (data == null) return null;
      return Session.fromJson(data);
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  /// File changes made during a session. With [from], only the turn that
  /// user message started (through [to], when given).
  Future<List<FileDiff>> sessionDiff(
    String sessionId, {
    String? from,
    String? to,
  }) async {
    try {
      final res = await _dio.get<dynamic>(
        Endpoints.diff(sessionId),
        queryParameters: {'from': ?from, 'to': ?to},
      );
      return _dataList(res.data).map(FileDiff.fromJson).toList();
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<List<PtySession>> listPtySessions({String? directory}) async {
    try {
      final res = await _dio.get<dynamic>(
        Endpoints.pty,
        queryParameters: location(directory),
      );
      return _dataList(res.data).map(PtySession.fromJson).toList();
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<PtySession> createPty({
    String? command,
    List<String>? args,
    String? cwd,
    String? title,
    String? directory,
  }) async {
    try {
      final res = await _dio.post<dynamic>(
        Endpoints.pty,
        queryParameters: location(directory),
        data: {
          'command': ?command,
          'args': ?args,
          'cwd': ?cwd,
          'title': ?title,
        },
      );
      return PtySession.fromJson(_dataMap(res.data) ?? const {});
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<PtySession?> getPtySession(String id, {String? directory}) async {
    try {
      final res = await _dio.get<dynamic>(
        Endpoints.ptyById(id),
        queryParameters: location(directory),
      );
      final data = _dataMap(res.data);
      if (data == null) return null;
      return PtySession.fromJson(data);
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  /// Runs one non-interactive [command] in [directory] through `/api/shell`,
  /// waits for it, and returns its exit code and combined output. The server
  /// enforces [timeout]; the command's record is removed afterwards.
  ///
  /// Throws [OpencodeApiException] with status 404 on servers without
  /// `/api/shell`.
  /// Copies [sessionId] into a new child session: the history before
  /// [before] (a message id), or all of it when omitted.
  Future<Session> forkSession(String sessionId, {String? before}) async {
    try {
      final res = await _dio.post<dynamic>(
        Endpoints.sessionFork(sessionId),
        data: {'before': ?before},
      );
      return Session.fromJson(_dataMap(res.data) ?? const {});
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  /// Hides [messageId] and everything after it, restoring files to how they
  /// were before it. Reversible with [clearRevert] until [commitRevert] or
  /// the next prompt makes it permanent.
  Future<void> stageRevert(String sessionId, String messageId) async {
    try {
      await _dio.post<dynamic>(
        Endpoints.revertStage(sessionId),
        data: {'messageID': messageId, 'files': true},
      );
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<void> clearRevert(String sessionId) async {
    try {
      await _dio.delete<dynamic>(Endpoints.revert(sessionId));
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<void> commitRevert(String sessionId) async {
    try {
      await _dio.post<dynamic>(Endpoints.revertCommit(sessionId));
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<ShellResult> exec(
    String command, {
    String? directory,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final query = location(directory);
    try {
      final started = await _dio.post<dynamic>(
        Endpoints.shell,
        queryParameters: query,
        data: {'command': command, 'timeout': timeout.inMilliseconds},
      );
      var info = _dataMap(started.data) ?? const <String, dynamic>{};
      final id = (info['id'] ?? '').toString();
      var delay = const Duration(milliseconds: 100);
      final deadline = DateTime.now().add(timeout + const Duration(seconds: 5));
      while (info['status'] == 'running' && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(delay);
        if (delay < const Duration(seconds: 1)) delay *= 2;
        final res = await _dio.get<dynamic>(
          Endpoints.shellById(id),
          queryParameters: query,
        );
        info = _dataMap(res.data) ?? info;
      }
      final out = await _dio.get<dynamic>(
        Endpoints.shellOutput(id),
        queryParameters: query,
      );
      try {
        await _dio.delete<dynamic>(
          Endpoints.shellById(id),
          queryParameters: query,
        );
      } on DioException {
        // The result is already in hand; a leftover record is harmless.
      }
      final status = (info['status'] ?? '').toString();
      return ShellResult(
        exitCode: status == 'exited'
            ? (info['exit'] as num?)?.toInt() ?? -1
            : -1,
        output: (_dataMap(out.data)?['output'] ?? '').toString(),
        status: status,
      );
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<void> removePty(String id, {String? directory}) async {
    try {
      await _dio.delete<dynamic>(
        Endpoints.ptyById(id),
        queryParameters: location(directory),
      );
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<void> resizePty(
    String id, {
    required int cols,
    required int rows,
    String? directory,
  }) async {
    try {
      await _dio.put<dynamic>(
        Endpoints.ptyById(id),
        queryParameters: location(directory),
        data: {
          'size': {'cols': cols, 'rows': rows},
        },
      );
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  /// A short-lived single-use ticket that authorizes one PTY WebSocket.
  /// [sessionId]'s terminals from the persistent terminal service, shared
  /// with every client of the session (and readable by its agent). Throws a
  /// 404 [OpencodeApiException] on servers without that service.
  Future<List<PtySession>> listSessionTerminals(String sessionId) async {
    try {
      final res = await _dio.get<dynamic>(
        Endpoints.sessionTerminals(sessionId),
      );
      return [
        for (final json in _dataList(res.data))
          PtySession.fromJson(json, persistent: true),
      ];
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<PtySession> createSessionTerminal(
    String sessionId, {
    String? cwd,
    String title = 'Terminal',
    int? cols,
    int? rows,
  }) async {
    try {
      final res = await _dio.post<dynamic>(
        Endpoints.sessionTerminals(sessionId),
        data: {
          'args': const <String>[],
          'title': title,
          'env': const <String, String>{},
          'cwd': ?cwd,
          if (cols != null && rows != null)
            'size': {'cols': cols, 'rows': rows},
        },
      );
      return PtySession.fromJson(
        _dataMap(res.data) ?? const {},
        persistent: true,
      );
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<void> resizePersistentPty(
    String id, {
    required int cols,
    required int rows,
  }) async {
    try {
      await _dio.put<dynamic>(
        Endpoints.persistentPty(id),
        data: {
          'size': {'cols': cols, 'rows': rows},
        },
      );
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<void> removePersistentPty(String id) async {
    try {
      await _dio.delete<dynamic>(Endpoints.persistentPty(id));
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  Future<String> getPtyConnectToken(
    String id, {
    String? directory,
    bool persistent = false,
  }) async {
    try {
      final res = await _dio.post<dynamic>(
        persistent
            ? Endpoints.persistentPtyConnectToken(id)
            : Endpoints.ptyConnectToken(id),
        queryParameters: persistent ? null : location(directory),
        options: Options(headers: {'x-opencode-ticket': '1'}),
      );
      final ticket = _dataMap(res.data)?['ticket'] as String?;
      if (ticket == null || ticket.isEmpty) {
        throw OpencodeApiException('Server returned no terminal ticket');
      }
      return ticket;
    } on DioException catch (e) {
      _rethrow(e);
    }
  }

  void close() => _dio.close(force: true);
}

/// One entry of a prompt's `files`. The server takes a `uri` (here a `data:`
/// URL) and stores it as `{data, mime, source, name}`, which is the shape
/// messages read back with.
Map<String, Object> promptFile(Attachment a) => {
  'uri': 'data:${a.mime};base64,${base64Encode(a.bytes)}',
  'name': a.name,
};

/// The outcome of [OpencodeClient.exec]. [status] is `exited`, `timeout`,
/// `killed`, or `running` if the client stopped waiting first.
class ShellResult {
  const ShellResult({
    required this.exitCode,
    required this.output,
    required this.status,
  });

  final int exitCode;
  final String output;
  final String status;

  bool get ok => status == 'exited' && exitCode == 0;
}
