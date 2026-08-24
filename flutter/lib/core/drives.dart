/// Mounted-partition discovery for the Computer view and the Devices sidebar
/// section, mirroring `src/core/drives.ts`. Uses `df -Pk` so it works on
/// Linux and macOS without native bindings; returns an empty list elsewhere.
library mariner.drives;

import 'dart:convert';
import 'dart:io';

import 'types.dart';

/// Filesystem types that are never user-visible storage.
const _ignoredFs = {
  'proc', 'sysfs', 'devtmpfs', 'devfs', 'cgroup', 'cgroup2', 'pstore',
  'securityfs', 'debugfs', 'tracefs', 'fusectl', 'configfs', 'binfmt_misc',
  'rpc_pipefs', 'bpf', 'autofs', 'hugetlbfs', 'mqueue', 'selinuxfs',
  'overlay', 'squashfs', 'tmpfs', 'ramfs', 'efivarfs', 'nsfs',
};

/// Filesystems typically mounted at paths users shouldn't see as drives.
const _ignoredMounts = {
  '/proc', '/sys', '/dev', '/run', '/boot/efi', '/boot',
  '/var/tmp', '/var/run', '/snap',
};

/// Lists mounted partitions by parsing `df -Pk` output.
Future<List<Partition>> mountedPartitions() async {
  if (!Platform.isLinux && !Platform.isMacOS) return [];
  try {
    final result = await Process.run('df', ['-Pk'], stdoutEncoding: utf8);
    if (result.exitCode != 0) return [];
    return _parseDf(result.stdout.toString());
  } catch (_) {
    return [];
  }
}

List<Partition> _parseDf(String output) {
  final out = <Partition>[];
  final seen = <String>{};
  final lines = output.split('\n');
  for (var i = 1; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line.isEmpty) continue;
    // Use a lazy split that tolerates spaces in mount points.
    final parts = line.split(RegExp(r'\s+'));
    if (parts.length < 6) continue;
    final fsType = _typeOf(parts[0]);
    if (_ignoredFs.contains(fsType)) continue;
    final totalKb = int.tryParse(parts[1]) ?? 0;
    final usedKb = int.tryParse(parts[2]) ?? 0;
    final availKb = int.tryParse(parts[3]) ?? 0;
    final mountPoint = parts[5];
    if (mountPoint.length == 0) continue;
    if (_ignoredMounts.contains(mountPoint)) continue;
    if (!seen.add(mountPoint)) continue;
    out.add(Partition(
      mountPoint: mountPoint,
      fsType: fsType,
      totalBytes: totalKb * 1024,
      usedBytes: usedKb * 1024,
      availableBytes: availKb * 1024,
      device: parts[0],
    ));
  }
  out.sort((a, b) => a.mountPoint.compareTo(b.mountPoint));
  return out;
}

/// Best-effort filesystem type: `df` doesn't print it, so infer from the
/// device path and known pseudo-filesystems (the absence of a device means
/// tmpfs/overlay, which we already ignore).
String _typeOf(String device) {
  if (device.startsWith('/dev/')) {
    if (device.contains('loop')) return 'squashfs';
    return 'ext4';
  }
  if (device.isEmpty) return 'tmpfs';
  return device;
}
