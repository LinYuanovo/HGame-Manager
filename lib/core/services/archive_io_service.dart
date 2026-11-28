import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart' hide ZLibDecoder;
import 'package:path/path.dart' as path;

class ArchiveFileSource {
  final String sourcePath;
  final String archivePath;
  final bool store;

  const ArchiveFileSource({
    required this.sourcePath,
    required this.archivePath,
    this.store = false,
  });
}

/// ZIP 编解码在后台执行；调用方传入路径并持有暂存目录。
class ArchiveIoService {
  static const maxArchiveBytes = 500 * 1024 * 1024;
  static const maxExpandedBytes = 500 * 1024 * 1024;
  static const maxManifestBytes = 16 * 1024 * 1024;
  static const maxEntries = 50000;
  static const _smallMemberBytes = 8 * 1024 * 1024;
  static const _maxNameBytes = 4096;
  static const _maxCentralDirectoryBytes = 32 * 1024 * 1024;

  static Future<int> createZipFromDirectory({
    required String sourceDirectory,
    required String outputPath,
    String? extraFileName,
    String? extraFileContent,
  }) =>
      Isolate.run(() async {
        if (await FileSystemEntity.type(sourceDirectory, followLinks: false) !=
                FileSystemEntityType.directory ||
            path.isWithin(
                path.absolute(sourceDirectory), path.absolute(outputPath))) {
          throw const FileSystemException('备份源目录或暂存位置无效');
        }
        return _create(outputPath, (writer) async {
          if (extraFileName != null && extraFileContent != null) {
            final bytes = utf8.encode(extraFileContent);
            writer.add(ArchiveFile(extraFileName, bytes.length, bytes));
          }
          await for (final entry in Directory(sourceDirectory).list(
            recursive: true,
            followLinks: false,
          )) {
            final name = path
                .relative(entry.path, from: sourceDirectory)
                .replaceAll('\\', '/');
            if (entry is File) {
              await writer.addFile(
                  ArchiveFileSource(sourcePath: entry.path, archivePath: name));
            } else if (entry is Directory) {
              writer.add(ArchiveFile.directory('$name/'));
            } else {
              throw const FileSystemException('备份不支持符号链接或特殊文件');
            }
          }
        });
      });

  static Future<int> createZipFromFiles({
    required List<ArchiveFileSource> files,
    required String outputPath,
  }) =>
      Isolate.run(() => _create(outputPath, (writer) async {
            for (final file in files) {
              await writer.addFile(file);
            }
          }));

  static Future<List<String>> validateAndExtract({
    required String zipPath,
    String? destinationDirectory,
  }) =>
      Isolate.run(() => _readZip(zipPath, destinationDirectory));

  static Future<int> _create(
    String outputPath,
    Future<void> Function(_ZipWriter) write,
  ) async {
    final output = _LimitedZipOutput(outputPath);
    try {
      final encoder = ZipEncoder()
        ..startEncode(output, level: DeflateLevel.bestSpeed);
      await write(_ZipWriter(encoder));
      encoder.endEncode();
      return output.length;
    } finally {
      await output.close();
    }
  }

