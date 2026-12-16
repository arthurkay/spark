class Endpoints {
  const Endpoints._();

  static const info = '/api/info';
  static const location = '/api/location';
  static const event = '/api/event';
  static const session = '/api/session';
  static const sessionActive = '/api/session/active';
  static const config = '/api/config';
  static const provider = '/api/provider';
  static const model = '/api/model';
  static const modelDefault = '/api/model/default';
  static const agent = '/api/agent';
  static const fsList = '/api/fs/list';
  static const fsFind = '/api/fs/find';
  static const fsWrite = '/api/experimental/fs/write';
  static const job = '/api/experimental/job';
  static String jobCancel(String id) => '/api/experimental/job/$id/cancel';
  static const locationReload = '/api/location/reload';
  static const project = '/api/project';
  static const vcs = '/api/vcs';
  static const vcsInit = '/api/vcs/init';
  static const permissionRequests = '/api/permission/request';
  static const form = '/api/form';
  static const generateText = '/api/experimental/generate/text';

  static String fsRead(String path) =>
      '/api/fs/read/${path.split('/').where((s) => s.isNotEmpty).map(Uri.encodeComponent).join('/')}';

  static String sessionById(String id) => '/api/session/$id';
  static String messages(String id) => '/api/session/$id/message';
  static String prompt(String id) => '/api/session/$id/prompt';
  static String interrupt(String id) => '/api/session/$id/interrupt';
  static String sessionModel(String id) => '/api/session/$id/model';
  static String sessionAgent(String id) => '/api/session/$id/agent';
  static String diff(String id) => '/api/session/$id/diff';
  static String sessionCompact(String id) => '/api/session/$id/compact';
  static String sessionInstruction(String id, String key) =>
      '/api/experimental/session/$id/instructions/entries/${Uri.encodeComponent(key)}';
  static String permissionReply(String sessionId, String requestId) =>
      '/api/session/$sessionId/permission/$requestId/reply';
  static String formReply(String sessionId, String formId) =>
      '/api/session/$sessionId/form/$formId/reply';
  static String formById(String sessionId, String formId) =>
      '/api/session/$sessionId/form/$formId';

  static String projectById(String id) => '/api/project/$id';

  static String sessionFork(String id) => '/api/session/$id/fork';
  static String revert(String id) => '/api/session/$id/revert';
  static String revertStage(String id) => '/api/session/$id/revert/stage';
  static String revertCommit(String id) => '/api/session/$id/revert/commit';
  static const shell = '/api/shell';
  static String shellById(String id) => '/api/shell/$id';
  static String shellOutput(String id) => '/api/shell/$id/output';
  static const pty = '/api/pty';
  static String ptyById(String id) => '/api/pty/$id';
  static String ptyConnect(String id) => '/api/pty/$id/connect';
  static String sessionTerminals(String sessionId) =>
      '/api/experimental/session/$sessionId/terminal';
  static String persistentPty(String id) =>
      '/api/experimental/persistent-pty/$id';
  static String persistentPtyConnect(String id) =>
      '/api/experimental/persistent-pty/$id/connect';
  static String persistentPtyConnectToken(String id) =>
      '/api/experimental/persistent-pty/$id/connect-token';
  static String ptyConnectToken(String id) => '/api/pty/$id/connect-token';
}
