class ModelInfo {
  const ModelInfo({required this.id, required this.name});

  final String id;
  final String name;

  factory ModelInfo.fromJson(String id, Map<String, dynamic> json) {
    return ModelInfo(id: id, name: (json['name'] ?? id).toString());
  }

  factory ModelInfo.fromV2(Map<String, dynamic> json) {
    final id = (json['id'] ?? json['modelID'] ?? '').toString();
    return ModelInfo(id: id, name: (json['name'] ?? id).toString());
  }

  Map<String, dynamic> toJson() => {'name': name};
}

class ProviderInfo {
  const ProviderInfo({
    required this.id,
    required this.name,
    required this.models,
  });

  final String id;
  final String name;
  final List<ModelInfo> models;

  factory ProviderInfo.fromJson(Map<String, dynamic> json) {
    final modelsJson = json['models'] as Map<String, dynamic>? ?? {};
    final models = modelsJson.entries
        .map((e) => ModelInfo.fromJson(e.key, e.value as Map<String, dynamic>))
        .toList();
    return ProviderInfo(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? json['id'] ?? '').toString(),
      models: models,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'models': {for (final m in models) m.id: m.toJson()},
  };
}

class Agent {
  const Agent({
    required this.name,
    this.description,
    this.mode = 'primary',
    this.hidden = false,
  });

  final String name;
  final String? description;
  final String mode;
  final bool hidden;

  factory Agent.fromJson(Map<String, dynamic> json) {
    return Agent(
      name: (json['id'] ?? json['name'] ?? '').toString(),
      description: json['description'] as String?,
      mode: (json['mode'] ?? 'primary').toString(),
      hidden: json['hidden'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
    'name': name,
    if (description != null) 'description': description,
    'mode': mode,
    'hidden': hidden,
  };
}

class ModelSelection {
  const ModelSelection({required this.providerID, required this.modelID});

  final String providerID;
  final String modelID;

  /// v2 `Model.Ref`.
  Map<String, String> toJson() => {'id': modelID, 'providerID': providerID};

  static ModelSelection? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    final providerID = json['providerID'] as String?;
    final modelID = (json['id'] ?? json['modelID']) as String?;
    if (providerID == null || modelID == null) return null;
    return ModelSelection(providerID: providerID, modelID: modelID);
  }

  // Value equality matters for rebuild scoping: currentModelSelectionProvider
  // derives a fresh instance from the message list on every chat notify. Without
  // ==, every streamed token looks like a new selection and rebuilds the
  // composer (including its live TextField) ~16 times a second.
  @override
  bool operator ==(Object other) =>
      other is ModelSelection &&
      other.providerID == providerID &&
      other.modelID == modelID;

  @override
  int get hashCode => Object.hash(providerID, modelID);
}