  static Future<List<String>> _readZip(
      String zipPath, String? destination) async {
    if (await FileSystemEntity.type(zipPath, followLinks: false) !=
            FileSystemEntityType.file ||
        await File(zipPath).length() > maxArchiveBytes) {
      throw const FormatException('备份文件不是普通文件或超过 500 MiB 限制');
    }
    final root = destination == null ? null : Directory(destination);
    if (root != null) {
      await root.create(recursive: true);
      if (await root.list().any((_) => true)) {
        throw const FileSystemException('解压暂存目录必须为空');
      }
    }

    final input = InputFileStream(zipPath);
    try {
      final (
        entryCount,
        centralOffset,
        centralSize,
        eocdOffset,
        payloadOffsets,
        entries,
      ) = _preflightDirectory(input);
      if (entries.length != entryCount ||
          centralOffset + centralSize > eocdOffset) {
        throw const FormatException('ZIP 中央目录数据不一致');
      }
      final names = <String>[];
      final seen = <String, bool>{};
      final directories = <String>{};
      var totalBytes = 0;
      for (final header in entries) {
        final type = (header.externalFileAttributes >> 16) & 0xf000;
        final compression = switch (header.compressionMethod) {
          0 => CompressionType.none,
          8 => CompressionType.deflate,
          12 => CompressionType.bzip2,
          _ => null,
        };
        if ((type != 0 && type != 0x8000 && type != 0x4000) ||
            (header.generalPurposeBitFlag & 1) != 0 ||
            compression == null ||
            header.diskNumberStart != 0 ||
            header.localHeaderOffset < 0 ||
            header.localHeaderOffset > centralOffset - 30 ||
            header.compressedSize < 0 ||
            header.compressedSize >
                centralOffset - header.localHeaderOffset - 30) {
          throw const FormatException('ZIP 成员类型、压缩方法或头信息无效');
        }
        final name = header.filename.replaceAll('\\', '/');
        final isDirectory = name.endsWith('/') || type == 0x4000;
        final archiveName =
            isDirectory && !name.endsWith('/') ? '$name/' : name;
        _checkName(archiveName, seen, directories);
        final size = header.uncompressedSize;
        if (size < 0 || (isDirectory && size != 0)) {
          throw const FormatException('ZIP 成员头信息不一致');
        }
        if (size > maxExpandedBytes - totalBytes) {
          throw const FormatException('ZIP 解压总大小超过 500 MiB 限制');
        }
        totalBytes += size;
        names.add(archiveName);
        final target = root == null || isDirectory
            ? null
            : File(path.join(root.path, archiveName));
        await target?.parent.create(recursive: true);
        final output = _VerifiedOutput(target?.path, size);
        try {
          final payloadOffset = payloadOffsets[header.localHeaderOffset]!;
          final raw = InputFileStream.fromFileStream(
            input,
            position: payloadOffset,
            length: header.compressedSize,
          );
          if (compression == CompressionType.deflate &&
              (!isDirectory || raw.length > 0)) {
            final decoder = ZLibDecoder(raw: true)
                .startChunkedConversion(_VerifiedSink(output));
            _copyChunks(raw, decoder);
            decoder.close();
          } else if (compression == CompressionType.bzip2 && raw.length > 0) {
            if (!BZip2Decoder().decodeStream(raw, output)) {
              throw const FormatException('ZIP BZIP2 成员数据损坏');
            }
          } else {
            _copyChunks(raw, _VerifiedSink(output));
          }
          output.flush();
          if (output.length != size || output.crc != header.crc32) {
            throw const FormatException('ZIP 文件大小或 CRC 校验失败');
          }
        } finally {
          await output.finish();
        }
        if (isDirectory && root != null) {
          await Directory(path.join(root.path, archiveName))
              .create(recursive: true);
        }
      }
      return names;
    } finally {
      await input.close();
    }
  }

  // 先限制目录尺寸、条目数和本地数据边界，再逐条解析中央目录。
  static (int, int, int, int, Map<int, int>, List<ZipFileHeader>)
      _preflightDirectory(
    InputFileStream input,
  ) {
    const footerLength = 22;
    final fileLength = input.length;
    final tailStart = math.max(0, fileLength - footerLength - 0xffff);
    final tailLength = fileLength - tailStart;
    final tail = ByteData.sublistView(
      input.subset(position: tailStart, length: tailLength).toUint8List(),
    );
    int u16(int offset) => tail.getUint16(offset, Endian.little);
    int u32(int offset) => tail.getUint32(offset, Endian.little);
    for (var index = tailLength - footerLength; index >= 0; index--) {
      if (u32(index) != ZipDirectory.eocdSignature ||
          index + footerLength + u16(index + 20) != tailLength) {
        continue;
      }
      final footerOffset = tailStart + index;
      var end = footerOffset;
      var count = u16(index + 10);
      var size = u32(index + 12);
      var offset = u32(index + 16);
      if (u16(index + 4) != 0 ||
          u16(index + 6) != 0 ||
          u16(index + 8) != count) {
        throw const FormatException('不支持分卷 ZIP 文件');
      }
      final locatorOffset = footerOffset - ZipDirectory.zip64EocdLocatorSize;
      final needsZip64 =
          count == 0xffff || size == 0xffffffff || offset == 0xffffffff;
      if (needsZip64 && locatorOffset >= 0) {
        final locator = input.subset(position: locatorOffset, length: 20);
        if (locator.readUint32() != ZipDirectory.zip64EocdLocatorSignature) {
          throw const FormatException('缺少 ZIP64 目录定位记录');
        } else {
          final disk = locator.readUint32();
          end = locator.readUint64();
          if (disk != 0 ||
              locator.readUint32() != 1 ||
              end < 0 ||
              end > locatorOffset - ZipDirectory.zip64EocdSize) {
            throw const FormatException('ZIP64 目录位置无效');
          }
          final footer = input.subset(position: end, length: 56);
          if (footer.readUint32() != ZipDirectory.zip64EocdSignature ||
              footer.readUint64() != locatorOffset - end - 12) {
            throw const FormatException('ZIP64 目录结构无效');
          }
          footer.skip(4);
          if (footer.readUint32() != 0 || footer.readUint32() != 0) {
            throw const FormatException('不支持分卷 ZIP 文件');
          }
          final diskEntries = footer.readUint64();
          count = footer.readUint64();
          size = footer.readUint64();
          offset = footer.readUint64();
          if (diskEntries != count) {
            throw const FormatException('ZIP64 条目数量不一致');
          }
        }
      } else if (needsZip64) {
        throw const FormatException('缺少 ZIP64 目录定位记录');
      }
      if (count < 0 ||
          count > maxEntries ||
          size < 0 ||
          size > _maxCentralDirectoryBytes ||
          size < count * 46 ||
          offset < 0 ||
          offset > end ||
          size != end - offset) {
        throw const FormatException('ZIP 中央目录超限或结构无效');
      }
      if (offset + size != end) {
        throw const FormatException('ZIP 中央目录位置无效');
      }
      final (payloadOffsets, entries) =
          _validateCentralDirectory(input, offset, size, count);
      return (
        count,
        offset,
        size,
        footerOffset,
        payloadOffsets,
        entries,
      );
    }
    throw const FormatException('备份不是有效的 ZIP 文件');
  }

