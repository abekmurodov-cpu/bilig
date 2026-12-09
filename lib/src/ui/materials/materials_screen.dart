import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/app_strings.dart';
import '../../materials/course_material.dart';
import '../../materials/material_providers.dart';
import '../widgets/file_io.dart';
import '../widgets/ios.dart';
import 'reader_screen.dart';

/// Largest file accepted, to keep the app's storage sane.
const int maxMaterialBytes = 100 * 1024 * 1024;

/// A course's lecture materials: add, open, rename, remove.
class MaterialsScreen extends ConsumerStatefulWidget {
  const MaterialsScreen({super.key, required this.category});

  final String category;

  @override
  ConsumerState<MaterialsScreen> createState() => _MaterialsScreenState();
}

class _MaterialsScreenState extends ConsumerState<MaterialsScreen> {
  bool _over = false;
  bool _adding = false;

  static bool get _desktop =>
      !kIsWeb &&
      const {TargetPlatform.macOS, TargetPlatform.windows, TargetPlatform.linux}
          .contains(defaultTargetPlatform);

  @override
  void initState() {
    super.initState();
    ownDropTargets++;
  }

  @override
  void dispose() {
    ownDropTargets--;
    super.dispose();
  }

  Future<void> _pick() async {
    final files = await pickFiles(context.s.materials, acceptedExtensions);
    await _add(files);
  }

  Future<void> _add(List<(String, Uint8List)> files) async {
    if (files.isEmpty) return;
    final strings = context.s;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _adding = true);
    var added = 0;
    CourseMaterial? last;
    try {
      for (final (name, bytes) in files) {
        if (bytes.length > maxMaterialBytes) {
          messenger.showSnackBar(SnackBar(content: Text(strings.materialTooBig(name))));
          continue;
        }
        last = await ref.read(materialsProvider.notifier).add(widget.category, name, bytes);
        added++;
      }
    } finally {
      if (mounted) setState(() => _adding = false);
    }
    if (added == 0 || !mounted) return;
    if (added == 1 && last != null && last.kind != MaterialKind.other) {
      await _open(last);
    } else {
      messenger.showSnackBar(SnackBar(content: Text(strings.materialsAdded(added))));
    }
  }

  Future<void> _open(CourseMaterial material) async {
    if (material.kind == MaterialKind.other) {
      await _openElsewhere(material);
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => ReaderScreen(materialId: material.id),
    ));
  }

  Future<void> _openElsewhere(CourseMaterial material) async {
    final strings = context.s;
    final messenger = ScaffoldMessenger.of(context);
    final path = await ref.read(materialsProvider.notifier).pathOf(material);
    final ok = path != null && await launchUrl(Uri.file(path));
    if (!ok) messenger.showSnackBar(SnackBar(content: Text(strings.fileMissing)));
  }

  Future<void> _rename(CourseMaterial material) async {
    final name = await showIosPrompt(context,
        title: context.s.renameMaterial, initial: material.title, confirm: context.s.save);
    final clean = name?.trim() ?? '';
    if (clean.isEmpty) return;
    final ext = material.extension;
    final full = ext.isEmpty || clean.toLowerCase().endsWith('.$ext') ? clean : '$clean.$ext';
    await ref.read(materialsProvider.notifier).put(material.copyWith(name: full));
  }

  Future<void> _delete(CourseMaterial material) async {
    final ok = await showIosConfirm(context,
        title: context.s.deleteMaterial,
        message: context.s.deleteMaterialBody,
        confirm: context.s.delete,
        destructive: true);
    if (ok) await ref.read(materialsProvider.notifier).remove(material);
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.s;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final loading = ref.watch(materialsProvider).isLoading;
    final materials = ref.watch(courseMaterialsProvider(widget.category));

    Widget body = materials.isEmpty
        ? Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.auto_stories_outlined, size: 56, color: scheme.primary),
                    const SizedBox(height: 16),
                    Text(strings.materialsEmpty,
                        textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      onPressed: _adding ? null : _pick,
                      icon: const Icon(Icons.add),
                      label: Text(strings.addMaterial),
                    ),
                    if (_desktop) ...[
                      const SizedBox(height: 10),
                      Text(strings.materialsDropHint,
                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.outline)),
                    ],
                  ],
                ),
              ),
            ),
          )
        : ListView.separated(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 24 + MediaQuery.paddingOf(context).bottom),
            itemCount: materials.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, i) => _MaterialTile(
              material: materials[i],
              onTap: () => _open(materials[i]),
              onRename: () => _rename(materials[i]),
              onDelete: () => _delete(materials[i]),
              onOpenElsewhere: () => _openElsewhere(materials[i]),
            ),
          );
    if (loading && materials.isEmpty) body = const Center(child: CupertinoActivityIndicator());

    if (_desktop) {
      body = DropTarget(
        onDragEntered: (_) => setState(() => _over = true),
        onDragExited: (_) => setState(() => _over = false),
        onDragDone: (details) async {
          setState(() => _over = false);
          await _add([for (final f in details.files) (f.name, await f.readAsBytes())]);
        },
        child: Stack(children: [
          Positioned.fill(child: body),
          if (_over)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  margin: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: scheme.primary, width: 2),
                  ),
                  alignment: Alignment.center,
                  child: Icon(Icons.file_download_outlined, size: 48, color: scheme.primary),
                ),
              ),
            ),
        ]),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(strings.materials),
            Text(widget.category,
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
          ],
        ),
        actions: [
          if (_adding)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: CupertinoActivityIndicator(),
            )
          else
            IconButton(
              tooltip: strings.addMaterial,
              onPressed: _pick,
              icon: const Icon(Icons.add),
            ),
        ],
      ),
      body: body,
    );
  }
}

