import 'dart:io';
import 'dart:typed_data';

import 'package:hive_ce/hive.dart';
import 'package:path_provider/path_provider.dart';

import 'course_material.dart';

/// Keeps course materials: their details and their files.
abstract class MaterialStore {
  Future<List<CourseMaterial>> getAll();
  Future<void> save(CourseMaterial material);

  /// Saves a new material's file.
  Future<void> putFile(String id, String extension, Uint8List bytes);
  Future<Uint8List?> readFile(CourseMaterial material);

  /// Where the file is on disk, for viewers and other apps (null in memory).
  Future<String?> pathOf(CourseMaterial material);
  Future<void> delete(CourseMaterial material);
}

/// Details in a Hive box, files in the app's support folder.
class HiveMaterialStore implements MaterialStore {
  HiveMaterialStore._(this._box, this._dir);

  static const boxName = 'course_materials';

  final Box<String> _box;
  final Directory _dir;

  static Future<HiveMaterialStore> open() async {
    final box = await Hive.openBox<String>(boxName);
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}${Platform.pathSeparator}materials');
    await dir.create(recursive: true);
    return HiveMaterialStore._(box, dir);
  }

  File _file(String id, String extension) => File(
      '${_dir.path}${Platform.pathSeparator}$id${extension.isEmpty ? '' : '.$extension'}');

  @override
  Future<List<CourseMaterial>> getAll() async => [
        for (final json in _box.values) ?CourseMaterial.fromJson(json),
      ];

  @override
  Future<void> save(CourseMaterial material) => _box.put(material.id, material.toJson());

  @override
  Future<void> putFile(String id, String extension, Uint8List bytes) =>
      _file(id, extension).writeAsBytes(bytes, flush: true);

  @override
  Future<Uint8List?> readFile(CourseMaterial material) async {
    final f = _file(material.id, material.extension);
    return await f.exists() ? f.readAsBytes() : null;
  }

  @override
  Future<String?> pathOf(CourseMaterial material) async {
    final f = _file(material.id, material.extension);
    return await f.exists() ? f.path : null;
  }

  @override
  Future<void> delete(CourseMaterial material) async {
    await _box.delete(material.id);
    final f = _file(material.id, material.extension);
    if (await f.exists()) await f.delete();
  }
}

/// For tests and previews.
class MemoryMaterialStore implements MaterialStore {
  final Map<String, CourseMaterial> materials = {};
  final Map<String, Uint8List> files = {};

  @override
  Future<List<CourseMaterial>> getAll() async => materials.values.toList();

  @override
  Future<void> save(CourseMaterial material) async => materials[material.id] = material;

  @override
  Future<void> putFile(String id, String extension, Uint8List bytes) async => files[id] = bytes;

  @override
  Future<Uint8List?> readFile(CourseMaterial material) async => files[material.id];

  @override
  Future<String?> pathOf(CourseMaterial material) async => null;

  @override
  Future<void> delete(CourseMaterial material) async {
    materials.remove(material.id);
    files.remove(material.id);
  }
}