  static void _copyChunks(InputStream source, Sink<List<int>> target) {
    while (source.length > 0) {
      target.add(
          source.readBytes(math.min(64 * 1024, source.length)).toUint8List());
    }
  }

  static (Map<int, int>, List<ZipFileHeader>) _validateCentralDirectory(
    InputFileStream input,
    int offset,
    int size,
    int expectedCount,
  ) {
    final directory = input.subset(position: offset, length: size);
    var count = 0;
    var expandedBytes = 0;
    final payloadOffsets = <int, int>{};
    final ranges = <(int, int)>[];
    final entries = <ZipFileHeader>[];
    while (directory.length > 0) {
      final recordStart = directory.position;
      if (directory.length < 46 ||
          directory.readUint32() != ZipFileHeader.signature) {
        throw const FormatException('ZIP 中央目录条目结构无效');
      }
      final lengths = directory.subset(position: recordStart + 28, length: 6);
      final nameLength = lengths.readUint16();
      final extraLength = lengths.readUint16();
      final commentLength = lengths.readUint16();
      final recordLength = 46 + nameLength + extraLength + commentLength;
      if (recordLength > directory.length + 4) {
        throw const FormatException('ZIP 中央目录长度无效');
      }
      final header = ZipFileHeader()..read(directory);
      if (directory.position != recordStart + recordLength) {
        throw const FormatException('ZIP 中央目录记录截断');
      }
      count++;
      if (count > maxEntries || count > expectedCount) {
        throw const FormatException('ZIP 条目数量超过限制');
      }
      final type = (header.externalFileAttributes >> 16) & 0xf000;
      if ((type != 0 && type != 0x8000 && type != 0x4000) ||
          (header.generalPurposeBitFlag & 1) != 0 ||
          !const {0, 8, 12}.contains(header.compressionMethod) ||
          header.diskNumberStart != 0 ||
          header.compressedSize < 0 ||
          header.uncompressedSize < 0) {
        throw const FormatException('ZIP 成员类型或压缩方法无效');
      }
      if (header.uncompressedSize > maxExpandedBytes - expandedBytes) {
        throw const FormatException('ZIP 解压总大小超过 500 MiB 限制');
      }
      expandedBytes += header.uncompressedSize;
      entries.add(header);
      final (payloadOffset, payloadEnd) =
          _validateLocalHeader(input, header, offset);
      if (payloadOffsets.containsKey(header.localHeaderOffset)) {
        throw const FormatException('ZIP 成员数据位置重复');
      }
      payloadOffsets[header.localHeaderOffset] = payloadOffset;
      ranges.add((header.localHeaderOffset, payloadEnd));
    }
    if (count != expectedCount) {
      throw const FormatException('ZIP 中央目录条目数与 EOCD 不一致');
    }
    ranges.sort((left, right) => left.$1.compareTo(right.$1));
    for (var index = 1; index < ranges.length; index++) {
      if (ranges[index].$1 < ranges[index - 1].$2) {
        throw const FormatException('ZIP 成员数据区域重叠');
      }
    }
    return (payloadOffsets, entries);
  }