/// The icon and colour that say what kind of file a material is.
(IconData, Color) materialLook(CourseMaterial m) => switch (m.extension) {
      'pdf' => (Icons.picture_as_pdf_outlined, const Color(0xFFD93F3F)),
      'docx' || 'doc' || 'odt' || 'rtf' => (Icons.description_outlined, const Color(0xFF2B6CD9)),
      'xlsx' || 'xls' || 'ods' || 'csv' || 'tsv' => (Icons.table_chart_outlined, const Color(0xFF1E8E4E)),
      'pptx' || 'ppt' || 'odp' => (Icons.slideshow_outlined, const Color(0xFFD9692B)),
      'png' || 'jpg' || 'jpeg' || 'webp' || 'gif' || 'heic' => (Icons.image_outlined, const Color(0xFF8E5BD9)),
      _ => (Icons.article_outlined, const Color(0xFF6B7280)),
    };

String _size(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
}

class _MaterialTile extends StatelessWidget {
  const _MaterialTile({
    required this.material,
    required this.onTap,
    required this.onRename,
    required this.onDelete,
    required this.onOpenElsewhere,
  });

  final CourseMaterial material;
  final VoidCallback onTap;
  final VoidCallback onRename;
  final VoidCallback onDelete;
  final VoidCallback onOpenElsewhere;

  @override
  Widget build(BuildContext context) {
    final strings = context.s;
    final theme = Theme.of(context);
    final (icon, color) = materialLook(material);
    final details = [
      material.extension.toUpperCase(),
      _size(material.size),
      if (material.pageCount != null && material.pageCount! > 1)
        strings.pageOf(material.lastPage, material.pageCount!),
      if (material.highlights.isNotEmpty) strings.highlightsCount(material.highlights.length),
    ].join(' · ');
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        onTap: onTap,
        contentPadding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
        leading: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: color),
        ),
        title: Text(material.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Text(details, style: theme.textTheme.bodySmall),
        trailing: PopupMenuButton<String>(
          onSelected: (v) => switch (v) {
            'rename' => onRename(),
            'elsewhere' => onOpenElsewhere(),
            _ => onDelete(),
          },
          itemBuilder: (_) => [
            PopupMenuItem(value: 'rename', child: Text(strings.renameMaterial)),
            PopupMenuItem(value: 'elsewhere', child: Text(strings.openElsewhere)),
            PopupMenuItem(value: 'delete', child: Text(strings.delete)),
          ],
        ),
      ),
    );
  }
}
