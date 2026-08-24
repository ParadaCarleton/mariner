/// Places sidebar with sections (Recent, Home, XDG dirs, Trash, Computer,
/// Bookmarks, Devices, Tags), mirroring `src/ui/sidebar.ts`.
library mariner.sidebar;

import 'package:flutter/material.dart';

import '../core/types.dart' show tagUri;
import '../services/places_service.dart';
import 'pane_controller.dart';

class Sidebar extends StatefulWidget {
  const Sidebar({
    super.key,
    required this.services,
    required this.currentLocation,
    required this.onNavigate,
    required this.onContext,
    required this.reloadToken,
  });

  final AppServices services;
  final String? currentLocation;
  final void Function(String location) onNavigate;

  /// Called with the place and a position for the context menu.
  final void Function(Place place, Offset position) onContext;

  /// Incremented by the window to force a re-list (bookmarks changed etc.).
  final int reloadToken;

  @override
  State<Sidebar> createState() => _SidebarState();
}

class _SidebarState extends State<Sidebar> {
  List<Place> _devices = [];
  bool _devicesLoaded = false;

  @override
  void initState() {
    super.initState();
    _reload(context);
  }

  @override
  void didUpdateWidget(Sidebar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reloadToken != widget.reloadToken) {
      _reload(context);
    }
  }

  Future<void> _reload(BuildContext context) async {
    final devices = await devices();
    if (!mounted) return;
    setState(() {
      _devices = devices;
      _devicesLoaded = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final hidden = widget.services.prefs.prefs.sidebarHidden;
    final places = fixedPlaces()
        .where((p) => !hidden.contains(p.id))
        .toList();
    final bookmarks =
        bookmarks().where((p) => !hidden.contains('bookmarks')).toList();
    final tagsVisible = widget.services.prefs.prefs.tagsEnabled &&
        !hidden.contains('tags') &&
        widget.services.tags.allTags().isNotEmpty;

    return Container(
      width: 190,
      color: Theme.of(context).colorScheme.surfaceContainerLowest,
      child: ListView(
        padding: const EdgeInsets.symmetric(vertical: 6),
        children: [
          if (!hidden.contains('computer'))
            _item(context, computerPlace, enabled: true),
          for (final place in places) _item(context, place, enabled: true),
          if (!hidden.contains('devices') && _devicesLoaded && _devices.isNotEmpty) ...[
            const _SectionLabel('Devices'),
            for (final device in _devices) _item(context, device, enabled: true),
          ],
          if (bookmarks.isNotEmpty) ...[
            const _SectionLabel('Bookmarks'),
            for (final bookmark in bookmarks)
              _item(context, bookmark, enabled: true),
          ],
          if (tagsVisible) ...[
            const _SectionLabel('Tags'),
            for (final tag in widget.services.tags.allTags())
              _item(
                context,
                Place(
                  id: 'tag:$tag',
                  label: tag,
                  icon: Icons.label_outline,
                  location: tagUri(tag),
                ),
                enabled: true,
              ),
          ],
        ],
      ),
    );
  }

  Widget _item(BuildContext context, Place place, {required bool enabled}) {
    final selected = widget.currentLocation == place.location;
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: selected ? scheme.primaryContainer : Colors.transparent,
      child: InkWell(
        onTap: () => widget.onNavigate(place.location),
        onSecondaryTapDown: (d) => widget.onContext(place, d.globalPosition),
        child: Row(
          children: [
            const SizedBox(width: 8),
            Icon(
              place.icon,
              size: 16,
              color: selected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                place.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  color: selected
                      ? scheme.onPrimaryContainer
                      : scheme.onSurface,
                  fontWeight:
                      selected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 4),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