  static (int, int) _validateLocalHeader(
    InputFileStream input,
    ZipFileHeader header,
    int centralOffset,
  ) {
    final offset = header.localHeaderOffset;
    if (offset < 0 || offset > centralOffset - 30) {
      throw const FormatException('ZIP 本地文件头位置无效');
    }
    final local = InputFileStream.fromFileStream(
      input,
      position: offset,
      length: centralOffset - offset,
    );
    if (local.readUint32() != ZipFile.zipSignature) {
      throw const FormatException('ZIP 本地文件头签名无效');
    }
    local.readUint16(); // version needed
    final flags = local.readUint16();
    final compression = local.readUint16();
    local.skip(4); // modified time and date
    final crc = local.readUint32();
    final compressedSize = local.readUint32();
    final uncompressedSize = local.readUint32();
    final nameLength = local.readUint16();
    final extraLength = local.readUint16();
    final headerLength = 30 + nameLength + extraLength;
    if (headerLength > centralOffset - offset ||
        header.compressedSize > centralOffset - offset - headerLength ||
        flags != header.generalPurposeBitFlag ||
        compression != header.compressionMethod ||
        local.readString(size: nameLength) != header.filename) {
      throw const FormatException('ZIP 本地文件头与中央目录不一致');
    }
    local.skip(extraLength);
    final payloadOffset = offset + headerLength;
    final payloadEnd = payloadOffset + header.compressedSize;
    final hasDescriptor = flags & 0x08 != 0;
    if (!hasDescriptor &&
        (crc != header.crc32 ||
            compressedSize != header.compressedSize ||
            uncompressedSize != header.uncompressedSize)) {
      throw const FormatException('ZIP 本地文件大小或 CRC 不一致');
    }
    if (hasDescriptor) {
      final remaining = centralOffset - payloadEnd;
      if (remaining < 12) {
        throw const FormatException('ZIP 数据描述符被截断');
      }
      final descriptor = InputFileStream.fromFileStream(
        input,
        position: payloadEnd,
        length: math.min(remaining, 16),
      );
      final first = descriptor.readUint32();
      final second = descriptor.readUint32();
      final third = descriptor.readUint32();
      var descriptorEnd = payloadEnd + 12;
      var matches = first == header.crc32 &&
          second == header.compressedSize &&
          third == header.uncompressedSize;
      if (!matches && first == 0x08074b50 && remaining >= 16) {
        final fourth = descriptor.readUint32();
        matches = second == header.crc32 &&
            third == header.compressedSize &&
            fourth == header.uncompressedSize;
        if (matches) descriptorEnd = payloadEnd + 16;
      }
      if (!matches) {
        throw const FormatException('ZIP 数据描述符与中央目录不一致');
      }
      return (payloadOffset, descriptorEnd);
    }
    return (payloadOffset, payloadEnd);
  }

  static void _checkName(
    String name,
    Map<String, bool> seen,
    Set<String> directories,
  ) {
    final fileName =
        name.endsWith('/') ? name.substring(0, name.length - 1) : name;
    final key = fileName.toLowerCase();
    if (fileName.isEmpty ||
        utf8.encode(fileName).length > _maxNameBytes ||
        fileName.split('/').any((part) =>
            part.isEmpty ||
            part == '.' ||
            part.endsWith('.') ||
            part.endsWith(' ') ||
            RegExp(r'[<>:"|?*\x00-\x1f]').hasMatch(part) ||
            RegExp(r'^(con|prn|aux|nul|com[1-9¹²³]|lpt[1-9¹²³])(?:\.|$)',
                    caseSensitive: false)
                .hasMatch(part))) {
      throw const FormatException('ZIP 包含非法路径');
    }
    if (seen.containsKey(key)) throw const FormatException('ZIP 条目名称重复');
    if (!name.endsWith('/') && directories.contains(key)) {
      throw const FormatException('ZIP 文件与目录路径冲突');
    }
    final parts = key.split('/');
    for (var index = 1; index < parts.length; index++) {
      final ancestor = parts.take(index).join('/');
      if (seen[ancestor] == false) {
        throw const FormatException('ZIP 文件与目录路径冲突');
      }
      directories.add(ancestor);
    }
    seen[key] = name.endsWith('/');
  }
}

