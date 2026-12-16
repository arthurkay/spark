import 'dart:convert';

import '../../core/api/opencode_client.dart';
import 'pty_shell_runner.dart';

class FileOpsResult {
  const FileOpsResult(this.success, {this.error});
  final bool success;
  final String? error;
}

class FileOpsService {
  FileOpsService({required this.client});

  final OpencodeClient client;
  PtyShellRunner? _runner;
  bool _shellAvailable = true;

  PtyShellRunner get _pty {
    _runner ??= PtyShellRunner(client: client);
    return _runner!;
  }

  Future<FileOpsResult> createFile(
    String path, {
    String? directory,
    String? content,
  }) async {
    try {
      await client.writeFile(
        path,
        utf8.encode(content ?? ''),
        directory: directory,
      );
      return FileOpsResult(true);
    } catch (e) {
      return FileOpsResult(false, error: e.toString());
    }
  }

  /// Runs [command] through `/api/shell`, or through a hidden terminal on
  /// servers without it.
  Future<(int, String)> _run(String command, String? directory) async {
    if (_shellAvailable) {
      try {
        final r = await client.exec(command, directory: directory);
        return (r.ok ? 0 : (r.exitCode == 0 ? -1 : r.exitCode), r.output);
      } on OpencodeApiException catch (e) {
        if (e.statusCode != 404) rethrow;
        _shellAvailable = false;
      }
    }
    final r = await _pty.run(command, directory: directory);
    return (r.exitCode, r.output);
  }

  Future<FileOpsResult> _op(
    String command,
    String failure, {
    String? directory,
  }) async {
    try {
      final (code, output) = await _run(command, directory);
      if (code == 0) return const FileOpsResult(true);
      final detail = output.trim();
      return FileOpsResult(
        false,
        error: detail.isEmpty ? '$failure (exit code $code)' : detail,
      );
    } catch (e) {
      return FileOpsResult(false, error: e.toString());
    }
  }

  Future<FileOpsResult> createDirectory(String path, {String? directory}) =>
      _op(
        'mkdir -p ${shellQuote(path)}',
        'Failed to create directory',
        directory: directory,
      );

  Future<FileOpsResult> deleteFile(String path, {String? directory}) => _op(
    'rm -f ${shellQuote(path)}',
    'Failed to delete file',
    directory: directory,
  );

  Future<FileOpsResult> deleteDirectory(String path, {String? directory}) =>
      _op(
        'rm -rf ${shellQuote(path)}',
        'Failed to delete directory',
        directory: directory,
      );

  Future<FileOpsResult> rename(String from, String to, {String? directory}) =>
      _op(
        'mv ${shellQuote(from)} ${shellQuote(to)}',
        'Failed to rename',
        directory: directory,
      );
}
