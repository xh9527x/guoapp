import 'app_language.dart';

class SourceModule {
  const SourceModule({
    required this.id,
    required this.name,
    this.version = '',
    this.description = '',
    this.hosts = const [],
    this.capabilities = const [],
    this.adult = false,
    this.installed = false,
    this.previous = '',
    this.token = '',
    this.error = '',
  });
  factory SourceModule.fromJson(Map<String, dynamic> json) => SourceModule(
    id: json['id'] as String? ?? '',
    name: json['name'] as String? ?? '',
    version: json['version'] as String? ?? '',
    description: json['description'] as String? ?? '',
    hosts: (json['hosts'] as List? ?? const []).whereType<String>().toList(),
    capabilities: (json['capabilities'] as List? ?? const [])
        .whereType<String>()
        .toList(),
    adult: json['adult'] == true,
    installed: json['installed'] == true,
    previous: json['previous'] as String? ?? '',
    token: json['token'] as String? ?? '',
    error: json['error'] as String? ?? '',
  );
  final String id;
  final String name;
  final String version;
  final String description;
  final List<String> hosts;
  final List<String> capabilities;
  final bool adult;
  final bool installed;
  final String previous;
  final String token;
  final String error;
}

class ModuleIndexEntry {
  const ModuleIndexEntry({
    required this.id,
    required this.name,
    required this.version,
    this.description = '',
    this.repo = '',
    this.adult = false,
    this.bundled = false,
  });
  factory ModuleIndexEntry.fromJson(Map<String, dynamic> json) =>
      ModuleIndexEntry(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        version: json['version'] as String? ?? '',
        description: json['description'] as String? ?? '',
        repo: json['repo'] as String? ?? '',
        adult: json['adult'] == true,
        bundled: json['bundled'] == true,
      );
  final String id;
  final String name;
  final String version;
  final String description;
  final String repo;
  final bool adult;
  final bool bundled;
}

/// 备份里嵌的模块文件：清单摘要 + 完整安装包（base64 的 zip）。
class BackupModulePackage {
  const BackupModulePackage({
    required this.id,
    required this.name,
    this.version = '',
    this.description = '',
    this.adult = false,
    required this.package,
  });
  factory BackupModulePackage.fromJson(Map<String, dynamic> json) =>
      BackupModulePackage(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        version: json['version'] as String? ?? '',
        description: json['description'] as String? ?? '',
        adult: json['adult'] == true,
        package: json['package'] as String? ?? '',
      );
  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'version': version,
    'description': description,
    'adult': adult,
    'package': package,
  };
  final String id;
  final String name;
  final String version;
  final String description;
  final bool adult;
  final String package;
}

class ModuleStore {
  const ModuleStore(this.entries, {this.warning = ''});
  final List<ModuleIndexEntry> entries;
  final String warning;
}

bool isNewerModuleVersion(String latest, String installed) {
  List<int>? parse(String version) {
    final parts = version.split('.').map(int.tryParse).toList();
    return parts.length == 3 && !parts.contains(null)
        ? parts.cast<int>()
        : null;
  }

  final next = parse(latest);
  final current = parse(installed);
  if (next == null) return false;
  if (current == null) return latest != installed;
  for (var index = 0; index < 3; index++) {
    if (next[index] != current[index]) return next[index] > current[index];
  }
  return false;
}

Map<String, String> get moduleCapabilityNames => {
  'search': tr('搜索'),
  'account': tr('账号登录'),
  'suggestions': tr('搜索联想'),
  'recommendations': tr('推荐'),
  'danmaku': tr('弹幕'),
  'devices': tr('设备注册'),
  'rankings': tr('榜单'),
  'seasons': tr('分季'),
  'cover': tr('封面'),
  'metadata': tr('补充信息'),
  'catalogState': tr('目录状态'),
};

String? missingSourceHint(Map<String, int> counts, String unit) {
  final total = counts.values.fold(0, (sum, count) => sum + count);
  return total == 0
      ? null
      : tr('有 {0} {1}来自未安装的站源，在 我的 › 模块 安装后恢复显示', [total, unit]);
}