class _ZipWriter {
  final ZipEncoder encoder;
  final Map<String, bool> _names = {};
  final Set<String> _directories = {};
  int _totalBytes = 0;

  _ZipWriter(this.encoder);

  void add(ArchiveFile entry) {
    ArchiveIoService._checkName(entry.name, _names, _directories);
    _totalBytes += entry.size;
    if (_names.length > ArchiveIoService.maxEntries ||
        _totalBytes > ArchiveIoService.maxExpandedBytes) {
      throw const FormatException('备份超过 500 MiB 或条目数量限制');
    }
    encoder.add(entry, autoClose: false);
  }

  Future<void> addFile(ArchiveFileSource source) async {
    final file = File(source.sourcePath);
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const FileSystemException('备份引用的文件丢失或为链接');
    }
    final before = await file.stat();
    final stream = InputFileStream(file.path);
    try {
      final entry = ArchiveFile.stream(source.archivePath, stream);
      if (source.store || entry.size > ArchiveIoService._smallMemberBytes) {
        entry.compression = CompressionType.none;
      }
      add(entry);
      final after = await file.stat();
      if (before.size != entry.size ||
          before.size != after.size ||
          before.modified != after.modified) {
        throw const FileSystemException('备份期间源文件发生变化');
      }
    } finally {
      await stream.close();
    }
  }
}

class _LimitedZipOutput extends OutputFileStream {
  _LimitedZipOutput(String path)
      : super.withFileHandle(FileHandle(path, mode: FileAccess.write));

  void _check(int count) {
    if (length + count > ArchiveIoService.maxArchiveBytes) {
      throw const FormatException('ZIP 文件超过 500 MiB 限制');
    }
  }

  @override
  void writeByte(int value) {
    _check(1);
    super.writeByte(value);
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    _check(length ?? bytes.length);
    super.writeBytes(bytes, length: length);
  }
}

class _VerifiedOutput extends OutputStream {
  static const _bufferSize = 64 * 1024;
  final OutputFileStream? _output;
  final int _expected;
  final Uint8List _buffer = Uint8List(_bufferSize);
  int _length = 0;
  int _bufferLength = 0;
  int _crc = 0;

  _VerifiedOutput(String? path, this._expected)
      : _output = path == null ? null : OutputFileStream(path),
        super(byteOrder: ByteOrder.littleEndian);

  @override
  int get length => _length;

  int get crc => _crc;

  @override
  void writeByte(int value) {
    if (_length >= _expected) {
      throw const FormatException('ZIP 实际解压大小超过申报值');
    }
    _length++;
    _buffer[_bufferLength++] = value & 0xff;
    if (_bufferLength == _buffer.length) _flushBuffer();
  }

  @override
  void writeBytes(List<int> bytes, {int? length}) {
    final count = length ?? bytes.length;
    if (count < 0 || count > bytes.length || count > _expected - _length) {
      throw const FormatException('ZIP 实际解压大小超过申报值');
    }
    _length += count;
    var offset = 0;
    while (offset < count) {
      final copied = math.min(_buffer.length - _bufferLength, count - offset);
      _buffer.setRange(_bufferLength, _bufferLength + copied, bytes, offset);
      _bufferLength += copied;
      offset += copied;
      if (_bufferLength == _buffer.length) _flushBuffer();
    }
  }

  @override
  void writeStream(InputStream stream) {
    while (stream.length > 0) {
      final bytes = stream.readBytes(math.min(_bufferSize, stream.length));
      writeBytes(bytes.toUint8List());
    }
  }

  @override
  void clear() => throw UnsupportedError('只支持顺序写入');

  @override
  void flush() {
    _flushBuffer();
    _output?.flush();
  }

  @override
  Uint8List subset(int start, [int? end]) => throw UnsupportedError('只支持顺序写入');

  @override
  Future<void> close() => finish();

  void _flushBuffer() {
    if (_bufferLength == 0) return;
    final bytes = _buffer.sublist(0, _bufferLength);
    _crc = getCrc32(bytes, _crc);
    _output?.writeBytes(bytes);
    _bufferLength = 0;
  }

  Future<void> finish() async {
    flush();
    await _output?.close();
  }
}

class _VerifiedSink implements Sink<List<int>> {
  final _VerifiedOutput output;

  const _VerifiedSink(this.output);

  @override
  void add(List<int> bytes) => output.writeBytes(bytes);

  @override
  void close() {}
}
