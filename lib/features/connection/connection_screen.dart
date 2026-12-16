import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:shadcn_flutter/shadcn_flutter.dart';

import '../../core/api/opencode_client.dart';
import '../../core/api/providers.dart';
import '../../core/models/server_config.dart';
import '../../core/models/server_connection.dart';
import '../../shared/widgets/app_toast.dart';
import '../../shared/widgets/no_focus_ring.dart';
import '../../app/motion.dart';
import '../../app/app_colors.dart';
import '../../shared/haptics.dart';
import 'package:flutter/services.dart' show Clipboard;

class ConnectionScreen extends ConsumerStatefulWidget {
  const ConnectionScreen({super.key, this.serverId});

  final String? serverId;

  @override
  ConsumerState<ConnectionScreen> createState() => _ConnectionScreenState();
}

class _ConnectionScreenState extends ConsumerState<ConnectionScreen>
    with SingleTickerProviderStateMixin {
  final _nameController = TextEditingController();
  final _hostController = TextEditingController(text: '127.0.0.1');
  final _portController = TextEditingController(text: '4096');
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _useHttps = false;
  bool _connecting = false;
  String? _hostError;
  String? _portError;
  String? _resultError;

  late final _logoController = AnimationController(
    vsync: this,
    duration: Motion.slow,
  );
  late final _logoAnimation = CurvedAnimation(
    parent: _logoController,
    curve: Motion.settle,
  );

  bool get _isEditing => widget.serverId != null;

  @override
  void initState() {
    super.initState();
    _logoController.forward();
    if (_isEditing) {
      final state = ref.read(serverManagerProvider);
      final config = state.configs
          .where((c) => c.id == widget.serverId)
          .firstOrNull;
      if (config != null) {
        _nameController.text = config.name;
        _hostController.text = config.connection.host;
        _portController.text = config.connection.port.toString();
        _usernameController.text = config.connection.username ?? '';
        _useHttps = config.connection.useHttps;
        _passwordController.text = state.password ?? '';
      }
    }
  }

  @override
  void dispose() {
    _logoController.dispose();
    _nameController.dispose();
    _hostController.dispose();
    _portController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  ServerConfig _buildConfig() {
    final connection = ServerConnection(
      host: _hostController.text.trim(),
      port: int.tryParse(_portController.text.trim()) ?? 4096,
      username: _usernameController.text.trim().isEmpty
          ? null
          : _usernameController.text.trim(),
      useHttps: _useHttps,
    );
    return ServerConfig(
      id: widget.serverId,
      name: _nameController.text.trim().isEmpty
          ? connection.baseUrl
          : _nameController.text.trim(),
      connection: connection,
    );
  }

  Future<void> _save() async {
    final host = _hostController.text.trim();
    final port = int.tryParse(_portController.text.trim());
    final hostError = host.isEmpty ? 'Enter the server address' : null;
    final portError = port == null || port < 1 || port > 65535
        ? 'Enter a port between 1 and 65535'
        : null;
    setState(() {
      _hostError = hostError;
      _portError = portError;
      _resultError = null;
    });
    if (hostError != null || portError != null) {
      Haptics.error();
      return;
    }
    final config = _buildConfig();
    final password = _passwordController.text.isEmpty
        ? null
        : _passwordController.text;

    setState(() => _connecting = true);
    final client = OpencodeClient(
      connection: config.connection,
      password: password,
    );
    try {
      final healthy = await client.health();
      if (!mounted) return;
      if (!healthy) {
        _fail('The server responded but is not healthy.');
        return;
      }
      final manager = ref.read(serverManagerProvider.notifier);
      if (_isEditing) {
        await manager.updateServer(config, password);
      } else {
        await manager.connect(config, password);
      }
      if (!mounted) return;
      if (_isEditing) {
        showAppToast(
          context,
          title: 'Server updated',
          description: config.connection.baseUrl,
        );
      } else {
        final root = Navigator.of(context, rootNavigator: true).context;
        context.go('/');
        Future<void>.delayed(Motion.slow, () {
          if (!root.mounted) return;
          showAppToast(
            root,
            title: 'Connected',
            description: config.connection.baseUrl,
          );
        });
      }
    } on OpencodeApiException catch (e) {
      if (!mounted) return;
      _fail(e.message);
    } catch (e) {
      if (!mounted) return;
      _fail('$e');
    } finally {
      client.close();
      if (mounted) setState(() => _connecting = false);
    }
  }

  void _fail(String message) {
    Haptics.error();
    setState(() => _resultError = message);
  }

  Future<void> _pasteUrl() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final parsed = parseServerUrl(data?.text ?? '');
    if (!mounted) return;
    if (parsed == null) {
      showAppToast(
        context,
        title: 'No server address on the clipboard',
        description: 'Copy something like http://192.168.1.10:4096 first.',
      );
      return;
    }
    Haptics.selection();
    setState(() {
      _hostController.text = parsed.host;
      _portController.text = '${parsed.port}';
      _useHttps = parsed.useHttps;
      if (parsed.username != null) _usernameController.text = parsed.username!;
      if (parsed.password != null) _passwordController.text = parsed.password!;
      _hostError = null;
      _portError = null;
      _resultError = null;
    });
  }

  Widget _fieldError(String? error) {
    return AnimatedSize(
      duration: Motion.base,
      curve: Motion.inOut,
      alignment: Alignment.topLeft,
      child: error == null
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                error,
                style: const TextStyle(color: AppColors.danger),
              ).xSmall,
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      headers: [
        AppBar(
          leading: [
            IconButton.ghost(
              icon: const Icon(LucideIcons.arrowLeft),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
          title: Text(_isEditing ? 'Edit server' : 'Add server'),
        ),
      ],
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: FadeTransition(
                    opacity: _logoAnimation,
                    child: ScaleTransition(
                      scale: _logoAnimation,
                      child: SvgPicture.asset(
                        'assets/logo/spark.svg',
                        width: 64,
                        height: 64,
                        colorFilter: ColorFilter.mode(
                          Theme.of(context).colorScheme.foreground,
                          BlendMode.srcIn,
                        ),
                      ),
                    ),
                  ),
                ),
                const Gap(16),
                Text(
                  _isEditing ? 'Edit server' : 'Connect to server',
                  textAlign: TextAlign.center,
                ).h4,
                const Gap(4),
                const Text(
                  'Point this app at a running SparkCode server.',
                  textAlign: TextAlign.center,
                ).muted.small,
                const Gap(16),
                OutlineButton(
                  onPressed: _pasteUrl,
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(LucideIcons.clipboardPaste, size: 16),
                      Gap(8),
                      Text('Paste server address'),
                    ],
                  ),
                ),
                const Gap(20),
                const Text('Server name').semiBold.small,
                const Gap(6),
                NoFocusRing(
                  child: TextField(
                    controller: _nameController,
                    placeholder: const Text('My Server'),
                    border: Border.all(color: Colors.transparent),
                  ),
                ),
                const Gap(12),
                const Text('Host').semiBold.small,
                const Gap(6),
                NoFocusRing(
                  child: TextField(
                    controller: _hostController,
                    placeholder: const Text('127.0.0.1'),
                    onChanged: (_) {
                      if (_hostError != null || _resultError != null) {
                        setState(() {
                          _hostError = null;
                          _resultError = null;
                        });
                      }
                    },
                    border: Border.all(color: Colors.transparent),
                  ),
                ),
                _fieldError(_hostError),
                const Gap(12),
                const Text('Port').semiBold.small,
                const Gap(6),
                NoFocusRing(
                  child: TextField(
                    controller: _portController,
                    placeholder: const Text('4096'),
                    onChanged: (_) {
                      if (_portError != null || _resultError != null) {
                        setState(() {
                          _portError = null;
                          _resultError = null;
                        });
                      }
                    },
                    keyboardType: TextInputType.number,
                    border: Border.all(color: Colors.transparent),
                  ),
                ),
                _fieldError(_portError),
                const Gap(12),
                const Text('Username (optional)').semiBold.small,
                const Gap(6),
                NoFocusRing(
                  child: TextField(
                    controller: _usernameController,
                    placeholder: const Text('opencode'),
                    border: Border.all(color: Colors.transparent),
                  ),
                ),
                const Gap(12),
                const Text('Password').semiBold.small,
                const Gap(6),
                NoFocusRing(
                  child: TextField(
                    controller: _passwordController,
                    placeholder: const Text('OPENCODE_SERVER_PASSWORD'),
                    obscureText: true,
                    features: const [InputFeature.passwordToggle()],
                    border: Border.all(color: Colors.transparent),
                  ),
                ),
                const Gap(6),
                const Text(
                  '"opencode serve" prints the password at startup, unless '
                  'OPENCODE_SERVER_PASSWORD sets one.',
                ).muted.xSmall,
                const Gap(16),
                Row(
                  children: [
                    Checkbox(
                      state: _useHttps
                          ? CheckboxState.checked
                          : CheckboxState.unchecked,
                      onChanged: (v) => setState(
                        () => _useHttps = v == CheckboxState.checked,
                      ),
                    ),
                    const Gap(8),
                    const Text('Use HTTPS'),
                  ],
                ),
                AnimatedSize(
                  duration: Motion.base,
                  curve: Motion.inOut,
                  alignment: Alignment.topCenter,
                  child: _resultError == null
                      ? const SizedBox(width: double.infinity)
                      : Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: AppColors.danger.withAlpha(20),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: AppColors.danger.withAlpha(70),
                              ),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Icon(
                                  LucideIcons.circleAlert,
                                  size: 16,
                                  color: AppColors.danger,
                                ),
                                const Gap(10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        'Could not connect',
                                      ).small.semiBold,
                                      const Gap(2),
                                      Text(_resultError!).small.muted,
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                ),
                const Gap(24),
                PrimaryButton(
                  onPressed: _connecting ? null : _save,
                  child: _connecting
                      ? const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(),
                            ),
                            Gap(8),
                            Text('Connecting...'),
                          ],
                        )
                      : Text(_isEditing ? 'Save' : 'Connect'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ParsedServerUrl {
  const ParsedServerUrl({
    required this.host,
    required this.port,
    required this.useHttps,
    this.username,
    this.password,
  });

  final String host;
  final int port;
  final bool useHttps;
  final String? username;
  final String? password;
}

ParsedServerUrl? parseServerUrl(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty || trimmed.contains(RegExp(r'\s'))) return null;
  final withScheme = trimmed.contains('://') ? trimmed : 'http://$trimmed';
  final uri = Uri.tryParse(withScheme);
  if (uri == null || uri.host.isEmpty) return null;
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  final https = uri.scheme == 'https';
  final info = uri.userInfo;
  final colon = info.indexOf(':');
  final username = info.isEmpty
      ? null
      : Uri.decodeComponent(colon < 0 ? info : info.substring(0, colon));
  final password = colon < 0
      ? null
      : Uri.decodeComponent(info.substring(colon + 1));
  return ParsedServerUrl(
    host: uri.host,
    port: uri.hasPort ? uri.port : (https ? 443 : 4096),
    useHttps: https,
    username: username == null || username.isEmpty ? null : username,
    password: password == null || password.isEmpty ? null : password,
  );
}
