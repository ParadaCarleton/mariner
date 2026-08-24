//! Sidebar with places and mounted volumes.

import 'package:flutter/material.dart';

import '../core/formats.dart';
import '../core/mime_icons.dart';
import '../models.dart';
import '../state/app_state.dart';

class Sidebar extends StatelessWidget {
  final AppState state;
  const Sidebar({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final places = state.places.where((p) => p.kind != 'mount').toList();
    final mounts = state.places.where((p) => p.kind == 'mount').toList();
    final activePath = state.activePane.cwd;

    return Material(
      color: scheme.surfaceVariant,
      child: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: <Widget>[
          if (places.isNotEmpty) ...[
            const _SectionLabel('Places'),
            for (final p in places)
              _PlaceTile(
                place: p,
                active: p.path == activePath,
                onTap: () => state.navigate(p.path),
              ),
          ],
          if (mounts.isNotEmpty) ...[
            const SizedBox(height: 12),
            const _SectionLabel('Devices'),
            for (final m in mounts)
              _MountTile(
                place: m,
                active: m.path == activePath,
                onTap: () => state.navigate(m.path),
              ),
          ],
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 2),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          fontSize: 11,
          letterSpacing: 0.8,
          color: scheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _PlaceTile extends StatelessWidget {
  final Place place;
  final bool active;
  final VoidCallback onTap;

  const _PlaceTile({required this.place, required this.active, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = active ? scheme.primaryContainer : Colors.transparent;
    final fg = active ? scheme.onPrimaryContainer : scheme.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Row(
              children: <Widget>[
                Icon(iconForPlace(place), size: 18, color: fg),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    place.name,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13.5, color: fg),
                  ),
                ),
                if (place.trashCount != null && place.trashCount! > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                      color: scheme.primary,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Text(
                      '${place.trashCount}',
                      style: TextStyle(fontSize: 11, color: scheme.onPrimary),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MountTile extends StatelessWidget {
  final Place place;
  final bool active;
  final VoidCallback onTap;

  const _MountTile({required this.place, required this.active, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = active ? scheme.primaryContainer : Colors.transparent;
    final fg = active ? scheme.onPrimaryContainer : scheme.onSurface;
    final total = place.totalBytes ?? 0;
    final free = place.freeBytes ?? 0;
    final fraction = total > 0 ? free / total : 0.0;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(iconForPlace(place), size: 18, color: fg),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        place.name,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13.5, color: fg),
                      ),
                    ),
                  ],
                ),
                if (total > 0) ...[
                  const SizedBox(height: 3),
                  Padding(
                    padding: const EdgeInsets.only(left: 28),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(
                            value: fraction.clamp(0.0, 1.0).toDouble(),
                            minHeight: 3,
                            backgroundColor: scheme.surfaceVariantest,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${formatSize(free)} free',
                          style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
