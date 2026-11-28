import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/services/archive_io_service.dart';
import 'package:path/path.dart' as path;

void main() {
  group('ArchiveIoService', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('hgm_archive_io_');
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('小成员归档后可解压并校验内容', () async {
      final source = File(path.join(tempDir.path, 'source.txt'));
      final output = path.join(tempDir.path, 'small.zip');
      final extracted = path.join(tempDir.path, 'extracted');
      await source.writeAsString('anonymous fixture');

      await ArchiveIoService.createZipFromFiles(
        files: [
          ArchiveFileSource(
            sourcePath: source.path,
            archivePath: '目录/说明.txt',
          ),
        ],
        outputPath: output,
      );
      final names = await ArchiveIoService.validateAndExtract(
        zipPath: output,
        destinationDirectory: extracted,
      );

      expect(names, ['目录/说明.txt']);
      expect(
        await File(path.join(extracted, '目录', '说明.txt')).readAsString(),
        'anonymous fixture',
      );
    });

    test('兼容带 ZIP 注释的归档', () async {
      final archive = Archive()
        ..comment = 'anonymous archive comment'
        ..addFile(ArchiveFile('comment.txt', 1, [1]));
      final output = File(path.join(tempDir.path, 'comment.zip'));
      await output.writeAsBytes(ZipEncoder().encode(archive));

      final names = await ArchiveIoService.validateAndExtract(
        zipPath: output.path,
      );

      expect(names, ['comment.txt']);
    });

    test('兼容历史 BZIP2 成员并流式还原', () async {
      final archive = Archive()
        ..addFile(
          ArchiveFile.bytes('bzip.txt', 'anonymous bzip fixture'.codeUnits)
            ..compression = CompressionType.bzip2,
        );
      final output = File(path.join(tempDir.path, 'bzip.zip'));
      await output.writeAsBytes(ZipEncoder().encode(archive));
      final extracted = path.join(tempDir.path, 'bzip-out');

      await ArchiveIoService.validateAndExtract(
        zipPath: output.path,
        destinationDirectory: extracted,
      );

      expect(
        await File(path.join(extracted, 'bzip.txt')).readAsString(),
        'anonymous bzip fixture',
      );
    });

    test('大于压缩阈值的成员仍可归档并还原', () async {
      final source = File(path.join(tempDir.path, 'large.bin'));
      final handle = await source.open(mode: FileMode.write);
      await handle.truncate(9 * 1024 * 1024);
      await handle.close();
      final output = path.join(tempDir.path, 'large.zip');
      final extracted = path.join(tempDir.path, 'large-out');

      await ArchiveIoService.createZipFromFiles(
        files: [
          ArchiveFileSource(sourcePath: source.path, archivePath: 'large.bin')
        ],
        outputPath: output,
      );
      expect(await File(output).length(), greaterThan(8 * 1024 * 1024));
      await ArchiveIoService.validateAndExtract(
        zipPath: output,
        destinationDirectory: extracted,
      );

      expect(await File(path.join(extracted, 'large.bin')).length(),
          9 * 1024 * 1024);
    });

    test('高压缩比成员按实际展开大小校验', () async {
      final source = File(path.join(tempDir.path, 'repeated.bin'));
      final handle = await source.open(mode: FileMode.write);
      await handle.truncate(4 * 1024 * 1024);
      await handle.close();
      final output = path.join(tempDir.path, 'repeated.zip');
      final extracted = path.join(tempDir.path, 'repeated-out');

      await ArchiveIoService.createZipFromFiles(
        files: [
          ArchiveFileSource(
              sourcePath: source.path, archivePath: 'repeated.bin'),
        ],
        outputPath: output,
      );
      expect(await File(output).length(), lessThan(128 * 1024));
      await ArchiveIoService.validateAndExtract(
        zipPath: output,
        destinationDirectory: extracted,
      );

      expect(
        await File(path.join(extracted, 'repeated.bin')).length(),
        4 * 1024 * 1024,
      );
    });

    test('声明展开总量超限时在解压前拒绝', () async {
      final output = await _writeArchive(tempDir, {
        'small.txt': [1, 2, 3]
      });
      final bytes = await output.readAsBytes();
      _rewriteZipWord(
          bytes, 0x04034b50, 22, ArchiveIoService.maxExpandedBytes + 1);
      _rewriteZipWord(
          bytes, 0x02014b50, 24, ArchiveIoService.maxExpandedBytes + 1);
      await output.writeAsBytes(bytes);

      await expectLater(
        ArchiveIoService.validateAndExtract(zipPath: output.path),
        throwsA(isA<FormatException>()),
      );
    });

    test('实际展开量超过 ZIP 声明大小时立即拒绝', () async {
      final source = File(path.join(tempDir.path, 'bomb-source.bin'));
      final handle = await source.open(mode: FileMode.write);
      await handle.truncate(4 * 1024 * 1024);
      await handle.close();
      final zipPath = path.join(tempDir.path, 'bomb.zip');
      await ArchiveIoService.createZipFromFiles(
        files: [
          ArchiveFileSource(sourcePath: source.path, archivePath: 'bomb.bin'),
        ],
        outputPath: zipPath,
      );
      final zip = File(zipPath);
      final bytes = await zip.readAsBytes();
      _rewriteZipWord(bytes, 0x04034b50, 22, 2 * 1024 * 1024);
      _rewriteZipWord(bytes, 0x02014b50, 24, 2 * 1024 * 1024);
      await zip.writeAsBytes(bytes);

      await expectLater(
        ArchiveIoService.validateAndExtract(
          zipPath: zipPath,
          destinationDirectory: path.join(tempDir.path, 'bomb-out'),
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('中央目录条目数超限时不构造条目对象', () async {
      final output = await _writeArchive(tempDir, {
        'small.txt': [1, 2, 3]
      });
      final bytes = await output.readAsBytes();
      _rewriteZipShort(bytes, 0x06054b50, 8, ArchiveIoService.maxEntries + 1);
      _rewriteZipShort(bytes, 0x06054b50, 10, ArchiveIoService.maxEntries + 1);
      await output.writeAsBytes(bytes);

      await expectLater(
        ArchiveIoService.validateAndExtract(zipPath: output.path),
        throwsA(isA<FormatException>()),
      );
    });

    test('CRC 损坏时拒绝解压', () async {
      final output = await _writeArchive(tempDir, {
        'small.txt': [1, 2, 3]
      });
      final bytes = await output.readAsBytes();
      _rewriteZipWord(bytes, 0x04034b50, 14, 1);
      _rewriteZipWord(bytes, 0x02014b50, 16, 1);
      await output.writeAsBytes(bytes);

      await expectLater(
        ArchiveIoService.validateAndExtract(zipPath: output.path),
        throwsA(isA<FormatException>()),
      );
    });

    test('拒绝越界路径、符号链接和文件目录冲突', () async {
      for (final files in [
        {
          '../outside.txt': [1]
        },
        {
          'safe/../outside.txt': [1]
        },
        {
          'node': [1],
          'node/child.txt': [2]
        },
      ]) {
        final archive = await _writeArchive(tempDir, files);
        await expectLater(
          ArchiveIoService.validateAndExtract(zipPath: archive.path),
          throwsA(isA<FormatException>()),
        );
      }

      final linkArchive = Archive()
        ..addFile(ArchiveFile('link', 1, [0])..mode = 0xa1ff);
      final output = File(path.join(tempDir.path, 'link.zip'));
      await output.writeAsBytes(ZipEncoder().encode(linkArchive));
      await expectLater(
        ArchiveIoService.validateAndExtract(zipPath: output.path),
        throwsA(isA<FormatException>()),
      );
    });
  });
}

Future<File> _writeArchive(
  Directory directory,
  Map<String, List<int>> files,
) async {
  final archive = Archive();
  for (final entry in files.entries) {
    archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
  }
  final output = File(path.join(directory.path, 'fixture.zip'));
  await output.writeAsBytes(ZipEncoder().encode(archive));
  return output;
}

void _rewriteZipWord(List<int> bytes, int signature, int offset, int value) {
  for (var index = 0; index <= bytes.length - 4; index++) {
    final current = bytes[index] |
        (bytes[index + 1] << 8) |
        (bytes[index + 2] << 16) |
        (bytes[index + 3] << 24);
    if (current != signature) continue;
    final position = index + offset;
    for (var byte = 0; byte < 4; byte++) {
      bytes[position + byte] = (value >> (byte * 8)) & 0xff;
    }
    return;
  }
  throw StateError('ZIP header not found');
}

void _rewriteZipShort(List<int> bytes, int signature, int offset, int value) {
  for (var index = bytes.length - 4; index >= 0; index--) {
    final current = bytes[index] |
        (bytes[index + 1] << 8) |
        (bytes[index + 2] << 16) |
        (bytes[index + 3] << 24);
    if (current != signature) continue;
    final position = index + offset;
    bytes[position] = value & 0xff;
    bytes[position + 1] = (value >> 8) & 0xff;
    return;
  }
  throw StateError('ZIP footer not found');
}
