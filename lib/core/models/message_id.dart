import 'dart:math';

const _base62 =
    '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';
final _random = Random.secure();
int _lastMs = 0;
int _counter = 0;

/// A new ascending message id in the server's own format: `msg_`, 12 hex
/// digits of `(milliseconds * 0x1000 + counter)` truncated to 48 bits, then 14
/// random base62 characters. Ids sort by creation time, like the server's.
///
/// Sending a prompt with an id makes a retry safe: the server returns the
/// original message instead of starting a second turn.
String newMessageId({DateTime? now}) {
  final ms = (now ?? DateTime.now()).millisecondsSinceEpoch;
  if (ms != _lastMs) {
    _lastMs = ms;
    _counter = 0;
  }
  _counter++;
  final value = (ms * 0x1000 + _counter) & 0xFFFFFFFFFFFF;
  final hex = value.toRadixString(16).padLeft(12, '0');
  final suffix = List.generate(
    14,
    (_) => _base62[_random.nextInt(_base62.length)],
  ).join();
  return 'msg_$hex$suffix';
}
