import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../../app_language.dart';
import '../../core_bridge.dart';
import '../../local_store.dart';
import '../../models.dart';
import '../../source_modules.dart';
import '../app_scope.dart';
import '../widgets/focus_ring.dart';

Future<String?> applyModuleInstall(
  AppRepository repository,
  LocalStore store,
  SourceModule module, {
  bool enable = true,
  bool preserveInstalledAt = false,
  bool bundled = false,
}) async {
  final id = await repository.installModule(module.token);
  if (bundled) repository.bundledUpdates.afterInstall();
  try {
    // 恢复批量重装保留备份里的安装时间（无记录的已在导入时合成），
    // 不盖恢复时刻；手动安装记首次时间，升级不刷新。
    if (preserveInstalledAt) {
      await store.ensureSourceOrderTail(id);
    } else {
      await store.recordModuleInstalled(id);
    }
  } catch (_) {
    // 安装时间只是列表排序用，记不上不影响安装本身。
  }
  if (enable && !module.installed) {
    await store.setSourceEnabled(id, true);
  }
  final site = SourceSite.byId(id);
  if (site.devices && !await repository.sourceDevices(id)) {
    try {
      if (!await repository.sourceDevices(id, register: true)) {
        throw AppFailure(tr('设备注册未完成'));
      }
    } catch (failure) {
      return tr('{0} 已安装，但{1}；下次打开应用时会再次注册', [module.name, failure]);
    }
  }
  if (site.account) {
    try {
      final account = await repository.sourceAccount(id);
      if (account.guest && !account.loggedIn) {
        final result = await repository.ensureGuestSourceAccount(id);
        if (!result.loggedIn) {
          throw AppFailure(tr('游客账号注册未完成'));
        }
      }
    } catch (failure) {
      return tr('{0} 已安装，但{1}；稍后可在模块页手动登录', [module.name, failure]);
    }
  }
  return null;
}

Future<({int succeeded, int failed, String message})> installIndexedModules(
  AppRepository repository,
  LocalStore store,
  List<ModuleIndexEntry> entries, {
  bool enable = true,
  String? verb,
  bool Function()? canContinue,
  bool preserveInstalledAt = false,
}) async {
  final failures = <String>[];
  final notices = <String>[];
  var succeeded = 0;
  for (final entry in entries) {
    if (canContinue != null && !canContinue()) break;
    try {
      final warning = await applyModuleInstall(
        repository,
        store,
        await repository.prepareModule(
          indexed: entry.id,
          bundled: entry.bundled,
        ),
        enable: enable,
        preserveInstalledAt: preserveInstalledAt,
        bundled: entry.bundled,
      );
      succeeded++;
      if (warning != null) notices.add(warning);
    } catch (failure) {
      failures.add(tr('{0}：{1}', [entry.name, failure]));
    }
  }
  final message = succeeded == 0 && failures.isNotEmpty
      ? tr('站源{0}失败：{1}', [verb ?? tr('安装'), failures.join(tr('；'))])
      : [
          tr('已{0} {1} 个站源', [verb ?? tr('安装'), succeeded]),
          if (failures.isNotEmpty)
            tr('{0} 个失败：{1}', [failures.length, failures.join(tr('；'))]),
          ...notices,
        ].join(tr('，'));
  return (succeeded: succeeded, failed: failures.length, message: message);
}

Future<({int succeeded, int failed, String message})> installEmbeddedModules(
  AppRepository repository,
  LocalStore store,
  List<BackupModulePackage> packages, {
  bool enable = true,
  String? verb,
  bool Function()? canContinue,
  bool preserveInstalledAt = false,
}) async {
  final failures = <String>[];
  final notices = <String>[];
  var succeeded = 0;
  final directory = await getTemporaryDirectory();
  for (final package in packages) {
    if (canContinue != null && !canContinue()) break;
    final file = File(
      path.join(directory.path, 'backup-module-${package.id}.zip'),
    );
    try {
      await file.writeAsBytes(base64Decode(package.package));
      final warning = await applyModuleInstall(
        repository,
        store,
        await repository.prepareModule(file: file.path),
        enable: enable,
        preserveInstalledAt: preserveInstalledAt,
      );
      succeeded++;
      if (warning != null) notices.add(warning);
    } catch (failure) {
      failures.add(tr('{0}：{1}', [package.name, failure]));
    } finally {
      try {
        await file.delete();
      } catch (_) {}
    }
  }
  final message = succeeded == 0 && failures.isNotEmpty
      ? tr('站源{0}失败：{1}', [verb ?? tr('安装'), failures.join(tr('；'))])
      : [
          tr('已{0} {1} 个站源', [verb ?? tr('安装'), succeeded]),
          if (failures.isNotEmpty)
            tr('{0} 个失败：{1}', [failures.length, failures.join(tr('；'))]),
          ...notices,
        ].join(tr('，'));
  return (succeeded: succeeded, failed: failures.length, message: message);
}

