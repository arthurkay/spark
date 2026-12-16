class VcsInfo {
  const VcsInfo({required this.branch});

  final String branch;

  factory VcsInfo.fromJson(Map<String, dynamic> json) {
    final branch = json['branch'];
    if (branch is Map) {
      return VcsInfo(branch: (branch['current'] ?? '').toString());
    }
    return VcsInfo(branch: (branch ?? '').toString());
  }
}