Future<void> offerRestoredModules(
  BuildContext context,
  LocalStore store,
) async {
  final wanted = store.takeRestoredModules();
  final packages = store.takeRestoredModulePackages();
  if ((wanted.isEmpty && packages.isEmpty) ||
      !store.profile.admin ||
      store.locked) {
    return;
  }
  final epoch = store.profileEpoch;
  final repository = AppScope.of(context).repository;
  final messenger = ScaffoldMessenger.of(context);
  final embedded = <String, BackupModulePackage>{
    for (final package in packages) package.id: package,
  };
  final Set<String> installed;
  try {
    installed = {for (final module in await repository.modules()) module.id};
  } catch (failure) {
    messenger.showSnackBar(
      SnackBar(content: Text(tr('无法读取已安装模块，备份里的模块未安装：{0}', [failure]))),
    );
    return;
  }
  final orderIndex = {
    for (var i = 0; i < store.sourceOrder.length; i++) store.sourceOrder[i]: i,
  };
  final missing =
      [
        for (final id in wanted)
          if (!installed.contains(id)) id,
        for (final id in embedded.keys)
          if (!installed.contains(id) && !wanted.contains(id)) id,
      ]..sort(
        (a, b) =>
            (orderIndex[a] ?? 1 << 30).compareTo(orderIndex[b] ?? 1 << 30),
      );
  // 仓库读不到时，备份里带文件的模块照样能装。
  final latest = <String, ModuleIndexEntry>{};
  var indexFailed = false;
  try {
    for (final entry in (await repository.moduleIndex()).entries) {
      final current = latest[entry.id];
      if (current == null ||
          isNewerModuleVersion(entry.version, current.version)) {
        latest[entry.id] = entry;
      }
    }
  } catch (_) {
    indexFailed = true;
  }
  final entries = [
    for (final id in missing)
      if (!embedded.containsKey(id)) ?latest[id],
  ];
  final embeddedEntries = [
    for (final id in missing)
      if (embedded[id] case final package?)
        ModuleIndexEntry(
          id: package.id,
          name: package.name,
          version: package.version,
          description: package.description,
          adult: package.adult,
        ),
  ];
  final unknown = [
    for (final id in missing)
      if (!latest.containsKey(id) && !embedded.containsKey(id)) id,
  ];
  final entryById = {
    for (final entry in [...embeddedEntries, ...entries]) entry.id: entry,
  };
  final allEntries = [for (final id in missing) ?entryById[id]];
  if (allEntries.isEmpty ||
      !context.mounted ||
      !store.profile.admin ||
      store.locked ||
      store.profileEpoch != epoch) {
    if (unknown.isNotEmpty && context.mounted) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            tr('备份里的 {0} 个模块不在仓库里，也没有备份文件，需要手动安装。', [unknown.length]),
          ),
        ),
      );
    }
    return;
  }
  final accepted = await showDialog<bool>(
    context: context,
    builder: (_) => BatchInstallDialog(
      entries: allEntries,
      title: tr('安装备份里的模块？'),
      message: [
        tr('备份里有 {0} 个模块本机还没有安装，安装后按备份里的站源开关启用。', [allEntries.length]),
        if (unknown.isNotEmpty) tr('另有 {0} 个模块不在仓库里，需要手动安装。', [unknown.length]),
        if (indexFailed) tr('模块仓库暂时读不到，只安装备份里带文件的模块。'),
      ].join(''),
    ),
  );
  if (accepted != true ||
      !context.mounted ||
      !store.profile.admin ||
      store.locked ||
      store.profileEpoch != epoch) {
    return;
  }
  messenger.showSnackBar(
    SnackBar(content: Text(tr('正在安装 {0} 个模块', [allEntries.length]))),
  );
  bool canContinue() =>
      store.profile.admin && !store.locked && store.profileEpoch == epoch;
  final results = <String>[];
  if (embeddedEntries.isNotEmpty) {
    final embeddedResult = await installEmbeddedModules(
      repository,
      store,
      [for (final id in missing) ?embedded[id]],
      enable: false,
      canContinue: canContinue,
      preserveInstalledAt: true,
    );
    results.add(embeddedResult.message);
  }
  if (entries.isNotEmpty) {
    final indexedResult = await installIndexedModules(
      repository,
      store,
      entries,
      enable: false,
      canContinue: canContinue,
      preserveInstalledAt: true,
    );
    results.add(indexedResult.message);
  }
  if (context.mounted && store.profileEpoch == epoch) {
    messenger.showSnackBar(SnackBar(content: Text(results.join('，'))));
  }
}

class BatchInstallDialog extends StatelessWidget {
  const BatchInstallDialog({
    super.key,
    required this.entries,
    required this.title,
    required this.message,
  });
  final List<ModuleIndexEntry> entries;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final adult = entries.where((entry) => entry.adult).length;
    return AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Text(message),
            Text(tr('各站源可访问的域名和功能，安装后可在「已安装」里查看。')),
            for (final entry in entries)
              Row(
                spacing: 8,
                children: [
                  Expanded(child: Text('${entry.name} · ${entry.version}')),
                  if (entry.adult)
                    Text(tr('限制级'), style: TextStyle(color: colors.error)),
                ],
              ),
            if (adult > 0)
              Text(
                tr('包含 {0} 个限制级站源。', [adult]),
                style: TextStyle(color: colors.error),
              ),
            Text(tr('安装失败的会跳过，完成后提示结果。')),
          ],
        ),
      ),
      actions: [
        FocusRing(
          child: TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr('取消')),
          ),
        ),
        FocusRing(
          child: FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('全部安装')),
          ),
        ),
      ],
    );
  }
}
